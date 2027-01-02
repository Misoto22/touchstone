#if DEBUG
import Foundation

extension Fixture {
    /// Made-up answers of the program, which also take changes.
    @MainActor
    static func panel(_ arguments: [String] = CommandLine.arguments) -> Panel? {
        guard arguments.contains("-fixture") else { return nil }
        let made = Made(isMissing: arguments.contains("-uninstalled"))
        let panel = Panel(find: { () -> Panel.Ask? in made.isMissing ? nil : { try await made.answer($0, $1) } })
        if let part = arguments.firstIndex(of: "-settings").flatMap({ arguments.dropFirst($0 + 1).first }).flatMap(SettingsLayer.Part.init) { panel.part = part }
        return panel
    }

    @MainActor
    private final class Made {
        private var state = try! JSONDecoder().decode(Json.self, from: Data(text.utf8))
        private var mended: Set<String> = []
        /// With `-uninstalled` it is installed while the app is open, as its owner would.
        private let installed: Date
        var isMissing: Bool { installed > .now }

        init(isMissing: Bool) { installed = isMissing ? .now + 12 : .distantPast }

        func answer(_ words: [String], _ given: Data?) async throws -> Data {
            try? await Task.sleep(for: .milliseconds(200))
            let encoder = JSONEncoder(), about = words.dropFirst(2).first ?? ""
            switch words.dropFirst().first {
            case "conditions":
                let all = ["service", "awake", "tailscale", "docker", "agents", "restart"]
                return try encoder.encode(all.map { ["name": $0, "state": $0 == "restart" ? "person" : $0 == "docker" && !mended.contains($0) ? "missing" : "ok", "command": $0 == "docker" ? "brew services start colima" : ""] })
            case "sharing": return try encoder.encode(state[["sharing"]])
            case "repair":
                mended.insert(about)
                return Data("{}".utf8)
            case "change":
                let changes = try JSONDecoder().decode([Json].self, from: given ?? Data())
                let projects = state[["projects"]].list, index = projects.firstIndex { $0[["name"]].text == about }
                var kept = index.map { projects[$0] } ?? state[["machine"]]
                for change in changes { kept[["values"] + change[["at"]].texts] = change[["to"]] }
                if let index {
                    var all = projects
                    all[index] = kept
                    state[["projects"]] = .list(all)
                } else {
                    state[["machine"]] = kept
                    state[["services"]] = .list(state[["services"]].list.map { each in
                        var each = each
                        if each[["name"]].text == "serve" { each[["is_behind"]] = .flag(true) }
                        return each
                    })
                }
                return try encoder.encode(kept)
            default: return try encoder.encode(state)
            }
        }
    }

    private static let text = """
        {"version": "0.3.1",
         "services": [
          {"name": "serve", "is_installed": true, "is_running": true, "started": 1798850000, "is_behind": false, "log": "/Users/you/.local/state/touchstone/serve.log", "arguments": {"--allow": ["you@example.com"], "--actions": ["you/*"], "--project": ["lantern=you/lantern,you/lantern-ios"], "--port": ["8642"]}},
          {"name": "watch", "is_installed": true, "is_running": true, "started": 1798840000, "is_behind": false, "log": "/Users/you/.local/state/touchstone/watch.log", "arguments": {"--every": ["4h"]}}],
         "sharing": {"address": "https://studio.example.ts.net", "link": "touchstone://connect?to=https%3A%2F%2Fstudio.example.ts.net", "login": "you@example.com", "peers": {"workshop": "linux", "attic": "macOS"}, "problem": ""},
         "machine": {"name": "machines", "path": "/Users/you/.config/touchstone/machines.toml", "is_own": false, "problem": "", "written": {},
          "values": {"sessions": true, "talk": "project", "terminals": true, "screens": true, "simulators": false, "app_store": true, "cloudflare": false, "search_account": null, "code": ["~/code"],
           "steward": {"name": "claude-sonnet-5-6", "effort": "medium", "budget": 1, "acts": false},
           "machines": {"studio": {"name": "Studio", "host": "", "code": ["~/code"], "at_once": 4, "pictures": ""}, "workshop": {"name": "Workshop", "host": "workshop", "code": [], "at_once": 8, "pictures": "http://workshop:8188"}}}},
         "projects": [
          {"name": "you/lantern", "path": "/Users/you/.config/touchstone/you--lantern.toml", "is_own": false, "problem": "", "written": {},
           "values": {"project": {"branch": "main", "timeout": 900}, "sandbox": {"kind": "docker", "image": "lantern-tests"}, "permissions": {"decides": "person", "unattended": ["rehearse", "publish"], "approvers": ["you"], "app": ["read", "task"]},
            "loop": {"audit": {"focus": "Wrong results, lost data and unhandled failures in the core of this project."}, "devops": {"focus": "Checks that fail on the default branch."}},
            "model": {"max_usage": 0.8, "author": {"provider": "claude", "name": "claude-opus-5-6", "effort": "high"}, "reviewer": {"provider": "codex", "name": "", "effort": ""}, "scout": null, "spare": {"provider": "gemini", "name": "", "effort": ""}},
            "limits": {"attempts": 3, "follow_ups": 3, "open_pulls": 3, "changed_files": 10, "changed_lines": 400}, "upgrades": {"automatic": true, "rest_days": 3}}},
          {"name": "you/harbour", "path": "/Users/you/code/harbour/touchstone.toml", "is_own": true, "problem": "", "written": {},
           "values": {"project": {"branch": "main", "timeout": 900}, "sandbox": {"kind": "github", "image": ""}, "permissions": {"decides": "nobody", "unattended": ["rehearse", "publish", "merge"], "approvers": [], "app": ["read"]}, "loop": {"security": {"focus": "Missing checks of who asks."}},
            "model": {"max_usage": 0.8, "author": {"provider": "claude", "name": "", "effort": ""}, "reviewer": {"provider": "claude", "name": "", "effort": ""}, "scout": null, "spare": null}, "limits": {"attempts": 3, "follow_ups": 3, "open_pulls": 3, "changed_files": 10, "changed_lines": 400}, "upgrades": {"automatic": false, "rest_days": 3}}}]}
        """
}
#endif
