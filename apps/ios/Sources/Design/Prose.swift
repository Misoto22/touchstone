import MisotoTheme
import SwiftUI

/// What an agent writes: Markdown in the app's own type, as far as agents use it.
struct Prose: View {
    var pieces: [ProsePiece]
    /// Letters at the end that only just came.
    var fresh = 0
    /// What is looked for in it.
    var found: Found?
    private var text: String?
    @State private var lit: [ProsePiece]?
    @Environment(\.misotoTheme) private var theme

    /// Short words, which are put together here. Code in it gets its colours a moment later.
    init(_ text: String) { (pieces, self.text) = (ProsePiece.pieces(of: text, isLit: false), text) }

    init(pieces: [ProsePiece], fresh: Int = 0, found: Found? = nil) { (self.pieces, self.fresh, self.found) = (pieces, fresh, found) }

    var body: some View {
        if let text {
            list(lit ?? pieces).task(id: text) { lit = text.contains("```") ? await Self.made(text) : nil }
        } else { list(pieces) }
    }

    private func list(_ pieces: [ProsePiece]) -> some View {
        Column {
            ForEach(Array(pieces.enumerated()), id: \.offset) { place, piece in
                PieceView(piece: piece, fresh: place == pieces.count - 1 ? fresh : 0, found: found?.within(place)).equatable()
                    .marks(found?.spot?.piece == place && piece.blocks.isEmpty)
                    .below(place == 0 ? 0 : Self.room(between: pieces[place - 1], and: piece))
            }
        }
        .font(.app(.body)).lineSpacing(4).foregroundStyle(theme.ink).tint(theme.accent).textSelection(.enabled)
    }

    @concurrent private static func made(_ text: String) async -> [ProsePiece] { ProsePiece.pieces(of: text) }

    /// The points of a list belong together, a heading to what follows it, and what has a ground of its own stands apart.
    nonisolated static func room(between one: ProsePiece, and next: ProsePiece) -> CGFloat {
        switch (one.kind, next.kind) {
        case (.point, .point): 6
        case (.heading, _): 8
        case (_, .heading): 24
        case (.code, _), (.table, _), (.line, _), (_, .code), (_, .table), (_, .line): 16
        default: 12
        }
    }
}

/// One of them. It is made anew only when it says something else.
private struct PieceView: View, Equatable {
    var piece: ProsePiece
    var fresh: Int
    var found: Found?
    /// Whose files they are that are named here. Nil: their names lead nowhere.
    @Environment(\.filesOf) private var files
    @Environment(\.misotoTheme) private var theme

    nonisolated static func == (one: Self, other: Self) -> Bool { one.fresh == other.fresh && one.found == other.found && one.piece == other.piece }

    var body: some View {
        switch piece.kind {
        case .words: Text(words(0, .body)).fixedSize(horizontal: false, vertical: true)
        case .heading: Text(words(0, .headline)).font(.app(.headline)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        case .point(let mark, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: mark).foregroundStyle(theme.secondaryInk).monospacedDigit()
                Text(words(0, .body)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .code(let language): CodeView(language: language, blocks: piece.blocks, letters: piece.letters, found: found) { piece.source }
        case .table(let columns): table(max(columns, 1))
        case .line: Divider().overlay(theme.hairline)
        }
    }

    private func table(_ columns: Int) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(0..<piece.texts.count / columns, id: \.self) { row in
                    GridRow { ForEach(0..<columns, id: \.self) { Text(words(row * columns + $0, .subheadline)).frame(maxWidth: 240, alignment: .leading) } }
                        .font(.app(.subheadline, row == 0 ? .semibold : .regular))
                    if row == 0 { Divider().overlay(theme.hairline) }
                }
            }
            .padding(Space.gap)
        }
        .scrollIndicators(.never).overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.hairline) }
    }

    private func words(_ place: Int, _ style: TypeStyle) -> AttributedString {
        var said = piece.texts.indices.contains(place) ? piece.texts[place] : AttributedString()
        for run in said.runs {
            if let intent = run.inlinePresentationIntent {
                // Our own font does not get heavier by itself.
                if intent.contains(.stronglyEmphasized) { said[run.range].font = .app(style, .bold) }
                if intent.contains(.code) {
                    said[run.range].font = .code(style == .body ? .subheadline : .footnote)
                    said[run.range].backgroundColor = theme.ink.opacity(0.055)
                }
            }
            guard let link = run.link else { continue }
            if link.scheme == ProsePiece.path, files == nil { said[run.range].link = nil } else { said[run.range].underlineStyle = Text.LineStyle(pattern: link.scheme == ProsePiece.path ? .dot : .solid, color: theme.ink.opacity(0.35)) }
        }
        if let found { said = found.marked(said, at: place) }
        guard fresh > 0 else { return said }
        // The last letter is the faintest.
        var end = said.endIndex
        for step in 1...fresh where end > said.startIndex {
            let start = said.index(beforeCharacter: end)
            said[start..<end].foregroundColor = theme.ink.opacity(Double(step) / Double(fresh))
            end = start
        }
        return said
    }
}
