import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The machines that are shown, and how each is reached.
struct MachinesPart: View {
    @State private var open: String?
    @Environment(Panel.self) private var panel

    private var machines: [(id: String, values: Json)] {
        let all = panel.state?.machine.values[["machines"]].tree ?? [:]
        // This one first, as in the app.
        return all.map { ($0.key, $0.value) }.sorted { ($0.1[["host"]].text.isEmpty ? 0 : 1, $0.0) < ($1.1[["host"]].text.isEmpty ? 0 : 1, $1.0) }
    }

    /// Of the owner's own, those that are not shown yet.
    private var others: [(name: String, system: String)] {
        let known = Set(machines.map { $0.values[["host"]].text.split(separator: "@").last.map(String.init) ?? "" })
        return (panel.sharing?.peers ?? [:]).filter { !known.contains($0.key) }.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
    }

    var body: some View {
        if panel.serve?.isBehind == true { RestartNote() }
        if machines.isEmpty { EmptyScene("No machine yet", systemImage: "desktopcomputer") } else {
            SettingGroup("Shown in the app", note: Text(machines.count, format: .number)) {
                ForEach(machines, id: \.id) { machine in
                    MachineSettings(id: machine.id, values: machine.values, isOpen: open == machine.id) { withAnimation(Moves.room) { open = open == machine.id ? nil : machine.id } }
                }
            }
        }
        SettingGroup("On every machine") {
            Listing(title: "Folders with your projects", symbol: "folder", hue: .blue, prompt: "", items: panel.state?.machine.values[["code"]].texts.map(Self.short) ?? [], isFolders: true) { panel.set(Panel.machine, ["code"], to: .texts($0)) }
        }
        if !others.isEmpty {
            SettingGroup("Yours too, and not shown") {
                ForEach(others, id: \.name) { other in
                    SettingRow(title: Text(verbatim: other.name)) { TechIcon(name: other.system == "macOS" ? "apple" : "linux", symbol: "desktopcomputer", size: 20) } detail: { Text("Is asked over SSH, which has to work without a password") } end: {
                        Button("Add", systemImage: "plus") { panel.set(Panel.machine, ["machines", Self.id(other.name)], to: .tree(["name": .text(other.name), "host": .text(other.name)])) }.buttonStyle(.quiet).font(.system(size: 12))
                    } under: {}
                }
            }
        }
    }

    static func short(_ path: String) -> String { path.hasPrefix(URL.homeDirectory.path) ? path.replacing(URL.homeDirectory.path, with: "~", maxReplacements: 1) : path }
    private static func id(_ name: String) -> String { String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
}

/// A machine on one line, and what is set for it below while it is open.
private struct MachineSettings: View {
    var id: String
    var values: Json
    var isOpen: Bool
    var turn: () -> Void
    @State private var asksToRemove = false
    @State private var isOver = false
    @Environment(Panel.self) private var panel
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var isHere: Bool { values[["host"]].text.isEmpty }
    private var name: String { values[["name"]].text }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: turn) {
                HStack(spacing: 12) {
                    if let machine = app.control.value?.machines.first(where: { $0.id == id }) { MachineIcon(machine: machine, size: 28) } else { SettingSign("desktopcomputer").frame(width: 28, height: 28) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name).font(.app(.subheadline)).foregroundStyle(theme.ink)
                        (isHere ? Text("This Mac") : Text(verbatim: values[["host"]].text)).font(.system(size: 12)).foregroundStyle(theme.secondaryInk)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 16)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.secondaryInk).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.vertical, 10).padding(.horizontal, 8).background(theme.ink.opacity(isOver ? 0.04 : 0), in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.horizontal, -8).onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
            .accessibilityHint(isOpen ? Text("Closes its settings") : Text("Opens its settings"))
            if isOpen { inside.padding(.leading, 40).padding(.bottom, 12).transition(.opacity.combined(with: .offset(y: -6))) }
        }
        .clipped()
    }

    private var inside: some View {
        SettingLines {
            Writing(title: "Name", symbol: "tag", hue: .gray, text: name) { if !$0.isEmpty { set("name", to: .text($0)) } }
            if !isHere { Writing(title: "Reached by SSH as", symbol: "network", hue: .blue, prompt: "user@host", text: values[["host"]].text) { if !$0.isEmpty { set("host", to: .text($0)) } } }
            Listing(title: "Folders with your projects", symbol: "folder", hue: .blue, prompt: "~/code", items: values[["code"]].texts.map(MachinesPart.short), isFolders: isHere) { set("code", to: .texts($0)) }
            Counting(title: "Sessions at the same time", symbol: "square.stack", hue: .green, value: values[["at_once"]].number ?? 4, range: 1...50) { set("at_once", to: .number($0)) }
            Writing(title: "ComfyUI, for pictures", symbol: "photo", hue: .amber, prompt: "http://host:8188", text: values[["pictures"]].text) { set("pictures", to: $0.isEmpty ? .nothing : .text($0)) }
            if !isHere {
                HStack {
                    Spacer(minLength: 0)
                    Button("Remove from the app", role: .destructive) { asksToRemove = true }.buttonStyle(.quiet)
                        .confirms(Text("Remove \(name) from the app?"), isPresented: $asksToRemove, note: Text("Nothing changes on the machine itself.")) {
                            Button("Remove", role: .destructive) { panel.set(Panel.machine, ["machines", id], to: .nothing) }
                        }
                }
                .padding(.top, 12)
            }
        }
    }

    private func set(_ name: String, to value: Json) { panel.set(Panel.machine, ["machines", id, name], to: value) }
}
