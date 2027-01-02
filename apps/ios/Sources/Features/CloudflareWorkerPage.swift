import MisotoCharts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One Worker: how it does, which versions ran, what it last failed with, and what it is bound to.
struct CloudflareWorkerPage: View {
    var id: String
    @Environment(AppModel.self) private var app

    /// A phone shows less of each, so that the page ends after two screens.
    private var isWide: Bool { Ground.across > 2 }

    private struct Entry: Identifiable {
        var id: Int
        var deploy: CloudflareDeploy
    }

    var body: some View {
        let worker = app.cloudflare.value?.workers?.first { $0.id == id }, more = app.cloudflareWorkers[id] ?? Loaded()
        Page(refresh: read) {
            LoadedContent(loaded: app.cloudflare) { _, at in
                if let worker {
                    Head(title: Text(verbatim: worker.name), detail: about(worker, at)) { if worker.project.isEmpty { TechIcon(name: "cloudflareworkers", symbol: "bolt", size: 56) } else { TalkTile(name: worker.project, size: 56) } }
                    Traffic(worker: worker, more: more.value)
                    if let told = more.value {
                        ShortSection("Last errors", items: told.issues ?? [], most: 3) { IssueRow(issue: $0, at: at) }
                        ShortSection("Versions", items: told.deploys.enumerated().map { Entry(id: $0.offset, deploy: $0.element) }, most: isWide ? 4 : 2) { entry in
                            DeployRow(worker: worker, deploy: entry.deploy, running: told.deploys.first, at: at, isRunning: entry.id == 0) { await read() }
                        }
                        bound(told)
                        if !told.isKnown, told.problem.isEmpty { Pending(minHeight: 160) }
                        if !told.problem.isEmpty { Sign(Text(verbatim: told.problem), "exclamationmark.triangle", .amber).font(.app(.subheadline)) }
                    } else { Pending(trouble: more.trouble, minHeight: 160) }
                    ShortSection("Addresses", items: worker.domains.map(Address.init), most: 3) { address in
                        if let url = URL(string: "https://\(address.id)") {
                            Link(destination: url) { Row(title: Text(verbatim: address.id), way: .on) { WorkIcon(symbol: "globe", tint: Hue.gray.tint, size: Space.icon) } detail: {} end: {} under: {} }.buttonStyle(Pressable())
                        }
                    }
                } else { EmptyScene("This Worker is no longer there", systemImage: "bolt") }
            }
        }
        .named(Text(verbatim: "Worker"))
        .follows(.cloudflare, .cloudflareWorker(id: id))
    }

    private struct Address: Identifiable { var id: String }

    private func read() async { await app.readCloudflareWorker(id) }

