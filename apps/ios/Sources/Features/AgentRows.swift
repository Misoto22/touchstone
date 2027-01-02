import MisotoComponents
import MisotoTheme
import SwiftUI

/// What an agent works for.
enum Duty: String, CaseIterable {
    case dev, ops

    init(of agent: String) { self = ["devops", "security", Run.upgrade].contains(agent) ? .ops : .dev }

    init(_ duty: RulesDuty) { self = duty == .ops ? .ops : .dev }

    var title: LocalizedStringResource { self == .dev ? "Dev" : "Ops" }
    var symbol: String { self == .dev ? "hammer" : "infinity" }
}

extension Project {
    /// Its agents on one side.
    func staff(_ duty: Duty) -> [Agent] { agents.filter { $0.isSetUp && ($0.source == .checks ? .ops : Duty(of: $0.name)) == duty } }
}

/// Agents with what each did last, and the way to its page.
struct AgentRows: View {
    var agents: [Agent]
    var project: String
    var at: Date

    var body: some View { ForEach(agents) { agent in NavigationLink(value: Place.agent(agent.name, project: project)) { AgentRow(agent: agent, at: at) }.buttonStyle(Pressable()) } }
}

/// An agent, and what it does or did last.
struct AgentRow: View {
    var agent: Agent
    var at: Date

    var body: some View {
        let run = agent.running.first?.run
        Row(title: AgentLook(agent.name).title, way: .on) {
            AgentIcon(name: agent.name)
        } detail: {
            Group {
                if let run {
                    Text("\(Text(run.activity.title)) · \(run.time(at: at))").contentTransition(.numericText())
                } else if let last = agent.latest?.run, let outcome = last.outcome {
                    let words = Text(outcome.title)
                    Text("\(last.hue == .green ? words : words.foregroundStyle(last.hue.words)) · \(ago(last.finished ?? last.started, at: at))")
                } else {
                    Text("Nothing ran yet")
                }
            }
            .oneLine()
        } end: {
            if let share = run?.clock(at: at).share { EndShare(share: share) }
        } under: {
        }
    }
}
