import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What one agent does in a project, and beside it what it looks for.
struct AgentPage: View {
    var name: String
    var project: String
    @Environment(AppModel.self) private var app
    @State private var showsSubjects = false

    var body: some View {
        let hasSubjects = app.project(project)?.repositories.contains { $0.agents.contains { $0.name == name && $0.subjects?.isEmpty == false } } == true
        SidePages(
            selection: $showsSubjects,
            choices: [.init(value: false, name: "Work", symbol: "sparkles")] + (hasSubjects ? [.init(value: true, name: "Looks for", symbol: "scope")] : []), refresh: app.readProjects
        ) { showsSubjects in
            LoadedContent(loaded: app.projects) { _, at in
                if let project = app.project(project), let agent = project.agents.first(where: { $0.name == name }) {
                    if showsSubjects { Subjects(agent: agent.name, places: project.repositories) } else {
                        Head(title: AgentLook(agent.name).title, detail: purpose(agent)) { AgentIcon(name: agent.name, size: 56) }
                        ForEach(agent.running) { work in
                            GoingCard(going: Going(work.run, place: project.name), namesPlace: false, at: at)
                        }
                        if name == Run.request { TaskQueue(projects: [project], namesProject: false, at: at) }
                        if name == Run.upgrade { Waiting(project: project) }
                        Lately(agent: agent, at: at)
                        Record(results: results(agent))
                    }
                } else {
                    Gone()
                }
            }
        }
        .named(AgentLook(name).title)
        .toolbar {
            BarItem {
                if name == Run.request { NewButton(project: project) } else if name != Run.upgrade { RunOnce(agent: name, project: project) }
            }
        }
        .follows(.results)
        .follows(.projects)
    }

    private func results(_ agent: Agent) -> [LoopResult] {
        (app.results.value ?? []).filter { $0.project == project && $0.loop == agent.name }
    }

    private func purpose(_ agent: Agent) -> Text {
        switch agent.name {
        case "audit": Text("Looks for wrong results and lost data")
        case "security": Text("Looks for holes and leaked secrets")
        case "docs": Text("Keeps the documents true to the code")
        case "devops": Text("Mends CI that fails on the default branch")
        case Run.upgrade: Text("Merges package updates once their CI passes")
        case Run.request: Text("Does what you ask for")
        default: Text(verbatim: project)
        }
    }
}

/// Starts an agent out of turn, where the project allows it.
private struct RunOnce: View {
    var agent: String
    var project: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let places = (app.project(project)?.repositories ?? []).filter { $0.takesTasks && $0.agents.contains { $0.name == agent } }
        let isQueued = places.contains { $0.tasks.contains { $0.loop == agent } || $0.runs.contains { $0.loop == agent && $0.isRunning } }
        if !places.isEmpty {
            Act("Run now", symbol: "play.fill") { for place in places { try await app.setTask("", agent: agent, in: place.repository) } }.disabled(isQueued)
        }
    }
}

/// What became of the agent's work in the last thirty days.
private struct Record: View {
    var results: [LoopResult]

    var body: some View {
        let runs = results.reduce(0) { $0 + $1.runs + $1.followUps }, merged = results.reduce(0) { $0 + $1.merged }
        let declined = results.reduce(0) { $0 + $1.declined }, tokens = results.reduce(0) { $0 + $1.tokens }
        if runs > 0 {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Last 30 days"))
                Figures(items: [(String(runs), "Runs"), (String(merged), "Merged"), (String(declined), "Declined"), (short(tokens), "Tokens")])
                    .padding(Space.margin).card()
            }
        }
    }
}

private struct Lately: View {
    var agent: Agent
    var at: Date

    var body: some View {
        ShortSection("Latest runs", items: agent.work.filter { !$0.run.isRunning }, most: 4, inset: Dot.inset) { work in
            NavigationLink(value: Place.run(work.id)) { EndedRow(run: work.run, at: at) }.buttonStyle(Pressable())
        }
    }
}

/// Updates that wait, for the agent that merges them.
private struct Waiting: View {
    var project: Project

    var body: some View {
        let outdated = project.repositories.reduce(0) { $0 + $1.outdated }
        RowSection("Packages") {
            NavigationLink(value: Place.topic(.packages, project: project.name)) {
                Row(title: outdated == 0 ? Text("None wait") : Text("\(outdated) updates"), way: .on) { WorkIcon(symbol: "shippingbox", tint: Hue.gray.tint, size: 40) } detail: {
                    Text("Choose what to upgrade").oneLine()
                } end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
    }
}