    private func about(_ worker: CloudflareWorker, _ at: Date) -> Text { Text(verbatim: [worker.stage, worker.project, ago(worker.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · ")) }

    @ViewBuilder
    private func bound(_ told: CloudflareWorkerMore) -> some View {
        ShortSection("Uses", items: told.bindings.filter { $0.kind != .variable }, most: isWide ? 4 : 1) { binding in
            let look = ProductLook(kind: binding.kind)
            Row(title: Text(verbatim: binding.leadsTo.isEmpty ? binding.name : binding.leadsTo)) { TechIcon(name: look.tech, symbol: look.symbol) } detail: {
                Text("\(Text(look.name)) · in its code \(binding.name)").oneLine()
            } end: {} under: {}
        }
    }
}

extension CloudflareBinding: Identifiable { public var id: String { name } }

/// What it was asked over some time, how it answered, and how long that kept the processor.
private struct Traffic: View {
    var worker: CloudflareWorker
    /// Nil until it was read.
    var more: CloudflareWorkerMore?
    @State private var span = CloudflareSpan.day
    @State private var measure = Measured.requests

    private enum Measured { case requests, processor }

    var body: some View {
        let points = more.map { span.points(hours: $0.hours, days: $0.days) } ?? [], all = points.reduce(0) { $0 + $1.requests }, failed = points.reduce(0) { $0 + $1.errors }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                WordSwitch(selection: $measure, choices: [(.requests, "Requests"), (.processor, "CPU")])
                Spacer(minLength: 8)
                WordSwitch(selection: $span, choices: CloudflareSpan.choices)
            }
            .padding(.horizontal, -9)
            Figures(items: [
                (short(Int(more == nil ? worker.now?.requests ?? 0 : all)), "Requests"), (portion(more == nil ? worker.now?.rate ?? 0 : all > 0 ? failed / all : 0), "Failed"),
                (points.compactMap(\.high).max().map(processorTime) ?? "–", "CPU p99, at most"), (dollars(worker.cost), "This period"),
            ])
            if all > 0 {
                let labels = points.map(span.label)
                Group {
                    switch measure {
                    case .requests:
                        MisotoBarChart(
                            categories: labels,
                            series: [
                                ChartSeries(String(localized: "Answered"), values: points.map { $0.requests - $0.errors }, color: Series.colours[2]), ChartSeries(String(localized: "Failed"), values: points.map(\.errors), color: Hue.red.tint.ink),
                            ], arrangement: .stacked, format: ChartValueFormat { short(Int($0)) }, height: 130, title: String(localized: "Requests"))
                    case .processor:
                        MisotoLineChart(
                            categories: labels,
                            series: [ChartSeries("p99", readings: points.map(\.high), color: Series.colours[4]), ChartSeries("p50", readings: points.map(\.middle), color: Series.colours[2])],
                            format: ChartValueFormat { processorTime($0) }, height: 130, title: String(localized: "CPU"))
                    }
                }
                .chartIdentity("\(span) \(measure)")
            } else if more != nil { Text("Nobody asked it anything.").font(.app(.subheadline)).foregroundStyle(Hue.gray.words) } else { Pending(minHeight: 130) }
        }
        .padding(Space.margin).card()
    }
}

/// A version that visitors got, and the way back to it.
private struct DeployRow: View {
    var worker: CloudflareWorker
    var deploy: CloudflareDeploy
    /// What visitors get now.
    var running: CloudflareDeploy?
    var at: Date
    var isRunning: Bool
    var done: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Row(title: deploy.title, endsInControl: true) { WorkIcon(symbol: isRunning ? "checkmark.circle.fill" : "clock.arrow.circlepath", tint: (isRunning ? Hue.green : .gray).tint, size: Space.icon) } detail: {
            Text(verbatim: [deploy.note, deploy.by, deploy.source, ago(deploy.at, at: at)].filter { !$0.isEmpty }.joined(separator: " · ")).oneLine()
        } end: {
            if isRunning { (deploy.isSplit ? Text("Runs beside another") : Text("Runs now")).font(.app(.footnote)).foregroundStyle(Hue.green.words) } else if deploy.canReturn, let running {
                Act("Go back to it", symbol: "arrow.uturn.backward", question: "Let \(deploy.name) of \(worker.name) (\(worker.stage)) run again? Everybody gets it at once, in place of \(running.name).") {
                    try await app.command(.returnWorker(id: worker.id, version: deploy.version, insteadOf: running.version))
                    await done()
                }
                .labelStyle(.iconOnly).buttonStyle(.quiet).controlSize(.small).accessibilityLabel(Text("Go back to \(deploy.name)"))
            }
        } under: {}
    }
}

extension CloudflareDeploy {
    /// By its number, or as people write a long one.
    fileprivate var name: String { number.map { String(localized: "version \(String($0))") } ?? String(version.prefix(8)) }
    fileprivate var title: Text { number.map { Text("Version \(String($0))") } ?? Text(verbatim: String(version.prefix(8))) }
}

/// What it failed with, how often in seven days, and when last.
private struct IssueRow: View {
    var issue: CloudflareIssue
    var at: Date

    var body: some View {
        Row(title: Text(verbatim: issue.title), lines: 2) { WorkIcon(symbol: "exclamationmark.triangle", tint: Hue.red.tint, size: Space.icon) } detail: {
            Text("\(short(Int(issue.count))) times in 7 days, last \(ago(issue.last, at: at))").oneLine()
        } end: {} under: {}
    }
}
