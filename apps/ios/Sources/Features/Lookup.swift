import MisotoMotion
import MisotoTheme
import SwiftUI

/// Words that are looked for in a text, and which of them the page is at.
struct Found: Equatable, Sendable {
    /// Where the words stand: the how-manieth piece of a stretch, the text in it, and the time they are said there.
    struct Spot: Equatable, Sendable { var piece: Int, text: Int, time: Int }

    static let here = "found"

    var words: String
    var spot: Spot?

    static let how: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    /// The same for one piece, so that the others need not be drawn again when the page goes on.
    func within(_ piece: Int) -> Found { Found(words: words, spot: spot?.piece == piece ? spot : nil) }
    func within(text: Int) -> Found { Found(words: words, spot: spot.flatMap { $0.text == text ? Spot(piece: $0.piece, text: 0, time: $0.time) : nil }) }

    func marked(_ said: AttributedString, at text: Int) -> AttributedString {
        var said = said, from = said.startIndex, time = 0
        while from < said.endIndex, let place = said[from...].range(of: words, options: Self.how) {
            let isHere = spot?.text == text && spot?.time == time
            said[place].backgroundColor = Hue.amber.tint.ink.opacity(isHere ? 0.75 : 0.26)
            if isHere { said[place].foregroundColor = Color(ColorPair(light: 0x201F1D, dark: 0x1A1918)) }
            (from, time) = (place.upperBound, time + 1)
        }
        return said
    }

    static func count(_ words: String, in text: String) -> Int {
        var count = 0, from = text.startIndex
        while from < text.endIndex, let place = text.range(of: words, options: how, range: from..<text.endIndex) { (from, count) = (place.upperBound, count + 1) }
        return count
    }
}

extension View {
    /// The one place that the page goes to.
    func marks(_ isHere: Bool) -> some View { background { if isHere { Color.clear.id(Found.here) } } }
}

/// Looks for words in all of a session.
@MainActor @Observable
final class Lookup {
    struct Hit: Equatable, Sendable { var stretch: String, spot: Found.Spot }

    var isOn = false
    var words = ""
    private(set) var hits: [Hit] = []
    /// Nil: nothing is found.
    private(set) var place: Int?
    private(set) var isLooking = false
    /// Counts how often the page is to go somewhere.
    private(set) var leaps = 0

    var hit: Hit? { place.flatMap { hits.indices.contains($0) ? hits[$0] : nil } }
    private var plain: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    func found(in stretch: String) -> Found? { isOn && !hits.isEmpty ? Found(words: plain, spot: hit?.stretch == stretch ? hit?.spot : nil) : nil }

    func look(in all: [TalkPart], isWhole: Bool) async {
        let words = plain
        guard isOn, !words.isEmpty else { (hits, place, isLooking) = ([], nil, false); return }
        let found = await Self.hits(of: words, in: all), before = hit
        guard !Task.isCancelled, words == plain else { return }
        hits = found
        isLooking = !isWhole
        // What was read since does not move the page; other words begin at the latest place.
        if let before, let same = found.lastIndex(of: before) { place = same } else {
            place = found.isEmpty ? nil : found.count - 1
            if place != nil { leaps += 1 }
        }
    }

    /// One further up, or down, and round at either end.
    func go(up: Bool) {
        guard let place, !hits.isEmpty else { return }
        self.place = (place + (up ? hits.count - 1 : 1)) % hits.count
        leaps += 1
    }

    func close() { (isOn, words, hits, place, isLooking) = (false, "", [], nil, false) }

    @concurrent private static func hits(of words: String, in all: [TalkPart]) async -> [Hit] {
        all.flatMap { stretch -> [Hit] in
            func hits(_ text: String, _ piece: Int, _ place: Int) -> [Hit] { (0..<Found.count(words, in: text)).map { Hit(stretch: stretch.id, spot: .init(piece: piece, text: place, time: $0)) } }
            switch stretch.content {
            case .prose(let pieces):
                return pieces.enumerated().flatMap { at, piece in
                    (piece.texts.map { String($0.characters) } + piece.blocks.map(\.source)).enumerated().flatMap { hits($1, at, $0) }
                }
            case .passage(.asked(_, let text, _, _, _)): return hits(text, 0, 0)
            case .passage(.did(_, let uses)): return uses.enumerated().flatMap { hits($1.shown, $0, 0) }
            case .passage: return []
            }
        }
    }
}

/// Where the words are written, how often they were found, and the ways from one to the next.
struct FindBar: View {
    @Bindable var finding: Lookup
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(theme.secondaryInk).padding(.trailing, 6)
            TextField("Find in this session", text: $finding.words).textFieldStyle(.plain).font(.app(.subheadline)).focused($isWriting).submitLabel(.search).autocorrectionDisabled().accessibilityIdentifier("find")
                .onSubmit { finding.go(up: true); isWriting = true }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    finding.go(up: false)
                    return .handled
                }
            if finding.isLooking, !finding.words.isEmpty { Spinner(size: 14).padding(.trailing, 4) }
            if !finding.words.isEmpty {
                Text(verbatim: "\(finding.place.map { finding.hits.count - $0 } ?? 0)/\(finding.hits.count)").font(.app(.footnote)).monospacedDigit().foregroundStyle(theme.secondaryInk).fixedSize().padding(.trailing, 4)
                    .accessibilityLabel(Text("\(finding.hits.count) found"))
            }
            button("Further up", "chevron.up") { finding.go(up: true) }.disabled(finding.hits.isEmpty)
            button("Further down", "chevron.down") { finding.go(up: false) }.disabled(finding.hits.isEmpty)
            button("Close", "xmark") { withAnimation(Moves.room) { finding.close() } }.keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(maxWidth: 340).frame(height: 40)
        .floats(in: .rect(cornerRadius: Ground.radius, style: .continuous))
        .onAppear { isWriting = true }
        .findKeys { finding.go(up: $0) }
    }

    private func button(_ name: LocalizedStringKey, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: act).labelStyle(.iconOnly).font(.app(.caption, .medium)).foregroundStyle(theme.ink).buttonStyle(.plain).frame(width: 30, height: 32).contentShape(.rect)
    }
}
