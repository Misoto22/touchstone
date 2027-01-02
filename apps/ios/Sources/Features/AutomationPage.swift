import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One that begins by itself: when, where, with what words, and what came of it.
struct AutomationPage: View {
    var id: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var problem: String?

    var body: some View {
        let automation = app.automation(id)
        Page(name: automation.map { Text(verbatim: $0.name) }, refresh: app.readAutomations) {
            LoadedContent(loaded: app.automations) { _, at in
                if let automation {
                    head(automation, at)
                    if automation.isOn, let last = automation.latest, [.failed, .unsure, .missed].contains(last.state) { trouble(last, at) }
                    asked(automation)
                    ShortSection("What came of it", items: automation.runs, most: 6) { AutomationRunRow(run: $0, at: at) }
                } else { EmptyScene("This automation is gone", systemImage: "clock.badge.xmark") }
            }
        }
        .named(Text(verbatim: automation?.name ?? ""))
        .toolbar {
            if let automation {
                BarItem {
                    Act("Run now", symbol: "play") { try await app.automate(.runAutomation(id: id)) }.disabled(automation.runs.first?.isOpen == true)
                }
                BarItem {
                    Button("Edit", systemImage: "pencil") { app.draft = Draft(kind: .automation, automation: id) }
                }
                BarItem {
                    Act("Remove", symbol: "trash", role: .destructive, question: "Remove this automation? The sessions it began stay.") {
                        try await app.automate(.removeAutomation(id: id))
                        dismiss()
                    }
                }
            }
        }
        .refusal($problem)
        .follows(.automations, .talks, .control, .projects)
    }

    private func head(_ automation: Automation, _ at: Date) -> some View {
        HStack(spacing: 14) {
            TalkTile(name: automation.spot, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: automation.name).font(.app(.title3)).foregroundStyle(theme.ink).lineLimit(2)
                let next = automation.next.map { Text("Next: \(coming($0, at: at))").contentTransition(.numericText()) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        automation.when.words
                        if let next { Group { Text(verbatim: "·"); next }.transition(.opacity) }
                    }
                    VStack(alignment: .leading, spacing: 2) { automation.when.words; next }
                }
                .font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1)
            }
            Spacer(minLength: 8)
            AutomationSwitch(automation: automation, problem: $problem)
        }
        .animation(Moves.news, value: automation.next)
    }

    private func trouble(_ run: AutomationRun, _ at: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Sign(Text("\(Text(run.state.title)) · \(ago(run.at, at: at))"), run.state.symbol, run.state.hue).font(.app(.callout, .semibold))
            if !run.problem.isEmpty { Text(verbatim: run.problem.prefix(1).uppercased() + run.problem.dropFirst()).font(.app(.subheadline)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }
        .padding(Space.margin).card()
    }

    @ViewBuilder
    private func asked(_ automation: Automation) -> some View {
        let wish = automation.wish, place = app.talks.value?.environments.first { $0.machine == automation.machine }, usual = place?.usual
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("What is to be done"))
            Text(verbatim: wish.text).font(.app(.body)).foregroundStyle(theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            let spot = HStack(spacing: 14) {
                fact(Text(verbatim: place?.name ?? automation.machine)) { if let machine = app.control.value?.machines.first(where: { $0.id == automation.machine }) { SystemMark(kind: machine.kind, size: 13) } else { Image(systemName: "desktopcomputer") } }
                fact(Text(verbatim: automation.spot)) { Image(systemName: wish.apart ? "arrow.triangle.branch" : "folder") }
            }
            let how = HStack(spacing: 14) {
                fact(Text(verbatim: Choice(provider: wish.provider.isEmpty ? usual?.provider ?? "" : wish.provider, name: wish.name, effort: wish.effort).title(in: app.providers.value ?? []))) { if let tech = Tech(wish.provider.isEmpty ? usual?.provider ?? "" : wish.provider) { TechMark(tech: tech, size: 14) } else { Image(systemName: "cpu") } }
                fact(Text(wish.mode.title)) { Image(systemName: wish.mode.symbol) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { spot; how }
                VStack(alignment: .leading, spacing: 8) { spot; how }
            }
            .lineLimit(1)
            if !automation.condition.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Only if").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                    Text(verbatim: automation.condition).font(.code(.footnote)).foregroundStyle(theme.ink).textSelection(.enabled).lineLimit(3)
                }
            }
        }
        .task { if app.providers.value == nil { await app.readProviders() } }
    }

    private func fact(_ words: Text, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 5) { mark().imageScale(.small); words }.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
    }
}

/// One time that it was due. Where a session began, the way leads there.
struct AutomationRunRow: View {
    var run: AutomationRun
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        if let key = run.talk { NavigationLink(value: Place.session(key)) { row(app.talks.value?.sessions.first { $0.key == key }) }.buttonStyle(Pressable()) } else { row(nil) }
    }

    private func row(_ talk: Talk?) -> some View {
        let isBusy = talk?.isBusy == true
        return Row(title: talk.map { Text(verbatim: $0.name) } ?? Text(run.state.title), way: run.talk == nil ? .nowhere : .on) {
            WorkIcon(symbol: run.state.symbol, tint: (isBusy ? .blue : run.state.hue).tint, size: Space.icon)
        } detail: {
            HStack(spacing: 6) {
                if isBusy { Circle().fill((talk?.asks == true ? Hue.amber : .blue).tint.ink).frame(width: 7, height: 7).breathes() }
                detail.oneLine()
            }
        } end: {
            if run.times > 1 { Text(verbatim: "×\(run.times)").font(.app(.footnote).monospacedDigit()) }
        } under: {
        }
    }

    private var detail: Text {
        let when = run.due == nil ? Text("\(ago(run.at, at: at)), by hand") : Text(verbatim: ago(run.at, at: at))
        return run.problem.isEmpty ? when : Text("\(when) · \(Text(verbatim: run.problem))")
    }
}
