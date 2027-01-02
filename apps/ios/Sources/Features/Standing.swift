import MisotoComponents
import MisotoTheme
import SwiftUI

/// How one project or all of them stand, in four answers. Each leads to its page.
struct Standing: View {
    var places: [Repository]
    /// Nil: all of them.
    var project: String?
    var at: Date
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Space.gap, alignment: .top), count: size.isAccessibilitySize ? 1 : Ground.across)
        LazyVGrid(columns: columns, spacing: Space.gap) {
            tile(.checks, checks)
            tile(.security, holes)
            tile(.packages, packages)
            tile(.releases, project == nil ? releases : version)
        }
    }

    private struct Answer {
        /// Nil while they are on their way.
        var words: Text?
        var detail: Text?
        var hue: Hue?
        /// What the whole is made of. Empty where nothing is known to count.
        var parts: [Split.Part] = []
    }

    private func tile(_ topic: Topic, _ answer: Answer) -> some View {
        NavigationLink(value: Place.topic(topic, project: project)) {
            Tile(title: topic.title, symbol: topic.symbol, words: answer.words, detail: answer.detail, hue: answer.hue, parts: answer.parts)
        }
        .buttonStyle(Pressable())
    }

    private var checks: Answer {
        let flows = places.flatMap(\.latestWorkflows), failing = places.flatMap(\.failing), going = places.flatMap(\.goingWorkflows)
        let parts: [Split.Part] = [
            .init(name: "Failing", count: failing.count, hue: .red), .init(name: "Running", count: going.count, hue: .blue),
            .init(name: "Passing", count: max(flows.count - failing.count, 0), hue: .green),
        ]
        if let first = failing.first {
            return Answer(words: Text("\(failing.count) failed"), detail: failing.count > 1 ? Text("\(first.name) and \(failing.count - 1) more") : Text(verbatim: first.name), hue: .red, parts: parts)
        }
        if let first = going.first { return Answer(words: Text("Running"), detail: Text(verbatim: first.name), hue: .blue, parts: parts) }
        if let missing = unknown({ $0.actions.workflows == nil }, \.actions.problem) { return missing }
        return flows.isEmpty
            ? Answer(words: Text("None"), detail: Text("No workflows here")) : Answer(words: Text("All well"), detail: Text("\(flows.count) workflows"), hue: .green, parts: parts)
    }

    /// Nothing wrong is good news only where everything was read.
    private func unknown(_ isMissing: (Repository) -> Bool, _ problem: (Repository) -> String) -> Answer? {
        if places.contains(where: { !problem($0).isEmpty || !$0.problem.isEmpty }) {
            return Answer(words: Text("Unknown"), detail: Text("GitHub did not answer"))
        }
        return places.contains(where: isMissing) ? Answer() : nil
    }

    private var holes: Answer {
        let all = places.flatMap(\.holes), pressing = all.count(where: \.isPressing)
        if all.isEmpty, places.contains(where: \.isUnguarded) {
            return Answer(words: Text("Not watched"), detail: Text("Alerts are off on GitHub"))
        }
        if all.isEmpty, let missing = unknown({ $0.development == nil }, \.unread) { return missing }
        if all.isEmpty, places.contains(where: { $0.development?.guarded == nil }) {
            return Answer(words: Text("Unknown"), detail: Text("GitHub does not say"))
        }
        if all.isEmpty { return Answer(words: Text("No holes"), detail: Text("None that GitHub knows"), hue: .green, parts: [.init(name: "Passing", count: 1, hue: .green)]) }
        return Answer(
            words: pressing > 0 ? Text("\(pressing) serious") : Text("\(all.count) holes"), detail: Text("\(all.count) packages affected"),
            hue: pressing > 0 ? .red : .amber, parts: HolesTopic.parts(all))
    }

    /// Repositories where updates wait, against those without any.
    private var packages: Answer {
        let outdated = places.reduce(0) { $0 + $1.outdated }, pulls = places.flatMap(\.updates).count
        if outdated == 0, let missing = unknown({ $0.development == nil }, \.unread) { return missing }
        let waiting = places.count { $0.outdated > 0 }, parts = Self.parts(waiting: waiting, done: places.count - waiting)
        return outdated == 0
            ? Answer(words: Text("None wait"), detail: Text("No open update requests"), hue: .green, parts: parts)
            : Answer(words: Text("\(outdated) updates"), detail: Text("\(pulls) pull requests"), hue: .amber, parts: parts)
    }

    private static func parts(waiting: Int, done: Int) -> [Split.Part] { [.init(name: "Waiting", count: waiting, hue: .amber), .init(name: "Up to date", count: done, hue: .green)] }

    /// Repositories with something that waits for the next version, against those where all is out.
    private var released: [Split.Part] {
        let all = places.filter { $0.development?.release != nil }, waiting = all.count { $0.unreleased > 0 }
        return Self.parts(waiting: waiting, done: all.count - waiting)
    }

    private var releases: Answer {
        let all = places.filter { $0.development?.release != nil }, waiting = all.count { $0.unreleased > 0 }
        if all.isEmpty { return unknown({ $0.development == nil }, \.unread) ?? Answer(words: Text("None"), detail: Text("No releases yet")) }
        return Answer(words: waiting == 0 ? Text("All released") : Text("\(waiting) to release"), detail: Text("\(all.count) with releases"), hue: waiting == 0 ? .green : .amber, parts: released)
    }

    private var version: Answer {
        // The first one with versions stands for the project.
        guard let place = places.first(where: { $0.development?.release != nil }), let release = place.development?.release else {
            return unknown({ $0.development == nil }, \.unread) ?? Answer(words: Text("None"), detail: Text("No versions yet"))
        }
        let detail =
            switch release.since {
            case nil: Text("Released \(ago(release.published, at: at))")
            case 0: Text("Everything is released")
            case let waiting?: Text("\(waiting) unreleased")
            }
        return Answer(words: Text(verbatim: release.version), detail: detail, hue: place.unreleased > 0 ? .amber : .green, parts: released)
    }
}

/// An answer with what it is made of. Those side by side have each thing at the same height.
private struct Tile: View {
    var title: LocalizedStringResource
    var symbol: String
    /// Nil while they are on their way.
    var words: Text?
    var detail: Text?
    /// Nil where there is nothing to judge.
    var hue: Hue?
    var parts: [Split.Part]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: 8) {
                WorkIcon(symbol: symbol, tint: (hue ?? .gray).tint, size: 28)
                Text(title).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk)
                Spacer(minLength: 0)
                Chevron()
            }
            VStack(alignment: .leading, spacing: 1) {
                Awaited(words, width: 72).font(.app(.title3).monospacedDigit()).foregroundStyle(hue == .red ? Hue.red.words : theme.ink).contentTransition(.numericText())
                Awaited(detail, width: 110).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            if parts.contains(where: { $0.count > 0 }) { SplitBar(parts: parts, height: 6) } else { Capsule().fill(Hue.gray.tint.soft).frame(height: 6) }
        }
        .padding(Space.margin)
        .card()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
