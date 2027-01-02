import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Where the CI runs: which runner each repository uses, and the machines that have them.
struct RunnersPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text("CI"), refresh: app.readRunners) {
            LoadedContent(loaded: app.runners) { runners, _ in
                let busy = runners.hosts.reduce(0) { $0 + $1.busy }, apart = runners.repositories.count { $0.routes.contains(where: \.differs) }
                Head(title: Text("CI"), detail: runners.problem.isEmpty && runners.hosts.allSatisfy { $0.online == nil } ? nil : Text("\(busy) jobs on your machines now")) { WorkIcon(symbol: "gearshape.2", tint: Hue.blue.tint, size: 56) }
                RunnersJob()
                if !runners.problem.isEmpty { Sign(Text(verbatim: runners.problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
                if apart > 0 { Sign(Text("\(apart) repositories are not as written down"), "arrow.left.arrow.right", .amber).font(.app(.subheadline)) }
                RunnerRoutes(runners: runners)
                RowSection("Machines") {
                    ForEach(runners.hosts) { host in NavigationLink(value: Place.runnerHost(host.host)) { HostRow(host: host, isLost: !runners.problem.isEmpty) }.buttonStyle(Pressable()) }
                }
            }
        }
        .named("CI")
        .follows(.runners)
        .follows(.control)
    }
}

/// A change on its way: the pull request, the check, the merge, and what is then brought to the machines.
private struct RunnersJob: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let control = app.control.value, let job = control.jobs.first(where: { $0.kind == .ci && ($0.isGoing || $0.ok == false) }) { JobCard(job: job, place: String(localized: "CI"), at: control.at) }
    }
}

private struct HostRow: View {
    var host: RunnersHost
    /// GitHub did not say how it stands.
    var isLost: Bool

    var body: some View {
        Row(title: Text(verbatim: host.host), way: .on) { HostIcon(host: host) } detail: {
            Awaited(host.online.map { Text("\($0) runners up · \(host.pools.count) pools") } ?? (isLost ? Text("GitHub did not answer") : nil), width: 130).oneLine()
        } end: {
            HStack(spacing: 8) {
                if let slots = host.slots { Text(verbatim: "\(host.busy)/\(slots)").monospacedDigit() } else { Text(host.busy, format: .number) }
                if let slots = host.slots, slots > 0 { UsageRing(share: Double(host.busy) / Double(slots), size: 18, hue: .blue) }
            }
        } under: {
        }
    }
}

private struct HostIcon: View {
    var host: RunnersHost
    var size: CGFloat = Space.icon

    var body: some View { TechIcon(name: host.kind == .mac ? "macos" : "linux", symbol: "server.rack", size: size) }
}

private struct ApplyButton: View {
    var words: LocalizedStringResource
    var apply: () async throws -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Act("Change it", symbol: "checkmark", question: words) { try await apply() }
                .font(.app(.callout, .semibold)).foregroundStyle(theme.colors.onAccent).frame(maxWidth: Ground.namesOnPage ? nil : .infinity, minHeight: Ground.namesOnPage ? nil : 50)
                .background(theme.accent, in: .rect(cornerRadius: theme.radii.card, style: .continuous)).buttonStyle(Pressable())
            Text(words).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
        }
    }
}

/// The pools of runners on a machine.
struct RunnerHostPage: View {
    var host: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text(verbatim: host), refresh: app.readRunners) {
            LoadedContent(loaded: app.runners) { runners, _ in
                if let host = runners.hosts.first(where: { $0.host == host }) {
                    Head(title: Text(verbatim: host.host), detail: host.slots.map { Text("\(host.busy) of \($0) slots busy") } ?? Text("\(host.busy) jobs now")) { HostIcon(host: host, size: 56) }
                    RunnersJob()
                    if !host.pools.contains(where: \.canChange) { Sign(Text("Changed at the machine, with its password"), "lock", .gray).font(.app(.footnote)) }
                    ShortSection("Pools", items: host.pools.sorted { ($0.busy ?? 0, $0.online ?? 0) > ($1.busy ?? 0, $1.online ?? 0) }, most: 7, texts: { [$0.scope, $0.target, $0.kind] }) { pool in
                        if pool.canChange { NavigationLink { PoolPage(host: host.host, id: pool.id).opensAsPage() } label: { PoolRow(pool: pool) }.buttonStyle(Pressable()) } else { PoolRow(pool: pool) }
                    }
                } else { EmptyScene("This machine is not known", systemImage: "server.rack") }
            }
        }
        .named(Text(verbatim: host))
        .follows(.runners)
    }
}

private struct PoolRow: View {
    var pool: RunnersPool

    var body: some View {
        let busy = pool.busy ?? 0
        Row(title: Text(verbatim: pool.kind.isEmpty ? pool.scope : "\(pool.scope) · \(pool.kind)"), way: pool.canChange ? .on : .still) {
            TalkTile(name: pool.target.split(separator: "/").last.map(String.init) ?? pool.target)
        } detail: {
            if let online = pool.online { Text(busy > 0 ? "\(busy) of \(online) at work" : "\(online) up").oneLine() } else { Text("Not asked yet") }
        } end: {
            HStack(spacing: 8) {
                if let max = pool.max { Text(verbatim: "\(pool.min ?? 0)–\(max)").monospacedDigit() }
                if let max = pool.max, max > 0 { UsageRing(share: Double(busy) / Double(max), size: 18, hue: .blue) }
            }
        } under: {
        }
    }
}

/// How many runners a pool keeps, and who goes first.
private struct PoolPage: View {
    var host: String
    var id: String
    @State private var wanted: [RunnersChangePoolField: Int] = [:]
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Page(name: Text(verbatim: id), refresh: app.readRunners) {
            LoadedContent(loaded: app.runners) { runners, _ in
            if let pool = runners.hosts.first(where: { $0.host == host })?.pools.first(where: { $0.id == id }) {
                Head(title: Text(verbatim: pool.scope), detail: Text(verbatim: pool.label)) { TalkTile(name: pool.target.split(separator: "/").last.map(String.init) ?? pool.target, size: 56) }
                RunnersJob()
                RowSection("Runners", inset: 0) {
                    line("Always ready", .min, pool.min, 0...32)
                    line("At most", .max, pool.max, 0...64)
                    line("Priority", .priority, pool.priority, 0...1000, step: 10)
                }
                if !wanted.isEmpty {
                    ApplyButton(words: "It becomes a pull request in \(runners.repository), and is merged and brought to \(host) once its check passes.") {
                        let pools = wanted.map { RunnersChangePool(host: host, scope: pool.scope, field: $0.key, value: $0.value) }
                        try await app.command(.changeRunners(change: RunnersChange(pools: pools)))
                        wanted = [:]
                    }
                }
            } else { EmptyScene("This is no longer listed", systemImage: "server.rack") }
            }
        }
        .named(Text(verbatim: id)).follows(.control)
    }

    @ViewBuilder
    private func line(_ title: LocalizedStringResource, _ field: RunnersChangePoolField, _ value: Int?, _ range: ClosedRange<Int>, step: Int = 1) -> some View {
        if let value {
            let now = wanted[field] ?? value
            Stepper(value: Binding { now } set: { wanted[field] = $0 == value ? nil : $0 }, in: range, step: step) {
                HStack { Text(title).foregroundStyle(theme.secondaryInk); Spacer(); Text(now, format: .number).font(.app(.callout, .semibold)).monospacedDigit().foregroundStyle(wanted[field] == nil ? theme.ink : theme.accent) }.font(.app(.callout))
            }
            .padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
        }
    }
}
