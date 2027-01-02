import MisotoComponents
import MisotoTheme
import SwiftUI

extension Matter {
    /// What is asked of the reader.
    var words: Text { Text(asked) }
    /// The same outside of the app's own pages.
    var sentence: String { String(localized: asked) }

    private var asked: LocalizedStringResource {
        switch kind {
        case .decide(let pull): "Decide on #\(String(pull.number))"
        case .ready(let pull): "Merge #\(String(pull.number))"
        case .stuck(let pull): "Checks fail on #\(String(pull.number))"
        case .failing(let workflows): "\(workflows.map(\.name).formatted(.list(type: .and))) failed"
        case .holes(let holes): "\(holes.count) packages with a serious hole"
        }
    }

    /// It waits for a decision, and nothing is broken.
    var isCalm: Bool { hue != .red }

    var symbol: String {
        switch kind {
        case .decide: "person.fill.questionmark"
        case .ready: "arrow.triangle.merge"
        case .stuck, .failing: "xmark.octagon"
        case .holes: "exclamationmark.shield"
        }
    }

    var hue: Hue {
        switch kind {
        case .decide: .amber
        case .ready: .green
        case .failing, .holes, .stuck: .red
        }
    }
}

extension Matter {
    /// Where it is settled, or seen in full.
    var way: Place {
        switch kind {
        case .failing: .topic(.checks, project: project)
        case .holes: .topic(.security, project: project)
        case .decide, .ready, .stuck: .list(.pulls, project: project)
        }
    }

    /// It is about what runs, and not about a change somebody made.
    var isFailing: Bool { if case .failing = kind { true } else { false } }
    var isOps: Bool {
        switch kind {
        case .failing, .holes: true
        case .decide, .ready, .stuck: false
        }
    }
}

/// What a project asks of its owner, each with the way to it.
struct Attention: View {
    var matters: [Matter]

    var body: some View {
        ShortSection("Needs you", items: matters) { matter in
            NavigationLink(value: matter.way) { MatterRow(matter: matter, namesProject: false) }.buttonStyle(Pressable())
        }
    }
}

struct MatterRow: View {
    var matter: Matter
    /// Among those of other projects.
    var namesProject: Bool

    var body: some View {
        Row(title: namesProject ? Text(verbatim: matter.project) : matter.words, way: .on) {
            if namesProject { ProjectTile(name: matter.project, repositories: [matter.repository]) } else { WorkIcon(symbol: matter.symbol, tint: matter.hue.tint, size: 40) }
        } detail: {
            if namesProject { matter.words.foregroundStyle(matter.hue.words).oneLine() } else { detail.oneLine() }
        } end: {
        } under: {
        }
    }

    private var detail: Text {
        switch matter.kind {
        case .decide(let pull), .ready(let pull), .stuck(let pull): Text(verbatim: Headline(pull.title).words)
        case .failing(let flows): Text(verbatim: Headline(flows[0].title).words)
        case .holes(let holes): Text(verbatim: holes.prefix(3).map(\.package).formatted(.list(type: .and)))
        }
    }
}
