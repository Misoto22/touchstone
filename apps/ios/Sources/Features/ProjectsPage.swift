import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// All projects as their owner has sorted them: the main ones, and those on the side. What needs the owner comes first in each.
struct ProjectsPage: View {
    var tiles: Namespace.ID
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Page("Projects", picture: .headframe, refresh: app.readProjects) {
            LoadedContent(loaded: app.projects) { projects, at in
                let needing = projects.needing(app.outlook), sorted = projects.inTurn(after: needing)
                Briefing(projects: projects, needing: needing.count, commits: projects.reduce(0) { $0 + ($1.weeks.last?.commits ?? 0) }, allowance: app.outlook.allowance(at: at))
                if projects.isEmpty {
                    EmptyScene(
                        "No projects yet", systemImage: "square.stack.3d.up", description: Text("Name their folders when you start touchstone serve."))
                }
                let working = sorted.filter { $0.isBusy && $0.matters.isEmpty }
                let known = Set((needing + working).map(\.name)), rest = sorted.filter { !known.contains($0.name) }
                ProjectShelves(needing: needing, working: working, main: rest.filter(\.isMain), side: rest.filter { !$0.isMain }, at: at, tiles: tiles)
                Elsewhere("All projects") {
                    let needs = projects.flatMap { $0.needs ?? [] }, behind = needs.count(where: \.isBehind)
                    if !needs.isEmpty {
                        way(.dependencies, "Dependencies", "point.3.connected.trianglepath.dotted", behind > 0 ? Text("\(behind) behind the latest version") : Text("Which project uses which"))
                    }
                    way(.shelves, "Sort projects", "square.stack.3d.up", app.hidden.isEmpty ? Text("Main, side, or hidden") : Text("\(app.hidden.count) hidden"))
                }
            }
        }
        .homeBar()
        .follows(.projects)
    }

    private func way(_ place: Place, _ title: LocalizedStringResource, _ symbol: String, _ detail: Text) -> some View {
        NavigationLink(value: place) {
            Row(title: Text(title), way: .on) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: 40) } detail: { detail.oneLine() } end: {} under: {}
        }
        .buttonStyle(Pressable())
    }
}

extension [Project] {
    /// Those that need their owner first, then those at work, then by their last commit.
    fileprivate func inTurn(after needing: [Project]) -> [Project] {
        let names = Set(needing.map(\.name)), rest = filter { !names.contains($0.name) }
        return needing + rest.filter(\.isBusy) + rest.filter { !$0.isBusy }.sorted { ($0.lastCommit ?? .distantPast) > ($1.lastCommit ?? .distantPast) }
    }
}

/// Where a project is kept.
struct ShelfPicker: View {
    var project: Project
    @Environment(AppModel.self) private var app

    var body: some View {
        Picker("Keep it with", selection: Binding { project.shelf ?? .main } set: { shelf in
            Task { try? await app.change(.placeProject(project: project.name, shelf: shelf)) }
        }) {
            ForEach([ProjectShelf.main, .side, .hidden], id: \.self) { shelf in Label { Text(shelf.title) } icon: { Image(systemName: shelf.symbol) }.tag(shelf) }
        }
    }
}

extension ProjectShelf {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .main, .other: "Main projects"
        case .side: "Side projects"
        case .hidden: "Hidden"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .main, .other: "star"
        case .side: "tray"
        case .hidden: "eye.slash"
        }
    }
}

/// Every project, hidden ones too, with where it is kept.
struct ShelvesPage: View {
    @Environment(AppModel.self) private var app
    @State private var words = ""

    var body: some View {
        Page(refresh: app.readProjects) {
            LoadedContent(loaded: app.projects) { projects, _ in
                Text("Hidden projects are in no list and no count, and GitHub is not asked about them.").font(.app(.subheadline)).foregroundStyle(Hue.gray.words)
                VStack(spacing: Space.gap) {
                    group(.main, projects.filter(\.isMain))
                    group(.side, projects.filter { !$0.isMain })
                    group(.hidden, app.hidden)
                }
            }
        }
        .named("Sort projects")
        .looksFor($words)
        .follows(.projects)
    }

