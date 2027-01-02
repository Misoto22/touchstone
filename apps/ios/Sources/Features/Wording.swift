import SwiftUI
import Synchronization

/// What somebody writes to one agent, until it is sent. A page sees only whether there is something, and what was put there from
/// elsewhere: a letter draws nothing again but the field it is in.
@MainActor @Observable
final class Wording {
    /// A long text that was put in. It stands beside the words and goes along as text.
    struct Pasted: Codable, Hashable, Identifiable {
        var id = UUID()
        var text: String
    }

    /// What stays on this device of it.
    struct Kept: Codable, Equatable {
        var text = ""
        var pasted: [Pasted] = []
        var isEmpty: Bool { text.isEmpty && pasted.isEmpty }
    }

    @ObservationIgnored private(set) var text = ""
    /// Where the next letter goes, as the field counts. Nil while letters are chosen.
    @ObservationIgnored private(set) var caret: Int?
    /// Another one whenever the text is not what was typed.
    private(set) var placed = 0
    private(set) var pasted: [Pasted] = []
    /// Something but spaces is written. By itself, because it seldom changes.
    private(set) var hasWords = false
    let hints = Hints()

    /// It is on its way, and comes back where it was not taken.
    @ObservationIgnored private var going: Kept?
    /// What was said before in this session, the latest first, and which of it is in the field.
    @ObservationIgnored private var earlier: [String] = []
    @ObservationIgnored private var recalled: Int?
    @ObservationIgnored var changed: () -> Void = {}

    /// Letters from which on something that was put in stands beside the words.
    nonisolated static let long = 1500

    init(_ kept: Kept = Kept()) { put(kept) }

    var kept: Kept { Self.joined(going, Kept(text: text, pasted: pasted)) }

    // MARK: from the field

    func write(_ new: String, caret: Int?) {
        self.caret = caret
        guard new != text else { return }
        let old = text
        set(new)
        recalled = nil
        // It is in the field already, which has to see another text before it takes it out again.
        if new.utf8.count - old.utf8.count > Self.long, let (rest, put) = Self.parted(new, from: old) {
            Task {
                guard text == new else { return }
                place(rest)
                add(put)
            }
        }
        hints.look(new, at: spot)
    }

    func select(_ new: Int?) {
        guard new != caret else { return }
        caret = new
        hints.look(text, at: spot)
    }

    private var spot: String.Index? { caret.map { String.Index(utf16Offset: min($0, text.utf16.count), in: text) } }

    // MARK: from elsewhere

    /// In place of all that is written.
    func put(_ new: String) {
        recalled = nil
        place(new)
    }

    private func put(_ kept: Kept) {
        put(kept.text)
        pasted = kept.pasted
    }

    func add(_ long: String) {
        withAnimation(Moves.room) { pasted.append(Pasted(text: long)) }
        changed()
    }

    func remove(_ id: UUID) {
        withAnimation(Moves.room) { pasted.removeAll { $0.id == id } }
        changed()
    }

    /// Puts what was chosen in the place of the letters it was found by.
    func take(_ hint: Hint) {
        guard let wanted = Hints.wanted(in: text, at: spot) else { return }
        let words = hint.words
        var new = text
        new.replaceSubrange(wanted.range, with: words)
        let end = new.index(new.startIndex, offsetBy: text.distance(from: text.startIndex, to: wanted.range.lowerBound) + words.count)
        place(new, at: end)
        // What is in a folder comes next.
        hints.look(new, at: end)
    }

