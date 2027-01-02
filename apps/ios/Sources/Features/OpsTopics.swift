import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A way from a repository to the same question about its project alone.
private struct ToProject<Line: View>: View {
    var topic: Topic
    var place: Repository
    @ViewBuilder var line: Line
    @Environment(AppModel.self) private var app

    var body: some View {
        let project = app.projects.value?.first { $0.repositories.contains { $0.id == place.id } }
        NavigationLink(value: Place.topic(topic, project: project?.name ?? place.name)) { line }.buttonStyle(Pressable())
    }
}

private struct Summary<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: 12) { content }.padding(Space.margin).card() }
}

/// GitHub Actions: where the default branch fails, where it runs, and where all is well.
struct ChecksTopic: View {
    var places: [Repository]
    var at: Date

    var body: some View {
        let known = places.filter { $0.actions.workflows != nil }
        let failing = known.filter { !$0.failing.isEmpty }.sorted { $0.failing[0].started > $1.failing[0].started }
        let rest = known.filter(\.failing.isEmpty)
        let going = rest.filter { !$0.goingWorkflows.isEmpty }, still = rest.filter(\.goingWorkflows.isEmpty)
        let well = still.filter { !$0.latestWorkflows.isEmpty }.sorted { last($0) > last($1) }
        Summary {
            Split(parts: [
                .init(name: "Failing", count: failing.count, hue: .red), .init(name: "Running", count: going.count, hue: .blue),
                .init(name: "Passing", count: well.count, hue: .green), .init(name: "No workflows", count: still.count - well.count, hue: .gray),
                .init(name: "Not known", count: places.count - known.count, hue: .gray, isPale: true),
            ])
        }
        ShortSection("Failing", items: failing, most: 4, texts: Self.texts) { place in
            ToProject(topic: .checks, place: place) { row(place, place.failing[0], more: place.failing.count - 1) }
        }
        ShortSection("Running", items: going, most: 2, texts: Self.texts) { place in
            ToProject(topic: .checks, place: place) { row(place, place.goingWorkflows[0], more: place.goingWorkflows.count - 1) }
        }
        ShortSection("Passing", items: well, most: 3, texts: Self.texts) { place in
            ToProject(topic: .checks, place: place) { row(place, place.latestWorkflows[0], more: place.latestWorkflows.count - 1) }
        }
    }

    private static func texts(_ place: Repository) -> [String] { [place.name, place.repository] + place.latestWorkflows.map(\.name) }

    private func last(_ place: Repository) -> Date { place.latestWorkflows.first?.started ?? .distantPast }

    private func row(_ place: Repository, _ flow: Workflow, more: Int) -> some View {
        Row(title: Text(verbatim: place.name), way: .on) {
            ProjectTile(place)
        } detail: {
            let name = Text(verbatim: flow.name).foregroundStyle(flow.state == .passed ? Hue.gray.words : flow.state.hue.words)
            (more > 0 ? Text("\(name) and \(more) more") : name).oneLine()
            if flow.state != .passed, !flow.title.isEmpty, flow.title != flow.name { Text(verbatim: Headline(flow.title).words).font(.app(.footnote)).oneLine() }
        } end: {
            if flow.isGoing, let share = flow.share { EndShare(share: share) } else {
                VStack(alignment: .trailing, spacing: 4) {
                    When(date: flow.finished ?? flow.started, at: at)
                    if place.actions.past.count > 1 { WorkflowColumns(actions: place.actions, at: at, most: 8, width: 4).frame(height: 18) }
                }
            }
        } under: {
        }
    }
}

/// A package with a hole, wherever it is used: one remedy closes it in all places.
private struct Remedy: Identifiable {
    var hole: Hole
    var places: [Repository]
    var id: String { "\(hole.ecosystem) \(hole.package.lowercased())" }
}

struct HolesTopic: View {
    var places: [Repository]

    var body: some View {
        let holes = places.flatMap(\.holes)
        if holes.isEmpty {
            Nothing(words: "No known holes", unknown: places.count { !$0.isKnown })
        } else {
            Summary { Split(parts: Self.parts(holes)) }
            ShortSection("Close these first", items: remedies, most: 4, texts: { [$0.hole.package] + $0.places.map(\.name) }) { each in
                Link(destination: each.hole.url) { row(each) }.buttonStyle(Pressable())
            }
            ShortSection("By project", items: places.filter { !$0.holes.isEmpty }.sorted { weight($0) > weight($1) }, most: 3, texts: { [$0.name] }) { place in
                ToProject(topic: .security, place: place) {
                    Row(title: Text(verbatim: place.name), way: .on) {
                        ProjectTile(place)
                    } detail: {
                        let pressing = place.holes.count(where: \.isPressing)
                        if pressing > 0 { Text("\(pressing) of them serious").foregroundStyle(Hue.red.words).oneLine() } else { Text("None of them serious").oneLine() }
                    } end: {
                        Text(place.holes.count, format: .number)
                    } under: {
                        SplitBar(parts: Self.parts(place.holes), height: 6)
                    }
                }
            }
        }
    }

