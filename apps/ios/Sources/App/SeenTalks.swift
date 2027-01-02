import Foundation

/// Which answers the owner has looked at, and which sessions they want to hear nothing of, on this device.
@MainActor @Observable
final class SeenTalks {
    private var seen: [String: Date]
    /// What is older than this app is not new.
    private let since: Date
    @ObservationIgnored private let store: UserDefaults?
    private static let key = "seen.talks", sinceKey = "seen.since", mutedKey = "muted.talks", most = 300
    private var muted: [String]
    /// Marked as unread while it is open: leaving it is not looking at it.
    @ObservationIgnored private var kept: Set<String> = []

    init(store: UserDefaults?) {
        self.store = store
        seen = (store?.dictionary(forKey: Self.key) as? [String: Date]) ?? [:]
        muted = store?.stringArray(forKey: Self.mutedKey) ?? []
        since = store?.object(forKey: Self.sinceKey) as? Date ?? .now
        store?.set(since, forKey: Self.sinceKey)
    }

    /// It has come to an end since somebody last looked.
    func isNew(_ talk: Talk) -> Bool { !isMuted(talk.key) && isUnread(talk) }

    /// The same, whether it is muted or not.
    func isUnread(_ talk: Talk) -> Bool { !talk.isBusy && talk.isArchived != true && talk.at > seen[Self.name(talk.key)] ?? since }

    /// When it was looked at last.
    func seen(_ key: TalkKey) -> Date? { seen[Self.name(key)] }

    /// What a dot beside its name says: it waits for an answer, it works, or there is something new. A muted one has none.
    func dot(of talk: Talk) -> Hue? { isMuted(talk.key) ? nil : talk.asks ? .amber : talk.isBusy || isNew(talk) ? .blue : nil }

    func see(_ key: TalkKey) {
        kept.remove(Self.name(key))
        write(.now, for: key)
    }

    /// The page of it is left.
    func leave(_ key: TalkKey) { if kept.remove(Self.name(key)) == nil { see(key) } }

    /// To be looked at again. - Parameter isOpen: Its page is there, and will be left.
    func mark(unread talk: Talk, isOpen: Bool) {
        if isOpen { kept.insert(Self.name(talk.key)) }
        write(talk.at.addingTimeInterval(-1), for: talk.key)
    }

    func isMuted(_ key: TalkKey) -> Bool { muted.contains(Self.name(key)) }

    func mute(_ key: TalkKey, _ isMuted: Bool) {
        let name = Self.name(key), others = muted.filter { $0 != name }
        muted = Array((isMuted ? others + [name] : others).suffix(Self.most))
        store?.set(muted, forKey: Self.mutedKey)
    }

    private func write(_ at: Date, for key: TalkKey) {
        seen[Self.name(key)] = at
        if seen.count > Self.most { seen = Dictionary(uniqueKeysWithValues: seen.sorted { $0.value > $1.value }.prefix(Self.most).map { ($0.key, $0.value) }) }
        store?.set(seen, forKey: Self.key)
    }

    private static func name(_ key: TalkKey) -> String { "\(key.machine)/\(key.provider)/\(key.id)" }
}
