import Foundation
import Testing
import UIKit

@testable import Touchstone

private let client = Client.made

struct AnswerTests {
    @Test func readsAllThreePages() async throws {
        let projects = try await client.projects()
        #expect(projects.count(where: \.isWatched) == 3)
        #expect(projects[0].repositories.map(\.name) == ["lantern", "lantern-ios"])
        #expect(projects[0].running.first?.run.current?.name == .reproduce)
        let lantern = projects[0].repositories[0]
        #expect(lantern.tasks.map(\.text) == ["Add a dark version of the export page"] && lantern.takesTasks)
        #expect(lantern.development?.release?.since == 14 && lantern.outdated == 14)
        #expect(projects[0].toDecide.map(\.number) == [61])
    }

    @Test func aTaskIsSentAndTakenBack() async throws {
        try await client.perform(.setTask(repository: "example/lantern", text: "Add a button", agent: Run.request))
        try await client.perform(.withdrawTask(repository: "example/lantern", task: "t1"))
    }
}

/// Answers every request with one status and body.
private final class Answering: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = "{}"
    /// Like the service: whoever has the answer with this tag is told only that it holds.
    nonisolated(unsafe) static var tag: String?
    /// For whoever asks for one icon.
    nonisolated(unsafe) static var icon = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let isHeld = Self.tag != nil && request.value(forHTTPHeaderField: "If-None-Match") == Self.tag
        let headers = Self.tag.map { ["ETag": $0, "Touchstone-At": "2027-01-01T00:00:10Z"] }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: request.url!, statusCode: isHeld ? 304 : Self.status, httpVersion: nil, headerFields: headers)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: request.url!.path().contains("v1/icons/") ? Self.icon : Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static let server = URL(string: "https://mac.tailnet.ts.net")!
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Answering.self]
        return URLSession(configuration: configuration)
    }()
    static var client: Client { Client(server: server, session: session) }
}

@Suite(.serialized) @MainActor struct TroubleTests {
    @Test func whatHasNotChangedIsNotReadAgain() async throws {
        defer { (Answering.status, Answering.body, Answering.tag) = (200, "{}", nil) }
        (Answering.status, Answering.body, Answering.tag) = (200, #"{"places": []}"#, "one")
        let app = AppModel(client: Answering.client, store: nil)
        await app.readDeployed()
        #expect(app.deployed.value == [] && app.deployed.trouble == nil)
        // It would be a mismatch, if anybody read it.
        Answering.body = "{}"
        await app.readDeployed()
        #expect(app.deployed.value == [] && app.deployed.trouble == nil)
        #expect(app.deployed.at == Date(timeIntervalSince1970: 1_798_761_610))
        Answering.tag = "two"
        await app.readDeployed()
        #expect(app.deployed.trouble != nil)
    }

    @Test func aProjectHasItsIconOrKeepsItsLetter() async {
        let icons = ProjectIcons()
        await icons.read("example/lantern", from: client)
        #expect(icons.found["example/lantern"]?.width == 180)
        await icons.read("example/notes", from: client)
        #expect(icons.found["example/notes"] == nil)
    }

    @Test func theIconThatTheOwnerChoseComesFirst() async throws {
        defer { Answering.body = "{}" }
        let icons = ProjectIcons()
        await icons.read("example/lantern", from: client)
        #expect(icons.icon(of: "Lantern", in: ["example/lantern"])?.width == 180)
        Answering.icon = try #require(Pixels.draw(CGSize(width: 90, height: 40)) { $0.fill(CGRect(x: 0, y: 0, width: 90, height: 40)) }.flatMap(Pixels.squareIcon))
        Answering.body = #"{"at": "2027-01-01T00:00:10Z", "icons": {"lantern": "one", "a_folder": "two"}}"#
        await icons.readOwn(from: Answering.client)
        #expect(icons.own["lantern"]?.icon.width == 180 && icons.icon(of: "Lantern", in: [])?.width == icons.icon(of: "A_Folder", in: [])?.width)
        // Not asked again so soon, unless something was changed.
        Answering.body = #"{"icons": {}}"#
        await icons.readOwn(from: Answering.client)
        #expect(icons.own.count == 2)
        await icons.readOwn(from: Answering.client, atOnce: true)
        #expect(icons.own.isEmpty && icons.icon(of: "Lantern", in: ["example/lantern"]) != nil)
    }

    @Test func anIconIsAskedForAgainUntilTheServiceHasIt() async throws {
        let icons = ProjectIcons()
        Answering.status = 503
        await icons.read("example/lantern", from: Answering.client, pauses: [])
        #expect(icons.found.isEmpty)
        await icons.read("example/lantern", from: client)
        #expect(icons.found.count == 1)
    }

    @Test(arguments: [
        (401, Trouble.Unnamed), (403, .Refused), (404, .Stranger), (500, .Fault), (502, .Away), (200, .Mismatch),
    ]) func saysWhatToDo(status: Int, trouble: Trouble) async {
        Answering.status = status
        do {
            _ = try await Answering.client.projects()
            Issue.record("\(status) is no answer")
        } catch { #expect(Trouble(error) == trouble) }
    }

    @Test func whatTheServiceSaysIsNotTakenForAStranger() async {
        (Answering.status, Answering.body) = (404, #"{"problem": "there is no such session"}"#)
        await #expect(throws: Trouble.Told(problem: "there is no such session")) { try await Answering.client.projects() }
        (Answering.status, Answering.body) = (200, #"{"something": "newer"}"#)
        await #expect(throws: Trouble.Mismatch) { try await Answering.client.projects() }
    }

    @Test func anAddressIsKeptOnlyOnceItAnswered() async throws {
        let store = try #require(UserDefaults(suiteName: "TroubleTests"))
        store.removePersistentDomain(forName: "TroubleTests")
        Answering.status = 403
        let app = AppModel(store: store)
        await #expect(throws: Trouble.Refused) { try await app.connect(to: Answering.server, session: Answering.session) }
        #expect(app.client == nil && AppModel(store: store).client == nil)
        try await app.connect(to: Fixture.server, session: Fixture.session)
        #expect(AppModel(store: store).client?.server == Fixture.server)
        app.disconnect()
        #expect(app.projects.value == nil && AppModel(store: store).client == nil)
    }

    @Test func aRefusedTaskSaysWhy() async throws {
        (Answering.status, Answering.body) = (403, #"{"problem": "not allowed here"}"#)
        await #expect(throws: Trouble.Told(problem: "not allowed here")) { try await Answering.client.perform(.setTask(repository: "example/lantern", text: "Add", agent: Run.request)) }
        Answering.status = 502
        await #expect(throws: Trouble.Away) { try await Answering.client.perform(.withdrawTask(repository: "example/lantern", task: "t1")) }
        (Answering.status, Answering.body) = (200, "{}")
    }

    @Test func theLastAnswerStaysWhenTheComputerGoesAway() async throws {
        (Answering.status, Answering.body) = (200, #"{"at": "2027-01-01T00:00:00Z", "projects": []}"#)
        let app = AppModel(client: Answering.client, store: nil)
        await app.readProjects()
        #expect(app.projects.value == [] && app.projects.trouble == nil)
        Answering.status = 502
        await app.readProjects()
        #expect(app.projects.value == [] && app.projects.trouble == .Away)
        app.disconnect()
        (Answering.status, Answering.body) = (200, "{}")
    }
}
