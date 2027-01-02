import Foundation
import Observation

/// Touchstone itself on this Mac: what runs, how a phone gets here, and every setting.
@MainActor @Observable
final class Panel {
    struct Running: Decodable, Identifiable, Equatable {
        var name: String
        var isInstalled: Bool, isRunning: Bool
        var started: Double?
        var isBehind: Bool
        var log: String
        var arguments: [String: [String]]
        var id: String { name }
    }

    /// A file with settings.
    struct Kept: Decodable, Identifiable, Equatable {
        var name: String, path: String
        var values: Json, written: Json
        var isOwn: Bool
        var problem: String
        var id: String { name }
    }

    struct State: Decodable, Equatable {
        var version: String
        var services: [Running]
        var machine: Kept
        var projects: [Kept]
    }

    struct Sharing: Decodable, Equatable {
        var address: String, link: String, login: String
        var peers: [String: String]
        var problem: String
    }

    private struct Told: Decodable { var name: String, state: String, command: String }

    struct Change: Encodable, Equatable {
        var at: [String]
        var to: Json
    }

    private(set) var state: State?
    private(set) var sharing: Sharing?
    private(set) var conditions: [LastingCondition]?
    private(set) var isMissing = false
    /// The page of the settings that is open.
    var part = SettingsLayer.Part.service { didSet { provider = "" } }
    /// The provider that is open there. Empty: all of them.
    var provider = ""
    /// Why the last change was refused.
    var problem: String?
    typealias Ask = (_ words: [String], _ given: Data?) async throws -> Data
    private let find: () -> Ask?
    private let isMade: Bool
    /// Changes go one after the other, each to the file that the one before left.
    private var last: Task<Void, Never>?

    /// - Parameter find: Something that answers in place of the program, or nil as long as that is not installed.
    init(find: (() -> Ask?)? = nil) {
        isMade = find != nil
        self.find = find ?? { Tool.found().map { tool in { try await tool.ask($0, given: $1) } } }
    }

    var serve: Running? { state?.services.first { $0.name == "serve" } }
    var watch: Running? { state?.services.first { $0.name == "watch" } }
    var missing: [LastingCondition] { conditions?.filter { $0.state == "missing" } ?? [] }
    var isWell: Bool { serve?.isRunning == true && missing.isEmpty }

    func read() async {
        async let state: State? = try? told(["state"]), sharing: Sharing? = try? told(["sharing"]), conditions: [Told]? = try? told(["conditions"])
        if let state = await state { self.state = state }
        if let sharing = await sharing { self.sharing = sharing }
        if let conditions = await conditions { self.conditions = conditions.map { LastingCondition(name: $0.name, state: $0.state, command: $0.command) } }
    }

    /// Whether the service answers at all. Asked often, and so without starting a program.
    private(set) var isAnswering = true

    func knock() async {
        let port = serve?.arguments["--port"]?.last ?? "8642"
        guard !isMade, let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return }
        // That it does not know who asks is an answer as well.
        isAnswering = (try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5))) != nil
    }

    func file(_ name: String) -> Kept? { name == Self.machine ? state?.machine : state?.projects.first { $0.name == name } }
    static let machine = "machines"

    /// Shown at once, and taken back when the program refuses it.
    func change(_ name: String, _ changes: [Change]) {
        let before = last
        for change in changes { edit(name) { $0.values[change.at] = change.to } }
        last = Task {
            await before?.value
            do {
                let kept: Kept = try await told(["change", name], given: JSONEncoder().encode(changes))
                edit(name) { $0 = kept }
                if let state: State = try? await told(["state"]) { self.state = state }
            } catch {
                problem = Self.words(of: error)
                if let state: State = try? await told(["state"]) { self.state = state }
            }
        }
    }

    func set(_ name: String, _ at: [String], to value: Json) { change(name, [Change(at: at, to: value)]) }

    /// - Throws: Why it was refused.
    func repair(_ what: String) async throws {
        _ = try await answer(["repair", what])
        await read()
    }

    func restart(_ name: String) async throws {
        _ = try await answer(["restart", name])
        await read()
    }

    func stop(_ name: String) async throws {
        _ = try await answer(["stop", name])
        await read()
    }

    func start(_ name: String, with flags: [String: [String]]) async throws {
        _ = try await answer(["arguments", name], given: JSONEncoder().encode(flags))
        await read()
    }

    func adopt(_ repository: String) async throws {
        _ = try await run(["adopt", repository], nil)
        await read()
    }

    private func edit(_ name: String, _ change: (inout Kept) -> Void) {
        guard state != nil else { return }
        if name == Self.machine { change(&state!.machine) } else if let index = state!.projects.firstIndex(where: { $0.name == name }) { change(&state!.projects[index]) }
    }

    private func told<Value: Decodable>(_ words: [String], given: Data? = nil) async throws -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom(Self.key)
        return try decoder.decode(Value.self, from: await answer(words, given: given))
    }

    private func answer(_ words: [String], given: Data? = nil) async throws -> Data { try await run(["panel"] + words, given) }

    private func run(_ words: [String], _ given: Data?) async throws -> Data {
        guard let ask = find() else {
            isMissing = true
            throw Trouble.Told(problem: String(localized: "Touchstone is not installed on this Mac"))
        }
        isMissing = false
        return try await ask(words, given)
    }

    /// Our own names are written as in Swift. Those inside a settings file stay as they are in the file.
    private nonisolated static func key(_ path: [any CodingKey]) -> any CodingKey {
        let name = path.last!.stringValue
        let isInside = path.dropLast().contains { ["values", "written", "arguments", "peers"].contains($0.stringValue) }
        guard !isInside, name.contains("_") else { return path.last! }
        let words = name.split(separator: "_")
        return Name(stringValue: words[0] + words.dropFirst().map(\.capitalized).joined())
    }

    private struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
    }

    static func words(of error: any Error) -> String {
        if case Trouble.Told(let problem) = error { problem.prefix(1).uppercased() + problem.dropFirst() } else { String(localized: "The computer did not answer.") }
    }
}
