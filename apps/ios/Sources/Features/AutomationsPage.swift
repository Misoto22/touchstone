import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What begins by itself, and when.
struct AutomationsPage: View {
    @Environment(AppModel.self) private var app
    @State private var words = ""
    /// So many can be seen at once. With more of them one looks for a name.
    private static let few = 10

    var body: some View {
        let all = app.automations.value?.automations ?? []
        Page("Automations", refresh: read) {
            LoadedContent(loaded: app.automations) { told, at in
                if told.automations.isEmpty { Starts() } else {
                    Lead(sentence: sentence(told.automations, at: at), facts: elsewhere(told.zone))
                    VStack(spacing: 0) {
                        ForEach(told.automations.filter { [$0.name, $0.spot, $0.wish.text].match(words) }) { each in
                            AutomationRow(automation: each, at: at)
                            if each.id != told.automations.last?.id { Between(inset: Space.words) }
                        }
                    }
                    .rows()
                }
            }
        }
        .named("Automations")
        .toolbar { if !all.isEmpty { BarItem { Button("New automation", systemImage: "plus") { app.draft = Draft(kind: .automation) } } } }
        .looksFor($words, isWorthIt: all.count > Self.few)
        .follows(.automations, .talks, .control, .projects)
    }

    private func read() async { await app.renew(.automations, .talks) }

    private func sentence(_ all: [Automation], at: Date) -> Text {
        guard let next = all.compactMap(\.next).min() else { return Text("All of them are off.") }
        return Text("Next: \(next <= at ? String(localized: "now") : coming(next, at: at))")
    }

    /// Where the computer that keeps the time is somewhere else.
    private func elsewhere(_ zone: String) -> Text? {
        guard let there = TimeZone(identifier: zone), !zone.isEmpty, there.secondsFromGMT() != TimeZone.current.secondsFromGMT() else { return nil }
        return Text("Times are those of \(zone.split(separator: "/").last.map { String($0).replacing("_", with: " ") } ?? zone).")
    }
}

extension View {
    @ViewBuilder
    fileprivate func looksFor(_ words: Binding<String>, isWorthIt: Bool) -> some View { if isWorthIt { looksFor(words) } else { self } }
}

/// In place of an empty page: what others let begin by itself.
private struct Starts: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        EmptyScene {
            Label("Let something begin by itself", systemImage: "clock.arrow.2.circlepath")
        } words: {
            Text("A session at a time that you choose, on any machine.")
        } actions: {
            Button("New automation", systemImage: "plus") { app.draft = Draft(kind: .automation) }.buttonStyle(.prominent)
        }
        RowSection("To start from") {
            ForEach(StartingPoint.allCases) { start in
                Button { app.draft = Draft(kind: .automation, start: start) } label: {
                    Row(title: Text(start.title), way: .on) { WorkIcon(symbol: start.symbol, tint: Hue.gray.tint, size: Space.icon) } detail: { start.when.words.oneLine() } end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
        }
    }
}

struct AutomationRow: View {
    var automation: Automation
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.misotoTheme) private var theme
    @State private var problem: String?

    var body: some View {
        let isOn = automation.isOn
        NavigationLink(value: Place.automation(automation.id)) {
            Row(title: Text(verbatim: automation.name)) {
                TalkTile(name: automation.spot).saturation(isOn ? 1 : 0).opacity(isOn ? 1 : 0.55)
            } detail: {
                // On a phone both are only sometimes short enough for one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { when; AutomationSign(automation: automation) }
                    VStack(alignment: .leading, spacing: 3) { HStack(spacing: 6) { when }; AutomationSign(automation: automation) }
                }
            } end: {
                HStack(spacing: 14) {
                    if let next = automation.next, width != .compact {
                        Text(verbatim: coming(next, at: at)).font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).transition(.opacity)
                    }
                    // Room for the switch, which is not a part of the way to the page.
                    AutomationSwitch(automation: automation, problem: $problem).hidden()
                }
            } under: {
            }
        }
        .buttonStyle(Pressable())
        .overlay(alignment: .trailing) { AutomationSwitch(automation: automation, problem: $problem).padding(.trailing, Space.margin) }
        .menuAtPointer { AutomationActions(automation: automation, problem: $problem) }
        .refusal($problem)
        .animation(Moves.news, value: automation.next)
    }

    @ViewBuilder private var when: some View {
        if let machine = app.control.value?.machines.first(where: { $0.id == automation.machine }) { SystemMark(kind: machine.kind, size: 12) }
        automation.when.words.oneLine()
    }
}

/// How it stands, where that is worth a word.
struct AutomationSign: View {
    var automation: Automation
    @Environment(AppModel.self) private var app

    var body: some View {
        let run = automation.latest, talk = run?.talk.flatMap { key in app.talks.value?.sessions.first { $0.key == key } }
        Group {
            if let talk, talk.isBusy {
                HStack(spacing: 5) {
                    Circle().fill((talk.asks ? Hue.amber : .blue).tint.ink).frame(width: 7, height: 7).breathes()
                    (talk.asks ? Text("Waits for your answer") : Text("At work")).foregroundStyle((talk.asks ? Hue.amber : .blue).words)
                }
            } else if let run, run.state != .begun, automation.isOn || run.isOpen {
                Sign(Text(run.state.title), run.state.symbol, run.state.hue)
            }
        }
        .fixedSize().transition(.opacity)
    }
}

struct AutomationSwitch: View {
    var automation: Automation
    @Binding var problem: String?
    @Environment(AppModel.self) private var app
    /// What was asked for, until the computer has answered.
    @State private var wanted: Bool?

    var body: some View {
        let isOn = wanted ?? automation.isOn
        Toggle(isOn: Binding { isOn } set: { turn($0) }) { Text(verbatim: automation.name) }.labelsHidden().tint(Hue.green.tint.ink).sensoryFeedback(.selection, trigger: isOn)
    }

    private func turn(_ isOn: Bool) {
        wanted = isOn
        Task {
            problem = await whyRefused { try await app.automate(.turnAutomation(id: automation.id, isOn: isOn)) }
            wanted = nil
        }
    }
}

/// What can be done with one from any list.
struct AutomationActions: View {
    var automation: Automation
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Run now", systemImage: "play") { go(.runAutomation(id: automation.id)) }.disabled(automation.runs.first?.isOpen == true)
        Button("Edit", systemImage: "pencil") { app.draft = Draft(kind: .automation, automation: automation.id) }
        Divider()
        // The sessions that it began stay, and it is written again in a minute.
        Button("Remove", systemImage: "trash", role: .destructive) { go(.removeAutomation(id: automation.id)) }
    }

    private func go(_ deed: Deed) { Task { problem = await whyRefused { try await app.automate(deed) } } }
}
