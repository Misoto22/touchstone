import MisotoMotion
import MisotoTheme
import SwiftUI

/// Something that can be put in where somebody writes: a command of the program, or a file.
enum Hint: Hashable, Identifiable {
    case command(TalkCommand)
    /// A folder ends with a stroke.
    case file(String)

    var id: String { switch self { case .command(let command): "/" + command.name; case .file(let path): path } }
    private var isFolder: Bool { id.hasSuffix("/") }

    /// As it stands in the text. What is in a folder can be written on at once.
    var words: String {
        switch self {
        case .command(let command): "/\(command.name) "
        case .file(let path): path.contains(" ") ? "@\"\(path)\" " : "@\(path)" + (isFolder ? "" : " ")
        }
    }
}

/// Where somebody works: what can be put in there.
struct HintPlace: Hashable {
    var machine: String
    var folder: String
    /// Empty for one that is not there yet.
    var session = ""
    /// The program takes commands from here.
    var hasCommands = true
}

/// What is known of one place. It is shown at once, and looked at again behind that.
@MainActor
final class HintSource {
    let place: HintPlace
    private(set) var commands: [TalkCommand] = []
    /// By the letters that were asked for.
    private var files: [String: [String]] = [:]
    private static let most = 200

    init(_ place: HintPlace) { self.place = place }

    /// Before anybody asks.
    func prepare(_ client: Client?) async {
        async let commands: Void = readCommands(client)
        async let files = readFiles("", client)
        _ = await (commands, files)
    }

    func readCommands(_ client: Client?) async {
        guard place.hasCommands, let told = try? await client?.commands(in: place), !told.isEmpty else { return }
        commands = told
    }

    func readFiles(_ words: String, _ client: Client?) async -> [String]? {
        guard !place.folder.isEmpty, let told = try? await client?.files(in: place, like: words) else { return nil }
        if files.count > Self.most { files = files.filter { $0.key.isEmpty } }
        files[words] = told
        return told
    }

    /// The answer to these letters, or what is left of the answer to fewer of them.
    func known(_ words: String) -> [String] {
        var fewer = words
        while true {
            if let known = files[fewer] { return fewer == words ? known : known.filter { Hints.has($0.lowercased(), words.lowercased()) } }
            guard !fewer.isEmpty else { return [] }
            fewer.removeLast()
        }
    }
}

/// What fits the letters before the caret, and which of it is chosen.
@MainActor @Observable
final class Hints {
    struct Wanted: Equatable {
        enum Kind { case command, file }
        var kind: Kind
        var words: String
        /// With the sign that it begins with.
        var range: Range<String.Index>
    }

    private(set) var shown: [Hint] = []
    /// What was pointed at or gone to. Until then it is the first.
    private var picked: String?
    var chosen: Hint? { shown.first { $0.id == picked } ?? shown.first }

    @ObservationIgnored var source: HintSource?
    @ObservationIgnored var client: Client?
    @ObservationIgnored private var wanted: Wanted?
    /// Closed by its owner, until something else is wanted.
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var asking: Task<Void, Never>?

    /// Called with each letter, so it does no more than it must.
    func look(_ text: String, at caret: String.Index?) {
        let now = source == nil ? nil : Self.wanted(in: text, at: caret)
        guard now != wanted else { return }
        let isSame = now?.kind == wanted?.kind && now?.range.lowerBound == wanted?.range.lowerBound
        wanted = now
        asking?.cancel()
        guard let now, let source else { return leave() }
        if !isSame { isClosed = false }
        picked = nil
        guard !isClosed else { return }
        show(now, source)
        asking = Task { [client] in
            switch now.kind {
            case .command:
                // Once, when it begins. What is known may be from a while ago.
                guard !isSame || source.commands.isEmpty else { return }
                await source.readCommands(client)
            case .file:
                // Whoever types on is asked for only once.
                guard (try? await Task.sleep(for: .milliseconds(40))) != nil, await source.readFiles(now.words, client) != nil else { return }
            }
            if !Task.isCancelled, wanted == now, !isClosed { show(now, source) }
        }
    }

    private func show(_ wanted: Wanted, _ source: HintSource) {
        let new: [Hint] = switch wanted.kind {
        case .command: Self.fitting(source.commands, wanted.words).map(Hint.command)
        case .file: source.known(wanted.words).map(Hint.file)
        }
        if new != shown { shown = new }
    }

    /// Nothing is wanted any more.
    func leave() {
        (wanted, isClosed, picked) = (nil, false, nil)
        if !shown.isEmpty { shown = [] }
    }

    /// Not now, though there would be something.
    func close() {
        asking?.cancel()
        (isClosed, shown) = (true, [])
    }

    func pick(_ hint: Hint) { if picked != hint.id { picked = hint.id } }

    func move(_ by: Int) {
        guard let chosen, let at = shown.firstIndex(of: chosen) else { return }
        picked = shown[(at + by + shown.count) % shown.count].id
    }

