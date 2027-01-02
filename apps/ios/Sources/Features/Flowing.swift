import Foundation
import SwiftUI

/// The answer that a session writes now. It comes in pieces of any size, and is shown letter by letter at the pace in which it comes.
@MainActor @Observable
final class Flowing {
    /// What stands on the page so far, made ready for it.
    private(set) var pieces: [ProsePiece] = []
    /// Something is being written, or not all of it stands there yet.
    private(set) var isOn = false
    /// Letters at the end that only just came.
    static let fresh = 24

    @ObservationIgnored private(set) var text = ""
    /// Where it is to stand when all of it is there.
    @ObservationIgnored weak var sight: Sight?
    @ObservationIgnored private var isWhole = false
    @ObservationIgnored private var id: Int?
    @ObservationIgnored private var standing = Standing()
    @ObservationIgnored private var rest: Substring = ""
    @ObservationIgnored private var pace: Task<Void, Never>?

    func take(_ flown: Flown) {
        if flown.id != id || flown.isFirst {
            clear()
            id = flown.id
        }
        add(flown.text)
        isWhole = flown.isWhole
    }

    /// The record of the session has an answer now. Gives whether it is this one, which then goes on to be shown until all of it stands.
    func isSame(as said: String) -> Bool {
        let said = said.trimmingCharacters(in: .whitespacesAndNewlines), mine = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOn, !mine.isEmpty, said.hasPrefix(mine) || isWhole && mine.hasPrefix(said) else { return false }
        // The record was faster than the line.
        if !isWhole, said.count > mine.count { add(String(said.dropFirst(mine.count))) }
        isWhole = true
        return true
    }

    /// It came letter by letter, and need not come out of the paper again.
    func hasShown(_ passage: Passage) -> Bool {
        guard case .said(_, let said) = passage, !text.isEmpty else { return false }
        return said.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    }

    func clear() {
        pace?.cancel()
        (pace, text, rest, standing, isWhole) = (nil, "", "", Standing(), false)
        if isOn { (isOn, pieces) = (false, []) }
    }

    private func add(_ more: String) {
        guard !more.isEmpty else { return }
        text += more
        rest += more
        if !isOn { isOn = true }
        if pace == nil { pace = Task { await show() } }
    }

    private func show() async {
        while !Task.isCancelled, !(isWhole && rest.isEmpty) {
            if !rest.isEmpty {
                // The more waits, the faster it goes, so that it is never far behind and never stands still for long.
                let count = max(1, rest.count / 12)
                let more = String(rest.prefix(count))
                rest = rest.dropFirst(count)
                let grown = await Self.grown(standing, by: more)
                guard !Task.isCancelled else { return }
                standing = grown
                pieces = grown.pieces
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        // Its last letters come out of the paper too.
        try? await Task.sleep(for: .milliseconds(120))
        await sight?.awaitsMuch()
        guard !Task.isCancelled else { return }
        sight?.gather()
        (pace, isOn) = (nil, false)
    }

    /// What stands on the page, in two parts: pieces that will not change any more, and the one that is being written.
    private struct Standing: Sendable {
        var settled: [ProsePiece] = []
        var open = ""
        var last: [ProsePiece] = []
        var pieces: [ProsePiece] { settled + last }
    }

    @concurrent private static func grown(_ standing: Standing, by more: String) async -> Standing {
        var now = standing
        now.open += more
        // What stands before an empty line stays as it is, unless it is code that goes on.
        if let gap = now.open.range(of: "\n\n", options: .backwards), gap.upperBound < now.open.endIndex {
            let before = ProsePiece.pieces(of: String(now.open[..<gap.lowerBound]), like: now.last)
            if before.last?.isOpen != true {
                now.settled += before
                (now.open, now.last) = (String(now.open[gap.upperBound...]), [])
            }
        }
        now.last = ProsePiece.pieces(of: now.open, like: now.last, isGrowing: true)
        return now
    }

    #if DEBUG
        func play(_ text: String) async {
            guard id == nil else { return }
            var place = text.startIndex, isFirst = true
            while place < text.endIndex, !Task.isCancelled {
                let end = text.index(place, offsetBy: Int.random(in: 2...30), limitedBy: text.endIndex) ?? text.endIndex
                take(Flown(id: 1, text: String(text[place..<end]), isFirst: isFirst, isWhole: false))
                (place, isFirst) = (end, false)
                try? await Task.sleep(for: .milliseconds(Int.random(in: 30...180)))
            }
        }
    #endif
}

/// What a session writes now, with the newest letters just coming out of the paper.
struct FlowingProse: View {
    var flowing: Flowing

    var body: some View { Prose(pieces: flowing.pieces, fresh: Flowing.fresh) }
}
