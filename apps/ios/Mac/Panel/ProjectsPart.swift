import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What the agents may do in each project, and with which models.
struct ProjectsPart: View {
    @Environment(Panel.self) private var panel
    @State private var chosen = ""
    @State private var draft = ""

    var body: some View {
        let projects = panel.state?.projects ?? []
        if let project = projects.first(where: { $0.name == chosen }) ?? projects.first {
            if projects.count > 1 {
                Pills(selection: Binding { project.name } set: { chosen = $0 }, choices: projects.map { .init(value: $0.name, name: Text(verbatim: Self.short($0.name))) }) { ProjectTile(name: Self.short($0), repositories: [$0], size: 20) }
            }
            ProjectSettings(project: project).id(project.name)
        }
        SettingGroup("Another project") {
            SettingRow(title: Text("Let agents work on it")) { TechIcon(name: "github", symbol: "plus", size: 20) } detail: { Text("It is copied to this Mac, and its settings are kept here") } end: {
                HStack(spacing: 10) {
                    TextField(text: $draft, prompt: Text(verbatim: "owner/repository")) { Text("Repository") }.textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).frame(width: 200).settable()
                    Doing(title: "Add", symbol: "plus") {
                        try await panel.adopt(draft)
                        (chosen, draft) = (draft, "")
                    }
                    .disabled(draft.wholeMatch(of: /[\w.\-]+\/[\w.\-]+/) == nil)
                }
            } under: {}
        }
    }

    static func short(_ name: String) -> String { name.split(separator: "/").last.map(String.init) ?? name }
}

private struct ProjectSettings: View {
    var project: Panel.Kept
    @Environment(Panel.self) private var panel

    private var values: Json { project.values }

    var body: some View {
        if !project.problem.isEmpty { Mistake(problem: project.problem, path: project.path) }
        if project.isOwn {
            SettingRow(title: Text("Set in the project itself")) { SettingSign("lock") } detail: { Text("It has a touchstone.toml of its own, which is changed there, with a pull request.") } end: {} under: {}
        }
        Group {
            SettingGroup("How far agents go") {
                Choosing(title: "By themselves they", symbol: "figure.walk", hue: .blue, choices: [(1, "Only rehearse"), (2, "Open a pull request"), (3, "Merge too")], selection: reach)
                Choosing(title: "Who decides", symbol: "hand.raised", hue: .amber, choices: [("person", "You, where it is risky"), ("nobody", "Nobody, all goes on")], selection: text(["permissions", "decides"]))
                Listing(title: "Who may approve", symbol: "person.badge.shield.checkmark", hue: .green, prompt: "GitHub login", items: values[["permissions", "approvers"]].texts) { set(["permissions", "approvers"], to: .texts($0)) }
                Switching(title: "The app may set tasks", symbol: "text.badge.plus", hue: .blue, isOn: Binding { values[["permissions", "app"]].texts.contains("task") } set: { set(["permissions", "app"], to: .texts($0 ? ["read", "task"] : ["read"])) })
            }
            SettingGroup("Agents") { ForEach(loops, id: \.self) { LoopRow(name: $0, project: project) } }
            SettingGroup("Models") {
                ModelLine(title: "Writes", symbol: "hammer", role: "author", project: project)
                ModelLine(title: "Reviews", symbol: "checkmark.seal", role: "reviewer", project: project)
                ModelLine(title: "Searches first", symbol: "binoculars", role: "scout", canBeNone: true, project: project)
                ModelLine(title: "Steps in when a limit is reached", symbol: "arrow.triangle.branch", role: "spare", canBeNone: true, project: project)
                Counting(title: "Stop when this much of the allowance is used", symbol: "gauge.with.dots.needle.67percent", hue: .amber, value: (values[["model", "max_usage"]].number ?? 0.8) * 100, range: 10...100, step: 5, format: { "\(Int($0.rounded()))%" }) { set(["model", "max_usage"], to: .number(($0 / 5).rounded() * 5 / 100)) }
            }
            SettingGroup("Limits") {
                count("Pull requests open at once", "arrow.triangle.pull", .blue, ["limits", "open_pulls"], 1...20)
                count("Attempts at one finding", "repeat", .gray, ["limits", "attempts"], 1...5)
                count("Times it takes up a pull request again", "arrow.uturn.left", .gray, ["limits", "follow_ups"], 0...10)
                count("Files in a change, before you are asked", "doc.on.doc", .amber, ["limits", "changed_files"], 1...200)
                count("Lines in a change, before you are asked", "text.alignleft", .amber, ["limits", "changed_lines"], 50...5000, step: 50)
            }
            SettingGroup("Packages") {
                Switching(title: "Updates are merged once their checks pass", symbol: "shippingbox", hue: .green, isOn: Binding { values[["upgrades", "automatic"]].flag } set: { set(["upgrades", "automatic"], to: .flag($0)) })
                count("Days a new version rests first", "calendar", .gray, ["upgrades", "rest_days"], 0...30)
            }
            SettingGroup("Tests") {
                Writing(title: "Branch", symbol: "arrow.triangle.branch", hue: .blue, text: values[["project", "branch"]].text) { if !$0.isEmpty { set(["project", "branch"], to: .text($0)) } }
                Choosing(title: "Run in", symbol: "shippingbox", hue: .blue, choices: [("docker", "Docker"), ("github", "GitHub only")] + (values[["sandbox", "kind"]].text == "host" ? [("host", "This Mac, unprotected")] : []), selection: text(["sandbox", "kind"]))
                Writing(title: "Docker image", symbol: "cube", hue: .blue, text: values[["sandbox", "image"]].text) { set(["sandbox", "image"], to: $0.isEmpty ? .nothing : .text($0)) }
                count("Minutes until they are stopped", "timer", .amber, ["project", "timeout"], 1...120, share: 60)
            }
        }
        .disabled(project.isOwn || !project.problem.isEmpty)
        SettingRow(title: Text("All of it, in the file")) { SettingSign("doc.text") } detail: { Text(verbatim: MachinesPart.short(project.path)).lineLimit(1).truncationMode(.middle) } end: {
            Button("Open") { ThisSystem.edit(project.path) }.buttonStyle(.quiet).font(.system(size: 12))
        } under: {}
        .card()
    }

