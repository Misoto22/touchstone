import Foundation
import SwiftUI

/// A part of what an agent writes, made ready to be shown. It takes a while for a long answer, and can be done anywhere.
struct ProsePiece: Equatable, Sendable {
    enum Kind: Hashable {
        case words, heading
        /// A mark, or a number with its dot, and how far in it stands.
        case point(mark: String, depth: Int)
        case code(language: String)
        case table(columns: Int)
        case line
    }

    /// Lines of code that are drawn together.
    struct Block: Equatable, Sendable {
        var source: String
        var lines: Int
        var text: AttributedString
        /// What was open before its first line, and after its last.
        var opens: UInt32 = 0, leaves: UInt32 = 0
        /// The last word may still become another.
        var isGrowing = false
        var isLit = true

        static func == (one: Self, other: Self) -> Bool { one.isLit == other.isLit && one.isGrowing == other.isGrowing && one.source == other.source }
    }

    var kind: Kind
    /// As it was written, without its marks.
    var source: String
    /// The words, or each cell of a table.
    var texts: [AttributedString] = []
    var blocks: [Block] = []
    /// Of the longest line of code, no fewer than it is wide.
    var letters = 0
    /// Code whose end has not come yet.
    var isOpen = false

    static func == (one: Self, other: Self) -> Bool { one.kind == other.kind && one.source == other.source && one.blocks == other.blocks }

    /// Lines of code in a block.
    private static let together = 40

