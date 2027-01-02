import Foundation
import Testing

@testable import Touchstone

extension Client {
    /// Answers with the made-up data of the app.
    static var made: Client { Client(server: Fixture.server, session: Fixture.session) }

    /// What is told of a feed, as one of its cases.
    func told<Value>(_ feed: Feed, _ read: (FeedAnswer) -> Value?) async throws -> Value { try #require(try await news(of: feed).told.flatMap(read)) }

    func projects() async throws -> [Project] { try await told(.projects) { if case .projects(let changed, _, _) = $0 { changed } else { nil } } }
    func outlook() async throws -> Outlook { try await told(.projects) { if case .projects(_, _, let outlook) = $0 { outlook } else { nil } } }
    func control() async throws -> Control { try await told(.control) { if case .control(let it) = $0 { it } else { nil } } }
    func talks() async throws -> Talks { try await told(.talks) { if case .talks(let it) = $0 { it } else { nil } } }
    func providers() async throws -> [Provider] { try await told(.providers) { if case .providers(let it) = $0 { it } else { nil } } }
    func vitals(of machine: String) async throws -> Vitals { try await told(.vitals(machine: machine)) { if case .vitals(let it) = $0 { it } else { nil } } }
    func usage(days: Int) async throws -> Usage { try await told(.usage(days: days)) { if case .usage(let it) = $0 { it } else { nil } } }
}

/// What a session said, as the service tells it.
func items(_ text: String) throws -> [SayingItem] {
    let body = #"{"start": 0, "next": 1, "is_running": true, "problem": "", "session": null, "items": \#(text)}"#
    return try readSaying(reply: Reply(status: 200, body: Data(body.utf8), tag: nil, at: nil, waited: false)).items
}
