import Foundation
import Testing

@testable import Touchstone

@MainActor
struct SeenTalksTests {
    private func store() throws -> UserDefaults {
        let name = "seen-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        return store
    }

    /// One that came to an end a moment from now, so that it is new to a store that was just made.
    private nonisolated func ended() async throws -> Talk {
        let all = try await Client.made.told(.talks) { if case .talks(let list) = $0 { list.sessions } else { nil } }
        var talk = try #require(all.first { !$0.isBusy && !$0.asks && $0.isArchived != true })
        talk.updated = Date.now.addingTimeInterval(1).timeIntervalSince1970
        return talk
    }

    @Test func whatIsMarkedAsUnreadStaysSoWhenItsPageIsLeft() async throws {
        let talk = try await ended(), talks = SeenTalks(store: try store())
        #expect(talks.isNew(talk) && talks.dot(of: talk) == .blue)
        talks.mark(unread: talk, isOpen: true)
        talks.leave(talk.key)
        #expect(talks.isNew(talk), "leaving it is not looking at it")
    }

    @Test func aMutedOneHasNoDotAndIsStillUnread() async throws {
        let store = try store(), talk = try await ended(), talks = SeenTalks(store: store)
        talks.mute(talk.key, true)
        #expect(talks.dot(of: talk) == nil && !talks.isNew(talk) && talks.isUnread(talk))
        #expect(SeenTalks(store: store).isMuted(talk.key), "it is kept")
        talks.mute(talk.key, false)
        #expect(talks.dot(of: talk) == .blue && !SeenTalks(store: store).isMuted(talk.key))
    }
}
