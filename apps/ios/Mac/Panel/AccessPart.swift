import MisotoComponents
import MisotoTheme
import SwiftUI

/// What the phone may see and do on this Mac and the other machines.
struct AccessPart: View {
    @Environment(Panel.self) private var panel

    private var values: Json { panel.state?.machine.values ?? .nothing }

    var body: some View {
        if panel.serve?.isBehind == true { RestartNote() }
        if let problem = panel.state?.machine.problem, !problem.isEmpty { Mistake(problem: problem, path: panel.state?.machine.path ?? "") }
        SettingGroup("What the app may do") {
            flag("sessions", "Sessions", "Reads and continues Claude Code and Codex, with your rights", "bubble.left.and.bubble.right", .blue)
            Switching(
                title: "Agents write to each other", detail: "Those of sessions in the same project, to ask and to tell. None can allow another one anything", symbol: "bubble.left.and.text.bubble.right", hue: .blue,
                isOn: Binding { values[["talk"]].text == "project" } set: { set(["talk"], to: .text($0 ? "project" : "off")) })
            flag("terminals", "Terminal", "Opens a shell on your machines", "terminal", .gray)
            flag("screens", "Screens of the Macs", "Shows them, and uses pointer and keys", "display", .blue)
            flag("simulators", "Simulators", "Starts, touches and removes them", "iphone", .gray)
        }
        SettingGroup("Connected services") {
            flag("app_store", "App Store Connect", nil, "bag", .blue, tech: "appstore")
            flag("cloudflare", "Cloudflare", nil, "cloud", .amber, tech: "cloudflare")
            Writing(title: "Google Search Console", symbol: "magnifyingglass", hue: .blue, prompt: "~/.config/….json", text: values[["search_account"]].text) { set(["search_account"], to: $0.isEmpty ? .nothing : .text($0)) }
            Writing(title: "CI runners, kept in", symbol: "gearshape.2", hue: .gray, prompt: "owner/repository", text: values[["ci", "repository"]].text) { name in
                // Without the repository the rest of it means nothing.
                set(name.isEmpty ? ["ci"] : ["ci", "repository"], to: name.isEmpty ? .nothing : .text(name))
            }
        }
        SettingGroup("Project managers") {
            Switching(title: "Carries out at once what you ask of it", detail: "Otherwise each order waits for a tap. Its own ideas always do", symbol: "bolt", hue: .amber, isOn: bind(["steward", "acts"]))
            Choosing(title: "Effort", symbol: "gauge.with.dots.needle.67percent", hue: .blue, choices: [("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Very high")], selection: Binding { values[["steward", "effort"]].text } set: { set(["steward", "effort"], to: .text($0)) })
            Counting(title: "One report costs at most", symbol: "dollarsign.circle", hue: .green, value: values[["steward", "budget"]].number ?? 1, range: 0.5...20, step: 0.5, format: { $0.formatted(.currency(code: "USD")) }) { set(["steward", "budget"], to: .number($0)) }
        }
        SettingGroup("Permissions of macOS") {
            SettingRow(title: Text("Screen & System Audio Recording")) { SettingSign("record.circle") } detail: { Text("Allow “Touchstone Screen”, to show this Mac") } end: { open("Privacy_ScreenCapture") } under: {}
            SettingRow(title: Text("Accessibility")) { SettingSign("accessibility") } detail: { Text("Allow “Touchstone Screen”, to use its pointer and keys") } end: { open("Privacy_Accessibility") } under: {}
        }
    }

    private func open(_ pane: String) -> some View {
        Link(destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!) { Label("Open Settings", systemImage: "arrow.up.forward") }.buttonStyle(.quiet).font(.system(size: 12))
    }

    private func flag(_ name: String, _ title: LocalizedStringResource, _ detail: LocalizedStringResource?, _ symbol: String, _ hue: Hue, tech: String? = nil) -> some View {
        Switching(title: title, detail: detail, symbol: symbol, hue: hue, tech: tech, isOn: bind([name]))
    }

    private func bind(_ path: [String]) -> Binding<Bool> { Binding { values[path].flag } set: { set(path, to: .flag($0)) } }
    private func set(_ path: [String], to value: Json) { panel.set(Panel.machine, path, to: value) }
}

/// A file that cannot be read as it is now.
struct Mistake: View {
    var problem: String, path: String

    var body: some View {
        SettingRow(title: Text("This file has a mistake")) { SettingSign("exclamationmark.triangle") } detail: { Text(verbatim: problem) } end: {
            Button("Open") { ThisSystem.edit(path) }.buttonStyle(.quiet)
        } under: {}
        .card()
    }
}