    private func group(_ shelf: ProjectShelf, _ projects: [Project]) -> some View {
        let shown = projects.filter { [$0.name].match(words) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Fold(title: shelf.title, items: shown, most: 40, isOpen: shelf == .main) {
            HStack(spacing: -6) { ForEach(shown.prefix(5)) { ProjectTile($0, size: 26) } }
        } line: { project in
            Row(title: Text(verbatim: project.name), endsInControl: true) { ProjectTile(project) } detail: {} end: { ShelfMenu(project: project, shelf: shelf) } under: {}
        }
    }
}

/// Only the icon of the shelf, and the names in the menu.
private struct ShelfMenu: View {
    var project: Project
    var shelf: ProjectShelf
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Menu { ShelfPicker(project: project).pickerStyle(.inline) } label: {
            HStack(spacing: 6) {
                Image(systemName: shelf.symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.accent).frame(width: 24)
                Image(systemName: "chevron.up.chevron.down").font(.app(.caption, .semibold)).foregroundStyle(theme.colors.tertiaryInk)
            }
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect)
        }
        .accessibilityLabel(Text("Keep \(project.name) with")).accessibilityValue(Text(shelf.title))
    }
}

private struct Briefing: View {
    var projects: [Project]
    /// How many need their owner.
    var needing: Int
    /// In all projects, this week.
    var commits: Int
    var allowance: [Allowance]

    var body: some View { Lead(sentence: sentence, facts: facts) }

    private var unknown: Int { projects.count { !$0.isKnown } }

    private var facts: Text {
        let count = Text("\(commits) commits this week")
        let done = unknown == 0 ? count : Text("\(count) · \(Text("\(unknown) projects not read yet"))")
        guard let most = allowance.max(by: { $0.used < $1.used }) else { return done }
        let used = most.used.formatted(.percent.precision(.fractionLength(0)))
        return Text("\(done) · \(Text("\(used) of the Claude allowance for \(Text(most.span)) is used"))")
    }

    private var sentence: Text {
        let working = projects.count { $0.matters.isEmpty && $0.isBusy }
        return switch (needing, working) {
        case (0, _) where unknown > 0: Text("Nothing needs you, as far as it is known.")
        case (0, 0): Text("All is quiet.")
        case (0, let working): Text("\(working) projects at work, none needs you.")
        case (let needing, _): Text("\(needing) projects need you.")
        }
    }
}

/// A project in one line: what it asks for, or what goes on, or else its version.
struct ProjectRow: View {
    var project: Project
    var at: Date
    /// Where its icon grows into the page of the project.
    var tiles: Namespace.ID?

    var body: some View {
        let matters = project.matters, run = project.running.first?.run, flow = project.goingWorkflows.first { $0.state == .running }
        Row(title: Text(verbatim: project.name), way: .on) {
            if let tiles { ProjectTile(project).matchedTransitionSource(id: project.name, in: tiles) } else { ProjectTile(project) }
        } detail: {
            ProjectStand(project: project, at: at)
            .oneLine()
        } end: {
            if let share = run?.clock(at: at).share ?? (matters.isEmpty ? flow?.share : nil) {
                EndShare(share: share)
            } else {
                PaceLine(weeks: project.weeks)
            }
        } under: {
        }
    }
}

/// How a project stands, in one line.
struct ProjectStand: View {
    var project: Project
    var at: Date

    var body: some View {
        let matters = project.matters, run = project.running.first?.run, flow = project.goingWorkflows.first { $0.state == .running }
        Group {
            if let first = matters.first {
                let words = first.words.foregroundStyle(first.hue.words)
                if matters.count > 1 { Text("\(words) · \(matters.count - 1) more") } else { words }
            } else if let run {
                Text("\(AgentLook(run.loop).title) · \(Text(run.activity.title))")
            } else if let flow {
                Text("\(flow.name) · \(flow.step)")
            } else if project.isBusy {
                Text("Queued")
            } else if !project.problem.isEmpty {
                Text(verbatim: project.problem).foregroundStyle(Hue.red.words)
            } else if let release = project.release {
                Text("\(release.version) · \(ago(project.lastCommit ?? release.published, at: at))")
            } else if let last = project.lastCommit {
                Text("Changed \(ago(last, at: at))")
            } else {
                Awaited(width: 120)
            }
        }
    }
}