    static func parts(_ holes: [Hole]) -> [Split.Part] {
        func count(_ severity: DevelopmentAlertSeverity) -> Int { holes.count { $0.severity == severity } }
        return [
            .init(name: "Critical", count: count(.critical), hue: .red), .init(name: "High", count: count(.high), hue: .red, isPale: true),
            .init(name: "Moderate", count: count(.moderate), hue: .amber), .init(name: "Low", count: count(.low) + count(.other), hue: .gray),
        ]
    }

    private func weight(_ place: Repository) -> Int { place.holes.count(where: \.isPressing) * 1000 + place.holes.count }

    /// The serious ones, those that help the most projects first.
    private var remedies: [Remedy] {
        var found: [String: Remedy] = [:]
        for place in places {
            for hole in place.holes where hole.isPressing {
                let new = Remedy(hole: hole, places: [place])
                guard var known = found[new.id] else {
                    found[new.id] = new
                    continue
                }
                known.places.append(place)
                if hole.severity == .critical { known.hole.severity = .critical }
                if known.hole.fixed.compare(hole.fixed, options: .numeric) == .orderedAscending { known.hole.fixed = hole.fixed }
                found[new.id] = known
            }
        }
        return found.values.sorted { one, other in
            let (mine, yours) = (one.hole.severity == .critical ? 1 : 0, other.hole.severity == .critical ? 1 : 0)
            return (yours, other.places.count, one.id) < (mine, one.places.count, other.id)
        }
    }

    private func row(_ each: Remedy) -> some View {
        Row(title: Text(verbatim: each.hole.package)) {
            TechIcon(name: each.hole.package, source: each.hole.ecosystem, symbol: "shippingbox")
        } detail: {
            (each.hole.fixed.isEmpty ? Text("no version without it yet") : Text("closed by \(each.hole.fixed)")).oneLine()
            Text(verbatim: each.places.map(\.name).formatted(.list(type: .and))).font(.app(.footnote)).oneLine()
        } end: {
            Sign(Text(each.hole.severity.title), "exclamationmark.shield.fill", each.hole.severity.hue).font(.app(.footnote)).fixedSize()
        } under: {
        }
    }
}

/// Which versions are out, and what waits for the next one.
struct VersionsTopic: View {
    var places: [Repository]
    var at: Date

    var body: some View {
        let all = places.filter { $0.development?.release != nil }
        let waiting = all.filter { $0.unreleased > 0 }.sorted { $0.unreleased > $1.unreleased }
        let done = all.filter { $0.unreleased == 0 }.sorted { $0.released > $1.released }
        if all.isEmpty {
            Nothing(words: "No versions yet", unknown: places.count { !$0.isKnown })
        } else {
            Summary {
                Split(parts: [
                    .init(name: "To release", count: waiting.count, hue: .amber), .init(name: "Up to date", count: done.count, hue: .green),
                    .init(name: "Without versions", count: places.count - all.count, hue: .gray),
                ])
            }
            ShortSection("Waits for a version", items: waiting, most: 4, texts: { [$0.name] }) { place in ToProject(topic: .releases, place: place) { row(place) } }
            ShortSection("Up to date", items: done, most: 3, texts: { [$0.name] }) { place in ToProject(topic: .releases, place: place) { row(place) } }
        }
    }

    private func row(_ place: Repository) -> some View {
        let release = place.development?.release, news = place.unreleased > 0 ? (place.development?.news ?? []) : []
        return Row(title: Text(verbatim: place.name), way: .on) {
            ProjectTile(place)
        } detail: {
            if let release { Since(release: release, at: at) }
        } end: {
            Text(verbatim: release?.version ?? "")
        } under: {
            if !news.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(news.prefix(2).enumerated()), id: \.offset) { _, commit in
                        Label { Text(verbatim: Headline(commit.title).words).lineLimit(1) } icon: { Image(systemName: Headline(commit.title).kind.symbol).imageScale(.small) }
                    }
                }
                .font(.app(.footnote)).foregroundStyle(Hue.gray.words)
            }
        }
    }
}