    /// It stands there whole already, and needs nothing behind it: Return sends it.
    var isWritten: Bool { if case .command(let command)? = chosen, wanted?.words.lowercased() == command.name.lowercased() { command.hint.isEmpty } else { false } }

    // MARK: what is wanted

    /// A command stands at the beginning, a file wherever a word can begin.
    nonisolated static func wanted(in text: String, at caret: String.Index?) -> Wanted? {
        guard let caret, caret <= text.endIndex else { return nil }
        var start = caret, letters = 0
        while start > text.startIndex, letters < 200 {
            let before = text.index(before: start), letter = text[before]
            if letter.isWhitespace { break }
            (start, letters) = (before, letters + 1)
        }
        guard start < caret, letters < 200 else { return nil }
        let words = String(text[text.index(after: start)..<caret]), range = start..<caret
        switch text[start] {
        case "/" where start == text.startIndex && !words.contains("/"): return Wanted(kind: .command, words: words, range: range)
        case "@": return Wanted(kind: .file, words: words, range: range)
        default: return nil
        }
    }

    /// The ones first that begin with the letters, then those of which a part does, then those that have them in this order.
    nonisolated static func fitting(_ commands: [TalkCommand], _ words: String) -> [TalkCommand] {
        guard !words.isEmpty else { return commands }
        let words = words.lowercased()
        let ranked = commands.enumerated().compactMap { place, command -> (rank: Int, place: Int, command: TalkCommand)? in
            let name = command.name.lowercased()
            if name.hasPrefix(words) { return (name == words ? 0 : 1, place, command) }
            if name.split(whereSeparator: { ":-_".contains($0) }).contains(where: { $0.hasPrefix(words) }) { return (2, place, command) }
            return name.contains(words) ? (3, place, command) : has(name, words) ? (4, place, command) : nil
        }
        return ranked.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.map(\.command)
    }

    /// Whether it has these letters in this order.
    nonisolated static func has(_ name: String, _ words: String) -> Bool {
        var rest = name.utf8.makeIterator()
        return words.utf8.allSatisfy { letter in while let next = rest.next() { if next == letter { return true } }; return false }
    }
}

/// The layer at the field: what fits, in short lines.
struct HintList: View {
    var hints: Hints
    var take: (Hint) -> Void
    /// Where the pointer was when this came up under it. Until it moves it points at nothing.
    @State private var rested: CGPoint?

    /// A line and a half more than are whole, so that it is seen that there are more.
    private static let line: CGFloat = Keyboard.isReal ? 32 : 44, most = line * (Keyboard.isReal ? 7.5 : 4.5)

    var body: some View {
        let chosen = hints.chosen
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(hints.shown) { hint in
                        Button { take(hint) } label: { HintLine(hint: hint, isOn: Keyboard.isReal && hint == chosen).frame(height: Self.line) }
                            .buttonStyle(.plain).onContinuousHover { if case .active = $0, Keyboard.pointer != rested { hints.pick(hint) } }.accessibilityAddTraits(hint == chosen ? .isSelected : [])
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .all)
            .onAppear { rested = Keyboard.pointer }
            .onChange(of: chosen) { if let chosen { reader.scrollTo(chosen.id) } }
        }
        .frame(height: min(CGFloat(hints.shown.count) * Self.line, Self.most) + 12)
        .accessibilityIdentifier("hints")
    }
}

private struct HintLine: View {
    var hint: Hint
    var isOn: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            switch hint {
            case .command(let command):
                Image(systemName: "terminal").font(.system(size: 13)).foregroundStyle(theme.secondaryInk).frame(width: 20)
                Text(verbatim: "/" + command.name).foregroundStyle(theme.ink).layoutPriority(2)
                if !command.hint.isEmpty { Text(verbatim: command.hint).foregroundStyle(theme.colors.tertiaryInk).layoutPriority(1) }
                Text(verbatim: command.about).foregroundStyle(theme.secondaryInk)
            case .file(let path):
                let isFolder = path.hasSuffix("/"), parts = path.split(separator: "/")
                if isFolder { Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(theme.secondaryInk).frame(width: 20) } else { FileIcon(path: path, size: 20) }
                Text(verbatim: parts.last.map(String.init) ?? path).foregroundStyle(theme.ink).layoutPriority(1)
                Text(verbatim: parts.dropLast().joined(separator: "/")).foregroundStyle(theme.secondaryInk).truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .font(.app(.subheadline)).lineLimit(1).padding(.horizontal, 10).frame(maxHeight: .infinity)
        .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(isOn ? 0.07 : 0)) }.contentShape(.rect)
    }
}

/// Steps aside while the layer of the field is over it.
struct AsideForHints: ViewModifier {
    var hints: Hints

    func body(content: Content) -> some View {
        let isCovered = Keyboard.isReal && !hints.shown.isEmpty
        content.opacity(isCovered ? 0 : 1).animation(Moves.key, value: isCovered)
    }
}