    /// - Parameters:
    ///   - known: What was made of the beginning of it, which is taken over where it is still the same.
    ///   - isGrowing: More of it is on its way.
    ///   - isLit: Code gets its colours.
    static func pieces(of text: String, like known: [ProsePiece] = [], isGrowing: Bool = false, isLit: Bool = true) -> [ProsePiece] {
        var pieces: [ProsePiece] = [], words: [Substring] = [], cells: [Substring] = [], columns = 0
        var code: (lines: [Substring], language: String, fence: Int, inset: Int)?

        func add(_ kind: Kind, _ source: String) {
            let place = pieces.count
            if known.indices.contains(place), known[place].kind == kind, known[place].source == source { pieces.append(known[place]) } else { pieces.append(ProsePiece(kind: kind, source: source, texts: [inline(source)])) }
        }
        func close() {
            if !words.isEmpty { add(.words, words.joined(separator: "\n")) }
            if !cells.isEmpty { pieces.append(ProsePiece(kind: .table(columns: columns), source: cells.joined(separator: "\n"), texts: cells.map { inline(String($0)) })) }
            (words, cells, columns) = ([], [], 0)
        }
        func end(isOpen: Bool) {
            guard let it = code else { return }
            let before = known.indices.contains(pieces.count) && known[pieces.count].kind == .code(language: it.language) ? known[pieces.count].blocks : []
            let blocks = Self.blocks(of: it.lines, in: codeLanguage(name: it.language), like: before, isGrowing: isOpen && isGrowing, isLit: isLit)
            pieces.append(ProsePiece(kind: .code(language: it.language), source: it.lines.joined(separator: "\n"), blocks: blocks, letters: it.lines.reduce(0) { max($0, $1.utf8.reduce(0) { $0 + ($1 == 9 ? 8 : 1) }) }, isOpen: isOpen))
            code = nil
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let plain = line.trimmed
            let ticks = plain.prefix { $0 == "`" }.count
            if let it = code {
                if ticks >= it.fence, ticks == plain.count { end(isOpen: false) } else { code?.lines.append(line.dropFirst(min(it.inset, line.prefix { $0 == " " }.count))) }
            } else if ticks >= 3, !plain.dropFirst(ticks).contains("`") {
                close()
                code = ([], String(plain.dropFirst(ticks).trimmed.prefix { !$0.isWhitespace && $0 != "{" && $0 != "," }), ticks, line.prefix { $0 == " " }.count)
            } else if plain.isEmpty {
                close()
            } else if plain.first == "|", plain.last == "|", plain.count > 1 {
                if cells.isEmpty { close() }
                let row = plain.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map(\.trimmed)
                // The line under the head says only how the columns stand.
                if row.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) { continue }
                if columns == 0 { columns = row.count }
                cells += row.prefix(columns) + Array(repeating: "", count: max(0, columns - row.count))
            } else if let heading = heading(plain) {
                close()
                add(.heading, String(heading))
            } else if let first = plain.first, "-*_".contains(first), plain.count >= 3, plain.allSatisfy({ $0 == first }) {
                close()
                pieces.append(ProsePiece(kind: .line, source: ""))
            } else if let (mark, rest) = point(plain) {
                close()
                add(.point(mark: mark, depth: min(line.prefix { $0 == " " }.count / 2, 3)), String(rest))
            } else {
                if !cells.isEmpty { close() }
                words.append(plain.hasPrefix("> ") ? plain.dropFirst(2) : plain)
            }
        }
        end(isOpen: true)
        close()
        return pieces
    }

    private static func heading(_ line: Substring) -> Substring? {
        let marks = line.prefix { $0 == "#" }.count, rest = line.dropFirst(marks)
        guard (1...6).contains(marks), rest.first?.isWhitespace == true else { return nil }
        return rest.trimmed
    }

    private static func point(_ line: Substring) -> (mark: String, Substring)? {
        let digits = line.prefix(4).prefix(while: \.isNumber).count
        let mark = digits == 0 ? line.prefix { "-*+".contains($0) } : line.prefix(digits + 1), rest = line.dropFirst(mark.count)
        guard digits == 0 ? mark.count == 1 : digits < 4 && (mark.last == "." || mark.last == ")"), rest.first?.isWhitespace == true else { return nil }
        return (digits == 0 ? "•" : String(mark), rest.trimmed)
    }

    private static func blocks(of lines: [Substring], in language: Language?, like known: [Block], isGrowing: Bool, isLit: Bool) -> [Block] {
        var blocks: [Block] = [], open: UInt32 = 0
        for start in stride(from: 0, to: max(lines.count, 1), by: together) {
            let part = lines[start..<min(start + together, lines.count)], source = part.joined(separator: "\n"), place = blocks.count
            var block = Block(source: source, lines: max(part.count, 1), text: AttributedString(), opens: open, isGrowing: isGrowing && start + together >= lines.count, isLit: isLit || language == nil)
            if known.indices.contains(place), known[place] == block, known[place].opens == open { block = known[place] } else if let language, isLit {
                let lit = codeLit(code: source, language: language, open: open, isGrowing: block.isGrowing)
                (block.text, block.leaves) = (CodeInk.text(source, lit.runs), lit.open)
            } else { block.text = AttributedString(source) }
            open = block.leaves
            blocks.append(block)
        }
        return blocks
    }

    // MARK: words

    /// A path that may be one of a file of the session. Who shows it knows whether it is.
    static let path = "path"

    /// Words with what is strong, said as code, or leads somewhere.
    static func inline(_ text: String) -> AttributedString {
        guard text.utf8.contains(where: { "*_`[<&\\~/".utf8.contains($0) }) || text.contains("www.") else { return AttributedString(text) }
        let (marked, isMended) = mended(text)
        guard var said = try? AttributedString(markdown: marked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        if isMended { while let place = said.characters.firstIndex(of: seam) { said.characters.remove(at: place) } }
        for run in said.runs {
            if let link = run.link {
                if link.scheme == nil { said[run.range].link = Self.link(to: link.relativeString) } else if !["http", "https", "mailto"].contains(link.scheme) { said[run.range].link = nil }
            } else if run.inlinePresentationIntent?.contains(.code) == true {
                let words = String(said.characters[run.range])
                if isPath(words) { said[run.range].link = Self.link(to: words) }
            }
        }
        return said
    }

    static func link(to path: String) -> URL? { path.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "\(Self.path):\($0)") } }

    private static func isPath(_ words: String) -> Bool {
        guard words.utf8.count < 240, words.utf8.count > 2, words.contains("/") || words.dropFirst().contains(".") else { return false }
        return words.allSatisfy { $0.isLetter || $0.isNumber || "._-/@+~:#()[]".contains($0) } && words.contains(where: \.isLetter)
    }

    /// Markdown ends `**粗体。**` only before a space or a sign, which nobody writes in Chinese: a letter that nobody sees makes it end.
    private static func mended(_ text: String) -> (String, Bool) {
        guard text.contains("**"), text.unicodeScalars.contains(where: { $0.value > 0x2E7F }) else { return (text, false) }
        let parts = text.split(separator: "**", omittingEmptySubsequences: false)
        guard parts.count > 2 else { return (text, false) }
        var mended = String(parts[0]), isMended = false
        for (place, part) in parts.enumerated().dropFirst() {
            let isEnd = place.isMultiple(of: 2), inner = isEnd ? mended.last : part.first, outer = isEnd ? part.first : mended.last
            let isStuck = inner.map { $0.isPunctuation || $0.isSymbol } == true && outer.map { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol } == true
            isMended = isMended || isStuck
            mended += (isStuck && isEnd ? String(seam) : "") + "**" + (isStuck && !isEnd ? String(seam) : "") + part
        }
        return (mended, isMended)
    }

    /// Of no alphabet.
    private static let seam: Character = "\u{E000}"
}

extension Substring {
    /// Without the spaces around it.
    fileprivate var trimmed: Substring {
        let start = drop(while: \.isWhitespace)
        return start.lastIndex { !$0.isWhitespace }.map { start[...$0] } ?? ""
    }
}