    /// Takes the words out, as they will be sent. Nil: there are none.
    func takeOut() -> String? {
        let words = ([text.trimmingCharacters(in: .whitespacesAndNewlines)] + pasted.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !words.isEmpty else { return nil }
        going = Kept(text: text, pasted: pasted)
        put("")
        withAnimation(Moves.room) { pasted = [] }
        hints.leave()
        return words
    }

    func wasTaken() {
        going = nil
        changed()
    }

    /// Before what was written since.
    func comesBack() {
        let all = kept
        going = nil
        withAnimation(Moves.room) { put(all) }
    }

    /// Brings what was said earlier back into the field, or what came after that. Gives whether the key was for this.
    func recall(_ by: Int, of said: () -> [String]) -> Bool {
        guard recalled != nil || (by > 0 && text.isEmpty) else { return false }
        if recalled == nil { earlier = said() }
        let next = (recalled ?? -1) + by
        guard next < earlier.count else { return recalled != nil }
        place(next < 0 ? "" : earlier[next])
        recalled = next < 0 ? nil : next
        return true
    }

    private func place(_ new: String, at end: String.Index? = nil) {
        set(new)
        caret = (end ?? new.endIndex).utf16Offset(in: new)
        placed += 1
    }

    private func set(_ new: String) {
        text = new
        let has = new.contains { !$0.isWhitespace }
        if has != hasWords { hasWords = has }
        changed()
    }

    nonisolated static func joined(_ first: Kept?, _ then: Kept) -> Kept {
        guard let first else { return then }
        return Kept(text: [first.text, then.text].filter { !$0.isEmpty }.joined(separator: "\n"), pasted: first.pasted + then.pasted)
    }

    /// What was put in at once, and the text without it. Nil where that is not long.
    nonisolated static func parted(_ new: String, from old: String) -> (rest: String, put: String)? {
        let new = Array(new), old = Array(old)
        let start = zip(new, old).prefix { $0 == $1 }.count
        let end = zip(new.dropFirst(start).reversed(), old.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        let put = new[start..<(new.count - end)]
        guard put.count > long else { return nil }
        return (String(new[..<start] + new[(new.count - end)...]), String(put))
    }
}

/// What was written and not sent, by whom it is for. It is there again when the page or the app is opened the next time.
@MainActor
final class Drafts {
    private var writings: [String: Wording] = [:]
    private var kept: [String: Entry]
    private var number = 0
    /// Nil keeps nothing.
    private let folder: URL?
    private let writer = Writer()
    private var saving: Task<Void, Never>?
    private var changedNames: Set<String> = []
    private nonisolated static let file = "drafts.json"

    init(folder: URL?) {
        self.folder = folder
        kept = folder.flatMap { SharedFolder.read(Self.file, in: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        // Of a session that nobody came back to in three months.
        kept = kept.filter { $0.value.at > .now.addingTimeInterval(-90 * 86400) }
    }

    /// For a session that does not exist yet.
    static let new = "new"

    func of(_ key: TalkKey) -> Wording { of("\(key.machine) \(key.provider) \(key.id)") }

    func of(_ name: String) -> Wording {
        if let wording = writings[name] { return wording }
        let wording = Wording(kept[name]?.what ?? .init())
        wording.changed = { [weak self] in self?.soon(name) }
        writings[name] = wording
        return wording
    }

    /// At most twice a second, and never while a letter is on its way to the page.
    private func soon(_ name: String) {
        changedNames.insert(name)
        guard folder != nil, saving == nil else { return }
        saving = Task {
            try? await Task.sleep(for: .milliseconds(500))
            saving = nil
            guard !Task.isCancelled, let folder else { return }
            gather()
            let (now, number) = (kept, next())
            await Task.detached(priority: .utility) { [writer] in writer.write(now, number, in: folder) }.value
        }
    }

    private func gather() {
        for name in changedNames { kept[name] = writings[name].flatMap { $0.kept.isEmpty ? nil : .init(at: .now, what: $0.kept) } }
        changedNames = []
    }

    private func next() -> Int {
        number += 1
        return number
    }

    /// At once, because the app may not be there any more in a moment.
    func keep() {
        guard let folder, !changedNames.isEmpty else { return }
        gather()
        writer.write(kept, next(), in: folder)
    }

    func forget() {
        saving?.cancel()
        (saving, writings, kept, changedNames) = (nil, [:], [:], [])
        if let folder { writer.write([:], next(), in: folder) }
    }

    private struct Entry: Codable {
        var at: Date
        var what: Wording.Kept
    }

    /// One after the other, and never an older one over a newer.
    private final class Writer: Sendable {
        private let last = Mutex(0)

        func write(_ kept: [String: Entry], _ number: Int, in folder: URL) {
            last.withLock { last in
                guard number > last else { return }
                last = number
                SharedFolder.write(kept.isEmpty ? nil : try? JSONEncoder().encode(kept), Drafts.file, in: folder)
            }
        }
    }
}
