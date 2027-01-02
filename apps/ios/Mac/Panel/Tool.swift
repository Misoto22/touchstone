import Foundation

/// The program on this Mac that does the work, as a command. It answers also while its service does not.
struct Tool: Sendable {
    var command: [String]
    /// Where it finds other programs, as its service does.
    var path: String

    private static let module = "touchstone.cli"

    /// The one whose service is installed here, or else the one that was installed as a command.
    static func found(home: URL = .homeDirectory) -> Tool? {
        let usual = ["\(home.path)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let agent = home.appending(path: "Library/LaunchAgents/touchstone.serve.plist")
        if let data = try? Data(contentsOf: agent), let written = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let words = written["ProgramArguments"] as? [String], let end = words.firstIndex(of: module), let start = words.firstIndex(where: { $0.contains("python") }), start < end,
            FileManager.default.isExecutableFile(atPath: words[start])
        {
            let path = (written["EnvironmentVariables"] as? [String: String])?["PATH"]
            return Tool(command: Array(words[start...end]), path: path ?? usual.joined(separator: ":"))
        }
        return usual.map { "\($0)/touchstone" }.first { FileManager.default.isExecutableFile(atPath: $0) }.map { Tool(command: [$0], path: usual.joined(separator: ":")) }
    }

    /// What it says to one question. What it refuses, it says why.
    @concurrent
    func ask(_ words: [String], given: Data? = nil) async throws -> Data {
        let process = Process(), into = Pipe(), out = Pipe(), wrong = Pipe()
        process.executableURL = URL(filePath: command[0])
        process.arguments = command.dropFirst() + words
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": path, "NO_COLOR": "1"]) { $1 }
        process.currentDirectoryURL = .homeDirectory
        (process.standardInput, process.standardOutput, process.standardError) = (into, out, wrong)
        try process.run()
        // All three at the same time: one that is full would hold up the others.
        async let problem = Self.all(of: wrong), answer = Self.all(of: out), passed: Void = Self.pass(given, to: into)
        let (told, said, _) = await (answer, problem, passed)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let last = String(decoding: said, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
            throw Trouble.Told(problem: last.replacing("touchstone: ", with: ""))
        }
        return told
    }

    /// A program that ends without reading what it was given says itself what was wrong.
    @concurrent
    private static func pass(_ given: Data?, to pipe: Pipe) async {
        let end = pipe.fileHandleForWriting
        _ = fcntl(end.fileDescriptor, F_SETNOSIGPIPE, 1)
        if let given { try? end.write(contentsOf: given) }
        try? end.close()
    }

    @concurrent
    private static func all(of pipe: Pipe) async -> Data { (try? pipe.fileHandleForReading.readToEnd()) ?? Data() }
}
