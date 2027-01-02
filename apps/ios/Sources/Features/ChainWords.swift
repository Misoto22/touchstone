import MisotoComponents
import SwiftUI

extension ChainKind: Identifiable {
    public var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .code: "Code"
        case .ci: "CI"
        case .runner: "Machine"
        case .build: "Build"
        case .delivery: "Delivery"
        case .environment: "Production"
        case .address: "Address"
        }
    }

    var symbol: String {
        switch self {
        case .code: "chevron.left.forwardslash.chevron.right"
        case .ci: "checklist"
        case .runner: "server.rack"
        case .build: "shippingbox"
        case .delivery: "paperplane"
        case .environment: "person.2"
        case .address: "globe"
        }
    }

    /// What an agent can set up where this is missing.
    var gap: String? {
        switch self {
        case .ci: "ci"
        case .build: "build"
        case .delivery, .environment: "production"
        case .code, .runner, .address: nil
        }
    }
}

extension ChainAim: Identifiable {
    public var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .preview: "Preview"
        case .staging: "Staging"
        case .production: "Production"
        }
    }

    var symbol: String {
        switch self {
        case .preview: "eye"
        case .staging: "testtube.2"
        case .production: "person.2"
        }
    }
}

extension ChainState {
    var hue: Hue {
        switch self {
        case .well: .green
        case .moving: .blue
        case .slow: .amber
        case .broken: .red
        case .unknown, .absent: .gray
        }
    }

    /// For the whole of a chain.
    var title: LocalizedStringResource {
        switch self {
        case .well: "All well"
        case .moving: "On its way"
        case .slow: "Works, but slowly"
        case .broken: "Broken"
        case .unknown: "Not all is known"
        case .absent: "Not complete"
        }
    }

    var symbol: String {
        switch self {
        case .well: "checkmark.circle.fill"
        case .moving: "arrow.right.circle"
        case .slow: "tortoise"
        case .broken: "xmark.circle.fill"
        case .unknown: "questionmark.circle"
        case .absent: "circle.dashed"
        }
    }
}

extension ChainLink: Identifiable {
    public var id: ChainKind { kind }

    /// Where a tap on it goes.
    func way(in project: String) -> Place? {
        if let run { return .workflow(run, in: repository) }
        if let place { return .deployed(place.id) }
        if !bundle.isEmpty { return .release(bundle) }
        return switch kind {
        case .code: .list(.changes, project: project)
        case .ci: .topic(.checks, project: project)
        case .runner: .runners
        case .build, .delivery, .environment, .address: nil
        }
    }

    /// In a word or two, beneath its name.
    func short(at now: Date) -> Text {
        switch why {
        case .fine:
            switch kind {
            case .code, .delivery, .build: since.map { Text(verbatim: ago($0, at: now)) } ?? Text("Well")
            case .runner: said.isEmpty ? Text(verbatim: "GitHub") : Text(verbatim: said)
            case .ci: Text("Passed")
            case .environment: said.isEmpty ? Text("Runs") : Text(verbatim: said)
            case .address: place?.milliseconds.map { Text("\($0) ms") } ?? Text("Answers")
            }
        case .notRead: Text("Not read yet")
        case .notSetUp: Text("Not set up")
        case .neverRan: Text("Did not run yet")
        case .unreadable: Text("Cannot be read")
        case .failed, .deployFailed: Text("Failed")
        case .running: share.map { Text($0, format: .percent.precision(.fractionLength(0))) } ?? Text("Running")
        case .slower: Text("Slower")
        case .notBegun: Text("Did not begin")
        case .noMachine: Text(fault?.kind == .billing ? "Refused" : "None there")
        case .noRoom: Text("All busy")
        case .byHost: place.map { Text(verbatim: $0.hostName) } ?? Text("By itself")
        case .byHand: Text("By hand")
        case .deploying: Text("Deploying")
        case .stopped: Text("Stopped")
        case .unhealthy: Text("Unwell")
        case .down: Text("No answer")
        case .slowAnswer: place?.milliseconds.map { Text("\($0) ms") } ?? Text("Slow")
        case .unchecked: Text("Not checked")
        }
    }

    /// One plain sentence: what is wrong, or what is missing.
    var reason: Text {
        if let fault { return Text(fault.title) }
        return switch why {
        case .unreadable: Text("GitHub does not let it be read")
        case .failed: Text("\(said) failed")
        case .deployFailed: Text("The last deployment failed")
        case .notBegun: Text("\(said) did not begin")
        case .noMachine: Text("No machine for its jobs is there")
        case .noRoom: Text("All of its machines are busy")
        case .stopped: Text("It does not run")
        case .unhealthy: Text("A service in it is not well")
        case .down: place?.reason.map { Text("\(said): \($0)") } ?? Text("\(said) does not answer")
        case .slower, .slowAnswer: Text("\(said) is slower than it should be")
        case .notSetUp:
            switch kind {
            case .ci: Text("Nothing checks a change yet")
            case .delivery, .environment: Text("Nothing brings a change to people yet")
            default: Text("Not set up")
            }
        default: Text(kind.title)
        }
    }

    /// What a program said of it, where that helps.
    var detail: String { fault?.said ?? (why == .unreadable ? said : "") }

    /// The run that an agent could look into.
    var mends: Int? { state == .broken && fault?.who != .owner ? run : nil }
}

extension Chain: Identifiable {
    public var id: String { project }

    /// What is to be looked at first: what is broken, or else what is missing.
    var pressing: ChainLink? {
        if let broken, links.indices.contains(broken) { return links[broken] }
        return links.first { $0.state == .absent && $0.kind.gap != nil }
    }

    /// In one word, with where it is.
    var sign: Sign {
        guard state == .broken, let broken, links.indices.contains(broken) else { return Sign(Text(state.title), state.symbol, state.hue) }
        return Sign(Text("Broken at \(Text(links[broken].kind.title))"), state.symbol, state.hue)
    }

    /// What is ill first, then what moves, then what nobody knows.
    var rank: Int {
        switch state {
        case .broken: 0
        case .moving: 1
        case .slow: 2
        case .unknown: 3
        case .absent: 4
        case .well: 5
        }
    }
}
