import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Who works on what: now, next, and what was done, in all projects.
struct AgentsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page("Agents", refresh: read) {
            LoadedContent(loaded: app.runs) { runs, at in
                let projects = app.projects.value ?? [], over = runs.filter { !$0.run.isRunning }
                let going = going(runs, projects), waiting = projects.reduce(0) { $0 + $1.repositories.reduce(0) { $0 + $1.tasks.count } }
                Lead(sentence: sentence(going: going.count, queued: waiting), facts: today(over, at: at))
                GoingOn(going: going, namesPlace: true, at: at)
                TaskQueue(projects: projects, namesProject: true, at: at)
                results
                Elsewhere("More") {
                    way(.automations, "Automations", "clock.arrow.2.circlepath", automations)
                    if let last = over.first { way(.history, "History", "clock.arrow.circlepath", Text("\(over.count) runs, the last \(ago(last.run.finished ?? last.run.started, at: at))")) }
                    way(.models, "Models", "cpu", Text("Which models work in each project"))
                    way(.local(.pictures), "Pictures", "photo.on.rectangle.angled", Text("What is drawn now, and everything that was made"))
                    way(.usage, "Usage", "chart.bar.xaxis", Text("Tokens, and what the APIs would charge"))
                    way(.kit(), "Skills and MCP", "puzzlepiece.extension", Text("What the agents have at hand"))
                    way(.conventions(), "Conventions", "checkmark.shield", Text("Names, prompts, and what is enforced"))
                }
                if runs.isEmpty, waiting == 0, app.projects.value != nil { EmptyScene("Nothing ran yet", systemImage: "checklist", description: Text("Set a task, or let the agents begin by themselves.")) }
            }
        }
        .toolbar { BarItem { NewButton() } }
        .follows(.runs, .projects, .control, .results, .automations)
    }

    private func way(_ place: Place, _ title: LocalizedStringResource, _ symbol: String, _ detail: Text) -> some View {
        NavigationLink(value: place) {
            Row(title: Text(title), way: .on) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: 40) } detail: { detail.oneLine() } end: {} under: {}
        }
        .buttonStyle(Pressable())
    }

    /// How many begin by themselves, and when the next one does.
    private var automations: Text {
        let all = app.automations.value?.automations ?? [], on = all.count(where: \.isOn)
        guard let next = all.compactMap(\.next).min() else { return Text("Sessions that begin by themselves") }
        return Text("\(on) on, the next \(coming(next, at: app.automations.at))")
    }

    private func read() async { await app.renew(.runs, .projects, .control, .results, .automations) }

    /// Agents, what machines do, and the workflows of GitHub, in this order.
    private func going(_ runs: [ListedRun], _ projects: [Project]) -> [Going] {
        let live = runs.filter(\.run.isRunning).map { Going($0.run, place: $0.project, repositories: app.repositories(of: $0.project, or: $0.repository)) }
        let flows = projects.flatMap(\.going).filter { if case .workflows = $0.source { true } else { false } }
        return live + (app.control.value?.going ?? []) + flows
    }

    @ViewBuilder
    private var results: some View {
        let all = app.results.value ?? []
        if !all.isEmpty {
            NavigationLink(value: Place.results) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Last 30 days").font(.app(.callout, .semibold))
                        Spacer()
                        Chevron()
                    }
                    Figures(items: [
                        (all.reduce(0) { $0 + $1.runs }.formatted(), "Runs"), (all.reduce(0) { $0 + $1.pulls }.formatted(), "PRs"),
                        (all.reduce(0) { $0 + $1.merged }.formatted(), "Merged"), (short(all.reduce(0) { $0 + $1.tokens }), "Tokens"),
                    ])
                }
                .padding(Space.margin).card().contentShape(.rect)
            }
            .buttonStyle(Pressable())
        }
    }

    private func sentence(going: Int, queued: Int) -> Text {
        switch (going, queued) {
        case (0, 0): Text("Nobody is at work.")
        case (0, _): Text("\(queued) tasks wait for their turn.")
        case (_, 0): Text("\(going) things under way.")
        default: Text("\(going) things under way, \(queued) tasks waiting.")
        }
    }

    private func today(_ over: [ListedRun], at: Date) -> Text? {
        let runs = over.filter { Calendar.current.isDate($0.run.finished ?? $0.run.started, inSameDayAs: at) }.map(\.run)
        guard !runs.isEmpty else { return over.first.map { Text("Last run \(ago($0.run.finished ?? $0.run.started, at: at))") } }
        return Text("Today: \(runs.count) runs, \(length(runs.compactMap(\.seconds).reduce(0, +))) of work, \(short(runs.reduce(0) { $0 + $1.tokens })) tokens")
    }
}

/// What the agents brought in the last thirty days, each by itself.
struct ResultsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text("Last 30 days"), refresh: app.readResults) {
            LoadedContent(loaded: app.results) { results, _ in Yield(results: results, projects: app.projects.value ?? []) }
        }
        .named("Last 30 days")
        .follows(.results)
    }
}

/// One run by itself.
struct RunPage: View {
    var id: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let found = app.run(id)
        Page(name: found?.run.agent, refresh: app.readRuns) {
            LoadedContent(loaded: app.projects) { _, at in
                if let run = found?.run {
                    Group {
                        if let outcome = run.outcome {
                            RunSummary(run: run, outcome: outcome, project: found?.project ?? "", at: at)
                            if let number = run.pull ?? run.follows, let repository = found?.repository, let url = URL(string: "https://github.com/\(repository)/pull/\(number)") {
                                Link(destination: url) {
                                    Row(title: Text("Pull request #\(String(number))")) { TechIcon(name: "github", symbol: "arrow.triangle.pull") } detail: { Text(verbatim: repository).oneLine() } end: {
                                        Image(systemName: "arrow.up.right").font(.app(.caption, .semibold)).foregroundStyle(Hue.gray.words)
                                    } under: {}
                                    .rows()
                                }
                                .buttonStyle(Pressable())
                            }
                            RunStages(run: run)
                        } else {
                            ActivityStage(activity: run.activity).card()
                            RunNow(run: run, at: at)
                        }
                    }
                    .frame(maxWidth: Ground.isTable ? .infinity : 720).frame(maxWidth: .infinity)
                } else {
                    EmptyScene("This run is no longer listed", systemImage: "clock.arrow.circlepath")
                }
            }
        }
        .named(found?.run.agent ?? Text(verbatim: ""))
        .follows(.projects)
    }
}
