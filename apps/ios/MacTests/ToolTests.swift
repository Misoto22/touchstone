import Foundation
import Testing

@testable import Touchstone

/// The program on this Mac, with a script in its place.
struct ToolTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func script(_ name: String, _ lines: String) throws -> String {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appending(path: name)
        try Data("#!/bin/sh\n\(lines)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    @Test func itIsTheOneThatTheServiceRuns() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let python = try script("python3", "true"), agents = home.appending(path: "Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let written: [String: Any] = ["ProgramArguments": [python, "-m", "touchstone.cli", "serve", "--port", "8642"], "EnvironmentVariables": ["PATH": "/made/up"]]
        try PropertyListSerialization.data(fromPropertyList: written, format: .xml, options: 0).write(to: agents.appending(path: "touchstone.serve.plist"))
        let tool = try #require(Tool.found(home: home))
        #expect(tool.command == [python, "-m", "touchstone.cli"] && tool.path == "/made/up")
    }

    @Test func whatIsGivenArrivesAndALongAnswerComesBackWhole() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let tool = Tool(command: [try script("echo", "echo \"$@\"; cat")], path: "/usr/bin:/bin")
        let long = Data(repeating: 97, count: 400_000)
        let told = try await tool.ask(["change", "machines"], given: long)
        #expect(told == Data("change machines\n".utf8) + long)
    }

    @Test func aRefusalSaysWhy() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let tool = Tool(command: [try script("refuse", "echo 'a line before' >&2; echo 'touchstone: terminals: not a flag' >&2; exit 2")], path: "/usr/bin:/bin")
        await #expect { try await tool.ask(["change"]) } throws: { error in
            if case Trouble.Told(let problem) = error { problem == "terminals: not a flag" } else { false }
        }
    }
}
