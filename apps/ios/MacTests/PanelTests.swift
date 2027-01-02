import Foundation
import Testing

@testable import Touchstone

@MainActor
struct PanelTests {
    private static func kept(_ terminals: Bool) -> String {
        #"{"name": "machines", "path": "/made/up", "values": {"terminals": \#(terminals)}, "written": {}, "is_own": false, "problem": ""}"#
    }

    private static func state(_ terminals: Bool) -> Data {
        Data(#"{"version": "1", "services": [], "machine": \#(kept(terminals)), "projects": []}"#.utf8)
    }

    /// Answers as the program does, and keeps what it was asked.
    @MainActor private final class Program {
        var isOn = false, refuses = false
        var given: [Data] = []

        func answer(_ words: [String], _ data: Data?) throws -> Data {
            switch words.dropFirst().first {
            case "change":
                given.append(data ?? Data())
                if refuses { throw Trouble.Told(problem: "not a flag") }
                isOn.toggle()
                return Data(PanelTests.kept(isOn).utf8)
            case "state": return PanelTests.state(isOn)
            case "conditions": return Data(#"[{"name": "docker", "state": "missing", "command": "x"}, {"name": "awake", "state": "ok", "command": ""}]"#.utf8)
            default: throw Trouble.Told(problem: "nothing")
            }
        }
    }

    private func settled(_ isSo: () -> Bool) async {
        for _ in 0..<200 where !isSo() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func aChangeIsSeenAtOnceAndSentAsItIsMeant() async throws {
        let program = Program(), panel = Panel { { try program.answer($0, $1) } }
        await panel.read()
        #expect(panel.missing.map(\.name) == ["docker"] && !panel.isWell)
        panel.set(Panel.machine, ["terminals"], to: .flag(true))
        #expect(panel.file(Panel.machine)?.values[["terminals"]] == .flag(true))
        await settled { program.isOn }
        let sent = try JSONDecoder().decode([[String: Json]].self, from: #require(program.given.first))
        #expect(sent == [["at": .list([.text("terminals")]), "to": .flag(true)]])
    }

    @Test func whatIsRefusedIsTakenBack() async {
        let program = Program(), panel = Panel { { try program.answer($0, $1) } }
        await panel.read()
        program.refuses = true
        panel.set(Panel.machine, ["terminals"], to: .flag(true))
        await settled { panel.problem != nil && panel.file(Panel.machine)?.values[["terminals"]] == .flag(false) }
        #expect(panel.problem == "Not a flag" && panel.file(Panel.machine)?.values[["terminals"]] == .flag(false))
    }

    @Test func aValueKeepsItsKind() throws {
        let given = #"{"a":[1,2.5,"x",true,null],"b":{"c":3}}"#
        var value = try JSONDecoder().decode(Json.self, from: Data(given.utf8))
        #expect(value[["a"]].list == [.number(1), .number(2.5), .text("x"), .flag(true), .nothing])
        value[["b", "c"]] = .nothing
        value[["d", "e"]] = .number(4)
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        #expect(String(decoding: try coder.encode(value), as: UTF8.self) == #"{"a":[1,2.5,"x",true,null],"b":{},"d":{"e":4}}"#)
    }
}
