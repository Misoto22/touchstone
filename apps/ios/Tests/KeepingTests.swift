import Foundation
import Testing

@testable import Touchstone

@MainActor
struct KeepingTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var keeper: Keeper { Keeper(folder: folder) }

    private func store() throws -> UserDefaults { try #require(UserDefaults(suiteName: UUID().uuidString)) }

    private func connected(_ store: UserDefaults) async throws -> AppModel {
        let app = AppModel(store: store, keeper: keeper)
        try await app.connect(to: Fixture.server, session: Fixture.session)
        return app
    }

    @Test func theLastAnswerIsThereAtTheNextStart() async throws {
        let store = try store(), app = try await connected(store), next = AppModel(store: store, keeper: keeper)
        #expect(next.projects.value == app.projects.value && next.projects.value?.isEmpty == false && next.outlook == app.outlook)
        let glance = try JSONDecoder().decode(Glance.self, from: try #require(SharedFolder.read("glance.json", in: folder)))
        #expect(glance.needing == 3 && glance.items.first?.project == "lantern" && glance.items.first?.isCalm == true)
    }

    @Test func nothingIsLeftAfterDisconnecting() async throws {
        let store = try store(), app = try await connected(store)
        #expect(try FileManager.default.contentsOfDirectory(atPath: keeper.answers.path()).isEmpty == false)
        app.disconnect()
        #expect(try FileManager.default.contentsOfDirectory(atPath: keeper.answers.path()).isEmpty)
        #expect(SharedFolder.read("glance.json", in: folder) == nil && AppModel(store: store, keeper: keeper).projects.value == nil)
    }

    @Test func everyPageShowsWhatItShowedLastWithNoConnection() async throws {
        let store = try store(), app = try await connected(store)
        await app.renew(.control, .talks, .usage(days: 30))
        app.keep()
        let next = AppModel(client: Client(server: Fixture.server, session: .silent, folder: keeper.answers), store: store, keeper: keeper)
        await next.renew(.control, .talks, .runs)
        #expect(next.control.value?.machines.map(\.id) == app.control.value?.machines.map(\.id) && next.control.trouble == .Away)
        #expect(next.talks.value?.sessions.count == app.talks.value?.sessions.count)
        #expect(next.runs.value == nil)
    }

    @Test func aNameSurvivesTheWayThroughAnAddress() throws {
        for name in ["lantern", "a/b", "牌境 & co?#"] { #expect(ProjectLink.project(try #require(ProjectLink.url(name))) == name) }
        #expect(ProjectLink.project(try #require(URL(string: "https://project?name=x"))) == nil)
    }

    @Test func allNewsHasItsOwnWords() async throws {
        let news = try await Client.made.outlook().events.map(News.init)
        #expect(Set(news.map(\.id)).count == news.count && news.count > 2)
        #expect(news.allSatisfy { !$0.words.isEmpty } && Set(news.map(\.kind)).isSuperset(of: [.waiting, .failing, .holes]))
    }
}

extension URLSession {
    /// Nobody answers.
    fileprivate static let silent: URLSession = {
        final class Silence: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Silence.self]
        return URLSession(configuration: configuration)
    }()
}
