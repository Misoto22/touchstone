import SwiftUI

/// The colours of a text, stretch by stretch. Each is laid on when it comes in sight, so that a long file opens as fast as a short one.
@MainActor
final class Stretches {
    struct Mark: Sendable { var place: NSRange, tint: CodeTint }
    struct Stretch: Sendable { var place: NSRange, marks: [Mark], open: UInt32 }

    /// Lays the colours of one on the page.
    var paint: (Stretch) -> Void = { _ in }
    private var all: [Stretch] = []
    private var done: Set<Int> = []
    private var looking: Task<Void, Never>?
    private var seen = NSRange()
    /// Lines of one, and letters beyond which a file stays plain.
    private nonisolated static let lines = 160, most = 1_500_000

    /// - Parameter isNew: Other words are to stand there. Otherwise some were written, and the old colours stay until the new are known.
    func look(at text: String, in language: Language?, isNew: Bool) {
        looking?.cancel()
        if isNew { (all, done) = ([], []) }
        guard let language, text.utf8.count < Self.most else { return }
        // What is in sight first has its colours at once.
        if isNew, let first = Self.next(text[...], at: 0, language, open: 0) { (all, done) = ([first.stretch], [0]); paint(first.stretch) }
        looking = Task {
            if !isNew, (try? await Task.sleep(for: .milliseconds(90))) == nil { return }
            let found = await Self.cut(text, language)
            guard !Task.isCancelled else { return }
            (all, done) = (found, isNew ? [0] : [])
            show(seen)
        }
    }

    func show(_ place: NSRange) {
        seen = place
        // They stand in order.
        var low = 0, high = all.count
        while low < high { let middle = (low + high) / 2; if NSMaxRange(all[middle].place) <= place.location { low = middle + 1 } else { high = middle } }
        while low < all.count, all[low].place.location <= NSMaxRange(place) {
            if done.insert(low).inserted { paint(all[low]) }
            low += 1
        }
    }

    @concurrent private static func cut(_ text: String, _ language: Language) async -> [Stretch] {
        var found: [Stretch] = [], rest = text[...], at = 0
        while !rest.isEmpty, !Task.isCancelled, let next = next(rest, at: at, language, open: found.last?.open ?? 0) {
            found.append(next.stretch)
            (rest, at) = (next.rest, NSMaxRange(next.stretch.place))
        }
        return found
    }

    nonisolated private static func next(_ text: Substring, at: Int, _ language: Language, open: UInt32) -> (stretch: Stretch, rest: Substring)? {
        guard !text.isEmpty else { return nil }
        let bytes = text.utf8
        var end = bytes.startIndex, lines = 0
        while end < bytes.endIndex, lines < Self.lines {
            if bytes[end] == 10 { lines += 1 }
            end = bytes.index(after: end)
        }
        let code = String(text[..<end]), lit = codeLit(code: code, language: language, open: open, isGrowing: false)
        var marks: [Mark] = [], place = at, byte = code.utf8.startIndex
        for run in lit.runs {
            var left = Int(run.length), length = 0
            while left > 0, byte < code.utf8.endIndex {
                let value = code.utf8[byte]
                // Letters of four bytes are two for AppKit and UIKit.
                if value & 0xC0 != 0x80 { length += value >= 0xF0 ? 2 : 1 }
                byte = code.utf8.index(after: byte)
                left -= 1
            }
            if run.tint != .plain { marks.append(Mark(place: NSRange(location: place, length: length), tint: run.tint)) }
            place += length
        }
        return (Stretch(place: NSRange(location: at, length: place - at), marks: marks, open: lit.open), text[end...])
    }
}

/// Where the lines of a text begin.
struct LineStarts {
    private(set) var starts = [0]

    init(_ text: NSString = "") {
        let length = text.length
        guard length > 0 else { return }
        var letters = [unichar](repeating: 0, count: length)
        text.getCharacters(&letters, range: NSRange(location: 0, length: length))
        for at in 0..<length where letters[at] == 10 { starts.append(at + 1) }
    }

    var count: Int { starts.count }

    /// The line that a letter is in, from nought.
    func line(of place: Int) -> Int {
        var low = 0, high = starts.count
        while low + 1 < high { let middle = (low + high) / 2; if starts[middle] <= place { low = middle } else { high = middle } }
        return low
    }
}