    private var loops: [String] {
        let usual = ["audit", "security", "docs", "devops"]
        return usual + values[["loop"]].tree.keys.filter { !usual.contains($0) }.sorted()
    }

    /// Each step includes those before it.
    private var reach: Binding<Int> {
        Binding {
            let given = values[["permissions", "unattended"]].texts
            return given.contains("merge") ? 3 : given.contains("publish") ? 2 : 1
        } set: { set(["permissions", "unattended"], to: .texts(Array(["rehearse", "publish", "merge"].prefix($0)))) }
    }

    private func text(_ path: [String]) -> Binding<String> { Binding { values[path].text } set: { set(path, to: .text($0)) } }

    /// - Parameter share: How many of what is kept make one of what is shown.
    private func count(_ title: LocalizedStringResource, _ symbol: String, _ hue: Hue, _ path: [String], _ range: ClosedRange<Double>, step: Double = 1, share: Double = 1) -> some View {
        Counting(title: title, symbol: symbol, hue: hue, value: (values[path].number ?? 0) / share, range: range, step: step) { set(path, to: .number(($0 * share).rounded())) }
    }

    private func set(_ path: [String], to value: Json) { panel.set(project.name, path, to: value) }
}

private struct LoopRow: View {
    var name: String
    var project: Panel.Kept
    @State private var asksToRemove = false
    @Environment(Panel.self) private var panel

    var body: some View {
        let isOn = project.values[["loop"]].tree[name] != nil
        SettingRow(title: AgentLook(name).title) { AgentIcon(name: name, size: 20) } detail: {
            if isOn { Text(verbatim: project.values[["loop", name, "focus"]].text).lineLimit(2) }
        } end: {
            Toggle(isOn: Binding { isOn } set: { turn($0) }) { AgentLook(name).title }.labelsHidden()
                .confirms(Text("Turn this agent off? What you wrote for it is deleted."), isPresented: $asksToRemove) { Button("Turn off", role: .destructive) { set(.nothing) } }
        } under: {}
    }

    private func turn(_ on: Bool) {
        // One that says more than its name was written by hand.
        if on { set(.tree([:])) } else if project.written[["loop", name]].tree.isEmpty { set(.nothing) } else { asksToRemove = true }
    }

    private func set(_ value: Json) { panel.set(project.name, ["loop", name], to: value) }
}

/// Whose model has a part, which one, and how hard it thinks.
private struct ModelLine: View {
    var title: LocalizedStringResource
    var symbol: String
    var role: String
    var canBeNone = false
    var project: Panel.Kept
    @State private var name = ""
    @FocusState private var isWriting: Bool
    @Environment(Panel.self) private var panel

    private var values: Json { project.values[["model", role]] }
    private var provider: String { values[["provider"]].text }

    var body: some View {
        SettingRow(title: Text(title)) { if provider.isEmpty { SettingSign(symbol) } else { ProviderIcon(id: provider, size: 20) } } detail: {} end: {
            HStack(spacing: 10) {
                if !provider.isEmpty {
                    TextField(text: $name, prompt: Text("usual model")) { Text("Model") }.textFieldStyle(.plain).font(.system(size: 13)).focused($isWriting).onSubmit(keep).padding(.horizontal, 9).frame(width: 130).settable(isOn: isWriting)
                    OneOf("Effort", chosen: values[["effort"]].text, of: ["", "low", "medium", "high", "xhigh", "max", "ultra"]) { set("effort", to: $0.isEmpty ? .nothing : .text($0)) } name: { $0.isEmpty ? Text("Usual effort") : Text(verbatim: $0) }
                }
                OneOf("Provider", chosen: provider, of: (canBeNone ? [""] : []) + ["claude", "codex", "gemini"]) { choose($0) } name: { $0.isEmpty ? Text("Nobody") : Text(verbatim: ProviderLook.name($0)) }
            }
            .labelsHidden().fixedSize().font(.system(size: 13))
        } under: {}
        .onAppear { name = values[["name"]].text }
        .onChange(of: values) { if !isWriting { name = values[["name"]].text } }
        .onChange(of: isWriting) { if !isWriting { keep() } }
    }

    /// The name of a model means nothing to another provider.
    private func choose(_ id: String) {
        guard id != provider else { return }
        if id.isEmpty { return panel.set(project.name, ["model", role], to: .nothing) }
        panel.change(project.name, [.init(at: ["model", role, "name"], to: .nothing), .init(at: ["model", role, "effort"], to: .nothing), .init(at: ["model", role, "provider"], to: .text(id))])
    }

    private func keep() { if name != values[["name"]].text { set("name", to: name.isEmpty ? .nothing : .text(name)) } }
    private func set(_ part: String, to value: Json) { panel.set(project.name, ["model", role, part], to: value) }
}
