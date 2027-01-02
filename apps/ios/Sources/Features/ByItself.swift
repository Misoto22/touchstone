import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Agents for the CI/CD of a project: who is on what, a look through all of it, and whether failures are handled without being asked.
struct PipelineAgents: View {
    var project: Project
    @Environment(AppModel.self) private var app

    var body: some View {
        let names = Set(project.repositories.map(\.repository)), helpers = (app.helpers.value ?? []).filter { names.contains($0.repository) }
        VStack(alignment: .leading, spacing: Space.title) {
            HStack {
                SectionTitle(title: Text("CI/CD with agents"))
                Spacer(minLength: Space.gap)
                if let first = project.repositories.first(where: { $0.actions.flows?.isEmpty == false }) { HelpButton(help: Help(repository: first.repository, task: .audit), title: "Audit", isProminent: false).font(.app(.footnote, .semibold)) }
            }
            VStack(spacing: 0) {
                ByItself(project: project)
                ForEach(helpers.prefix(3)) { helper in
                    Between(inset: Space.words)
                    HelperRow(helper: helper)
                }
            }
            .rows()
        }
    }
}

/// A switch on top of the automations: one for each repository that begins when its CI fails.
private struct ByItself: View {
    var project: Project
    @State private var wanted: Bool?
    @State private var asks = false
    @State private var problem: String?
    @Environment(AppModel.self) private var app

    private var own: [Automation] {
        let names = Set(project.repositories.map(\.repository))
        return (app.automations.value?.automations ?? []).filter { $0.when.kind == .failure && names.contains($0.wish.repository) }
    }

    private var isOn: Bool { wanted ?? own.contains(where: \.isOn) }

    var body: some View {
        Row(title: Text("Handle failures by itself"), endsInControl: true) { WorkIcon(symbol: "bolt", tint: (isOn ? Hue.blue : .gray).tint, size: Space.icon) } detail: {
            (isOn ? Text("At most \(own.map(\.when.most).max() ?? 3) a day, each as a pull request") : Text("An agent begins when the default branch or a deployment fails")).contentTransition(.opacity).oneLine()
        } end: {
            Toggle(isOn: Binding { isOn } set: { if $0 { asks = true } else { turn(false) } }) { Text("Handle failures by itself") }.labelsHidden().tint(Hue.green.tint.ink).disabled(app.automations.value == nil || app.talks.value == nil)
        } under: {
        }
        .confirms(Text("Sessions then begin without being asked, at most three a day. They use your subscription, and you merge what they make."), isPresented: $asks) { Button("Turn on") { turn(true) } }
        .refusal($problem)
    }

    private func turn(_ next: Bool) {
        withAnimation(Moves.choice) { wanted = next }
        Task {
            problem = await whyRefused {
                for each in own where each.isOn != next { try await app.automate(.turnAutomation(id: each.id, isOn: next)) }
                let known = Set(own.map(\.wish.repository))
                guard next, let place = app.talks.value?.environments.first(where: \.isHere) ?? app.talks.value?.environments.first else { return }
                for each in project.repositories where !known.contains(each.repository) && each.actions.workflows?.isEmpty == false { try await app.automate(.keepAutomation(id: "", plan: plan(each, on: place))) }
            }
            withAnimation(Moves.choice) { wanted = nil }
        }
    }

    private func plan(_ repository: Repository, on place: TalksPlace) -> AutomationPlan {
        let start = StartingPoint.checks, usual = place.usual, title = String(localized: start.title)
        var wish = Opening(text: String(localized: start.text), mode: .auto, name: usual.name, effort: usual.effort, chrome: false, provider: usual.provider)
        (wish.repository, wish.apart, wish.work) = (repository.repository, true, .init(type: start.type, scope: "ci", topic: title))
        return AutomationPlan(name: "\(title): \(repository.name)", when: start.when, machine: place.machine, wish: wish, condition: "")
    }
}
