import MisotoMotion
import SwiftUI

/// What a session changed, and what its owner has to say about it. The notes stay until they are sent, also when the page is left.
@MainActor @Observable
final class Review {
    let key: TalkKey
    private(set) var changes: Changes?
    private(set) var trouble: Trouble?
    private(set) var notes: [ChangesNote] = []
    /// Only what came since the last commit.
    var isLast = false
    /// The files that are unfolded.
    var open: Set<String> = []
    @ObservationIgnored private var hasOpened = false
    /// Lines that can be read without much scrolling: files are unfolded until there are so many.
    private static let atOnce = 160

    init(key: TalkKey) { self.key = key }

    var added: Int { changes?.files.reduce(0) { $0 + $1.added } ?? 0 }
    var removed: Int { changes?.files.reduce(0) { $0 + $1.removed } ?? 0 }

    func read(_ client: Client?) async {
        guard let client else { return }
        let asked = isLast
        do {
            let told = try await client.changes(of: key, isLast: asked)
            // Somebody chose the other in the meantime.
            guard asked == isLast else { return }
            if told != changes { withAnimation(Moves.news) { changes = told } }
            trouble = nil
            unfold()
        } catch let problem as Trouble { if asked == isLast { trouble = problem } } catch {}
    }

    private func unfold() {
        guard !hasOpened, let changes, !changes.files.isEmpty else { return }
        hasOpened = true
        var lines = 0
        for file in changes.files {
            lines += file.added + file.removed
            guard lines <= Self.atOnce || open.isEmpty else { break }
            open.insert(file.path)
        }
    }

    func note(on line: ChangesLine, of path: String) -> String? { notes.first { $0.path == path && $0.line == line }?.text }
    func count(of path: String) -> Int { notes.count { $0.path == path } }

    /// Empty words take it away.
    func write(_ text: String, on line: ChangesLine, of path: String) {
        notes.removeAll { $0.path == path && $0.line == line }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { notes.append(ChangesNote(path: path, line: line, text: words)) }
    }

    /// Says all of them to the agent at once.
    func send(_ client: Client?, as talk: Talk?) async throws {
        let sent = notes
        try await client?.perform(.say(to: key, opening: Opening(
            text: notesSaid(notes: sent), files: [], mode: MannerMode(known: talk?.mode), name: talk?.model ?? "", effort: talk?.effort ?? "", chrome: talk?.usesChrome == true)))
        notes.removeAll { sent.contains($0) }
    }
}
