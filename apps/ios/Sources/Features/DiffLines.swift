import MisotoTheme
import SwiftUI

/// The lines of a file that are different, with the numbers that they have and the colours of their language.
struct DiffLines: View {
    var file: ChangesFile
    /// How many of them are shown. Nil: all.
    var most: Int?
    /// Nil where nothing can be noted.
    var review: Review?
    /// Whether the numbers are those of a file that was only read.
    var isRead = false
    /// By piece and line. Until they are there, the same words stand there without colours.
    @State private var lit: [[AttributedString]] = []
    @Environment(\.misotoTheme) private var theme

    private struct Row: Identifiable { var id: ChangesLine, text: AttributedString? }

    var body: some View {
        var left = most ?? .max
        let pieces = file.pieces.enumerated().compactMap { at, piece -> (Int, String, [Row])? in
            guard left > 0 else { return nil }
            defer { left -= piece.lines.count }
            let words = lit.indices.contains(at) && lit[at].count == piece.lines.count ? lit[at] : nil
            return (at, piece.head, piece.lines.prefix(left).enumerated().map { Row(id: $1, text: words?[$0]) })
        }
        // A few are drawn at once, so that it is known how tall they are.
        Group { if most == nil { LazyVStack(alignment: .leading, spacing: 0) { rows(pieces) } } else { VStack(alignment: .leading, spacing: 0) { rows(pieces) } } }
        .padding(.vertical, 4)
        .task(id: file) { lit = await Self.lit(file) }
    }

    private func rows(_ pieces: [(Int, String, [Row])]) -> some View {
        ForEach(pieces, id: \.0) { at, head, rows in
            if at > 0 || !head.isEmpty {
                Text(verbatim: head.isEmpty ? "⋯" : head).font(.code(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1)
                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading).background { Rectangle().fill(theme.ink.opacity(0.035)) }
            }
            ForEach(rows) { row in
                if let review { ChangedLine(line: row.id, text: row.text, path: file.path, review: review) } else { DiffLine(line: row.id, text: row.text, isRead: isRead) }
            }
        }
    }

    @concurrent private static func lit(_ file: ChangesFile) async -> [[AttributedString]] {
        guard let language = codeLanguage(name: file.path) else { return [] }
        return file.pieces.map { piece in zip(piece.lines, pieceLit(piece: piece, language: language)).map { CodeInk.text($0.text, $1) } }
    }
}

/// One of them: where it is, whether it came or went, and what is in it.
struct DiffLine: View {
    var line: ChangesLine
    var text: AttributedString?
    var isRead = false
    var isPointedAt = false
    @Environment(\.misotoTheme) private var theme

    /// Nil: it is as it was.
    private var hue: Hue? { line.old == nil ? .green : line.new == nil ? .red : nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: (line.new ?? line.old).map(String.init) ?? "").foregroundStyle(hue?.words ?? theme.colors.tertiaryInk).frame(width: 40, alignment: .trailing)
                .opacity(isPointedAt ? 0 : 1).overlay(alignment: .trailing) { if isPointedAt { Image(systemName: "plus.bubble").foregroundStyle(theme.accent) } }
            Text(verbatim: isRead ? " " : line.old == nil ? "+" : line.new == nil ? "−" : " ").foregroundStyle(hue?.words ?? theme.secondaryInk).frame(width: isRead ? 14 : 22)
            Text(line.text.isEmpty ? AttributedString(" ") : text ?? AttributedString(line.text)).foregroundStyle(theme.ink).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.code(.caption)).padding(.vertical, 2.5).padding(.trailing, 12)
        .background { Rectangle().fill(hue?.tint.soft.opacity(0.5) ?? (isPointedAt ? theme.ink.opacity(0.03) : .clear)) }.contentShape(.rect)
    }
}
