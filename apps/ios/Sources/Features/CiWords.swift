import MisotoComponents
import SwiftUI

extension CiJobState {
    var title: LocalizedStringResource {
        switch self {
        case .planned: "Not its turn yet"
        case .waiting: "Waits for approval"
        case .queued: "Queued"
        case .running: "Running"
        case .passed: "Passed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .skipped: "Skipped"
        case .unstarted: "No machine took it"
        case .other: "Ended"
        }
    }

    var symbol: String {
        switch self {
        case .planned: "circle.dotted"
        case .waiting: "hand.raised.fill"
        case .queued: "clock"
        case .running: "arrow.triangle.2.circlepath"
        case .passed: "checkmark"
        case .failed, .unstarted: "xmark"
        case .skipped: "forward.fill"
        case .cancelled, .other: "minus"
        }
    }

    var hue: Hue {
        switch self {
        case .waiting: .amber
        case .queued, .running: .blue
        case .passed: .green
        case .failed, .unstarted: .red
        case .planned, .cancelled, .skipped, .other: .gray
        }
    }
}

extension CiNode: Identifiable { public var id: String { key } }
extension CiStep: Identifiable { public var id: Int { number } }

extension CiNode {
    /// It is a matrix, or a workflow with several jobs of the same name.
    var isMany: Bool { jobs.count + legs.count > 1 }
    var isOpen: Bool { state == .planned || state == .queued || state == .waiting || state == .running }

    /// How much of it is done, as far as its steps or its usual time say.
    func share(at now: Date) -> Double {
        guard state == .running else { return isOpen ? 0 : 1 }
        guard let started, let usual, usual > 0, !isMany else { return share }
        // Never all of it, for it still runs.
        return min(now.timeIntervalSince(started) / usual, 0.97)
    }

    /// Seconds that it took longer than it does usually. Nil where that is nothing to speak of.
    func late(at now: Date) -> Double? {
        guard let started, let usual, state != .planned, state != .skipped, state != .cancelled else { return nil }
        let more = (finished ?? now).timeIntervalSince(started) - usual
        return more > max(usual * 0.25, 10) ? more : nil
    }
}

extension CiFault {
    var title: LocalizedStringResource {
        switch kind {
        case .billing: "GitHub refuses to run it: a payment"
        case .runner: "No machine for it"
        case .approval: "Waits for an approval"
        case .secret: "A secret is missing or wrong"
        case .foreign: "No right to another repository"
        case .setting: "A setting on GitHub forbids it"
        case .push: "Its push was refused"
        case .file: "Something is not where it looks"
        case .disk: "The disk is full"
        case .slow: "It took too long"
        case .network: "The network failed"
        case .upstream: "A service it asks gives nothing"
        case .test: "A test failed"
        case .check: "A check failed"
        case .other: "It failed"
        }
    }

    /// What helps.
    var advice: LocalizedStringResource {
        switch who {
        case .again: "Running it again is mostly enough"
        case .owner: "Only you can do this, on GitHub"
        case .agent: "An agent can look into it"
        }
    }
}

extension Workflow {
    /// It brings something out, and does not only check it. Its name is only asked where its file could not be read.
    var bringsOut: Bool {
        delivers ?? !Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).isDisjoint(with: ["deploy", "deployment", "release", "publish", "pages", "cd", "delivery", "ship", "testflight", "upload"])
    }
}
