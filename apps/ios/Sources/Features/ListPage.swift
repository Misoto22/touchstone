import MisotoComponents
import MisotoTheme
import SwiftUI

/// The lists about a project in full, beside each other: its work, or what it is made of.
struct ListPage: View {
    @State var list: Place.List
    var project: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let peers: [Place.List] = [.parts, .dependencies].contains(list) ? [.parts, .dependencies] : [.pulls, .issues, .changes, .releases]
        SidePages(selection: $list, choices: peers.map { .init(value: $0, name: $0.title, symbol: $0.symbol) }, refresh: app.readProjects) { list in
            LoadedContent(loaded: app.projects) { _, at in
                if let project = app.project(project) {
                    switch list {
                    case .pulls: Pulls(project: project, at: at)
                    case .issues: Issues(project: project, at: at)
                    case .changes: Commits(project: project, at: at)
                    case .releases: TopicReleases(project: project, at: at)
                    case .parts: ProjectParts(project: project, at: at)
                    case .dependencies: Dependencies(project: project)
                    }
                } else {
                    Gone()
                }
            }
        }
        .named(Text(list.title))
        .follows(.projects)
    }
}

extension Place.List {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .pulls: "Pull requests"
        case .issues: "Issues"
        case .changes: "Latest changes"
        case .releases: "Releases"
        case .parts: "Components"
        case .dependencies: "Dependencies"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .pulls: "arrow.triangle.pull"
        case .issues: "smallcircle.filled.circle"
        case .changes: "clock.arrow.circlepath"
        case .releases: "tag"
        case .parts: "square.stack.3d.up"
        case .dependencies: "point.3.connected.trianglepath.dotted"
        }
    }
}

/// Those of the agents by what is left to do with them, then those of anybody else.
private struct Pulls: View {
    var project: Project
    var at: Date

    private struct Entry: Identifiable {
        var matter: Matter
        var pull: Pull
        var id: URL { pull.url }
    }

    private struct Open: Identifiable {
        var change: Change
        var id: URL { change.url }
    }

    var body: some View {
        let waiting: [Entry] = project.matters.compactMap { matter in
            switch matter.kind {
            case .decide(let pull), .ready(let pull), .stuck(let pull): Entry(matter: matter, pull: pull)
            case .failing, .holes: nil
            }
        }
        let known = Set(waiting.map(\.id))
        let rest = project.repositories.flatMap(\.changes).filter { !known.contains($0.url) }.sorted { $0.updated > $1.updated }
        if waiting.isEmpty, rest.isEmpty { Nothing(words: "No open pull requests", unknown: project.repositories.count { !$0.isKnown }) }
        ShortSection("From the agents", items: waiting, most: 5) { each in
            Link(destination: each.pull.url) {
                Row(title: Text(verbatim: Headline(each.pull.title).words), lines: 2) {
                    WorkIcon(symbol: each.matter.symbol, tint: each.matter.hue.tint, size: 40)
                } detail: {
                    each.matter.words.foregroundStyle(each.matter.hue.words).oneLine()
                    if !each.pull.reason.isEmpty { Text(verbatim: each.pull.reason).font(.app(.footnote)).lineLimit(2) }
                } end: {
                } under: {
                }
            }
            .buttonStyle(Pressable())
        }
        ShortSection("Open pull requests", items: rest.map(Open.init), most: 8, texts: { [$0.change.title, "#\($0.change.number)"] }) { each in
            Link(destination: each.id) { row(each.change) }.buttonStyle(Pressable())
        }
        let updates = project.repositories.flatMap(\.updates).count
        if updates > 0 {
            RowSection("Packages") {
                NavigationLink(value: Place.topic(.packages, project: project.name)) {
                    Row(title: Text("\(updates) package updates"), way: .on) { WorkIcon(symbol: "shippingbox", tint: Hue.gray.tint, size: 40) } detail: {} end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
        }
    }

    private func row(_ change: Change) -> some View {
        Row(title: Text(verbatim: Headline(change.title).words), lines: 2) {
            if let update = change.update { TechIcon(name: update.package, source: update.ecosystem, symbol: "shippingbox") } else {
                WorkIcon(symbol: "arrow.triangle.pull", tint: (change.draft ? .gray : change.checks.hue).tint, size: Space.icon)
            }
        } detail: {
            let when = "#\(change.number) · \(ago(change.updated, at: at))"
            if change.draft {
                Text("\(when) · \(Text("Draft"))").oneLine()
            } else if let words = change.checks.title {
                Text("\(when) · \(Text(words).foregroundStyle(change.checks.hue.words))").oneLine()
            } else {
                Text(verbatim: when).oneLine()
            }
        } end: {
        } under: {
        }
    }
}

private struct Issues: View {
    var project: Project
    var at: Date

    private struct Entry: Identifiable {
        var issue: DevelopmentIssue
        var id: URL { issue.url }
    }

    var body: some View {
        let known = project.repositories.compactMap(\.development)
        let issues = known.flatMap(\.issues).sorted { $0.updated > $1.updated }
        if issues.isEmpty { Nothing(words: "No open issues", unknown: project.repositories.count { !$0.isKnown }) }
        ShortSection("Open issues", count: known.reduce(0) { $0 + $1.openIssues }, items: issues.map(Entry.init), most: 12, texts: { [$0.issue.title, "#\($0.issue.number)"] }) { each in
            Link(destination: each.id) {
                Row(title: Text(verbatim: each.issue.title), lines: 2) {
                    WorkIcon(symbol: "smallcircle.filled.circle", tint: Hue.gray.tint, size: 40)
                } detail: {
                    Text(verbatim: "#\(each.issue.number) · \(ago(each.issue.updated, at: at))").oneLine()
                } end: {
                } under: {
                }
            }
            .buttonStyle(Pressable())
        }
    }
}

private struct Commits: View {
    var project: Project
    var at: Date

    private struct Entry: Identifiable {
        var place: Repository
        var commit: DevelopmentCommit
        var id: URL { commit.url }
    }

    var body: some View {
        let all = project.repositories.flatMap { place in (place.development?.commits ?? []).filter { !$0.isMerge }.map { Entry(place: place, commit: $0) } }
            .sorted { $0.commit.at > $1.commit.at }
        ShortSection("Commits", items: all, most: 12, inset: Headline.Mark.inset, texts: { [$0.commit.title] }) { each in
            let headline = Headline(each.commit.title)
            Link(destination: each.id) {
                Row(title: Text(verbatim: headline.words), lines: 2, minHeight: 0) {
                    Headline.Mark(kind: headline.kind)
                } detail: {
                    Text("\(Text(headline.kind.title)) · \(ago(each.commit.at, at: at))").of(each.place, in: project).oneLine()
                } end: {
                } under: {
                }
            }
            .buttonStyle(Pressable())
        }
    }
}
