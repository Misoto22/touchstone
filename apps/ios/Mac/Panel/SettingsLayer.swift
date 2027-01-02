import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Everything that can be set, over the page one was at: a subject on the left, and what belongs to it beside it.
struct SettingsLayer: View {
    enum Part: String, CaseIterable {
        case app, usage, providers, kit, projects, machines, ci, service, phone, access

        static let groups: [[Part]] = [[.app, .usage], [.providers, .kit, .projects, .machines, .ci], [.service, .phone, .access]]

        var name: LocalizedStringResource {
            switch self {
            case .app: "General"
            case .usage: "Usage"
            case .providers: "Providers"
            case .kit: "Skills and MCP"
            case .projects: "Projects"
            case .machines: "Machines"
            case .ci: "CI runners"
            case .service: "Always on"
            case .phone: "Phone"
            case .access: "Access"
            }
        }

        var sign: String {
            switch self {
            case .app: "slider.horizontal.3"
            case .usage: "gauge.with.dots.needle.33percent"
            case .providers: "cpu"
            case .kit: "puzzlepiece.extension"
            case .projects: "square.stack.3d.up"
            case .machines: "desktopcomputer"
            case .ci: "gearshape.2"
            case .service: "power"
            case .phone: "iphone"
            case .access: "key"
            }
        }

        /// What can be looked for, and is set there.
        var holds: [LocalizedStringResource] {
            switch self {
            case .app: ["Appearance", "Font", "Text size", "Language", "Open at login", "Notifications", "Version", "Source code", "Disconnect"]
            case .usage: ["Subscriptions", "Tokens", "API cost"]
            case .providers: ["Account", "Models", "Sign in", "Sign out", "Update"]
            case .kit: ["MCP servers", "Skills", "Add an MCP server"]
            case .projects: ["How far agents go", "Who decides", "Who may approve", "Agents", "Another project"]
            case .machines: ["Simulators", "Terminal", "Screen", "Code"]
            case .ci: ["Who runs which jobs"]
            case .service: ["Restart", "Tailscale", "Docker"]
            case .phone: ["Connect", "Address"]
            case .access: ["Who may connect", "Actions"]
            }
        }
    }

    private static let edge: CGFloat = 32
    @State private var words = ""
    @Namespace private var space
    @Environment(Panel.self) private var panel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    private var part: Part { panel.part }

    var body: some View {
        @Bindable var panel = panel
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Settings").foregroundStyle(theme.secondaryInk)
                Text(verbatim: "/").foregroundStyle(theme.secondaryInk.opacity(0.6)).accessibilityHidden(true)
                if part == .providers, let name = providerName {
                    Button { withAnimation(Moves.room) { panel.provider = "" } } label: { Text(part.name).foregroundStyle(theme.secondaryInk).frame(height: 28).contentShape(.rect) }.buttonStyle(Pressable())
                    Text(verbatim: "/").foregroundStyle(theme.secondaryInk.opacity(0.6)).accessibilityHidden(true)
                    Text(verbatim: name).fontWeight(.semibold).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                } else { Text(part.name).fontWeight(.semibold).foregroundStyle(theme.ink).contentTransition(.opacity).accessibilityAddTraits(.isHeader) }
                if part == .service { standing.font(.system(size: 13)).foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).padding(.leading, 4) }
                Spacer(minLength: 12)
                Button("Close", systemImage: "xmark") { dismiss() }.buttonStyle(BarSign(size: 12)).keyboardShortcut(.cancelAction).padding(.trailing, -9)
            }
            .font(.system(size: 14)).lineLimit(1).animation(Moves.choice, value: part).padding(.horizontal, 20).frame(height: 52)
            Rectangle().fill(theme.hairline).frame(height: 1)
            HStack(spacing: 0) {
                side
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.section) { page }
                    .padding(.vertical, 24).frame(maxWidth: 680, alignment: .leading).padding(.horizontal, Self.edge).frame(maxWidth: .infinity)
                    .arrivesAsPage().id([part.rawValue, panel.provider])
                }
                .scrollIndicators(.never).scrollEdgeEffectHidden(true, for: .all)
            }
        }
        .refusal($panel.problem)
        .follows(.control)
        .task { await panel.read() }
    }

    @AppStorage("settings.side") private var wide = 232.0

    private var providerName: String? {
        let id = panel.provider
        return id.isEmpty ? nil : app.providers.value?.first { $0.id == id }?.name ?? app.setups.value?.first { $0.id == id }?.name ?? ProviderLook.name(id)
    }

    private var standing: Text {
        if panel.isMissing { return Text("Touchstone is not installed on this Mac") }
        guard let state = panel.state else { return Text(verbatim: " ") }
        let projects = Text("\(state.projects.count) projects with agents")
        if panel.serve?.isRunning != true { return Text("The service does not run") }
        return panel.missing.isEmpty ? Text("All is running · \(projects)") : Text("\(panel.missing.count) missing · \(projects)")
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField("Search", text: $words).seeking().padding(.bottom, 10)
            let groups = Part.groups.map { $0.filter { found(in: $0) != nil } }.filter { !$0.isEmpty }
            ForEach(Array(groups.enumerated()), id: \.element) { place, parts in
                if place > 0 { Rectangle().fill(theme.hairline).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 8) }
                ForEach(parts, id: \.self) { each in
                    Button { panel.part = each } label: { Label { Text(each.name) } icon: { Image(systemName: each.sign) } }.buttonStyle(SideRow(isOn: each == part, space: space)).labelStyle(SideLabel())
                    ForEach(found(in: each) ?? [], id: \.self) { name in
                        Button { panel.part = each } label: { Text(verbatim: name).foregroundStyle(theme.secondaryInk).padding(.leading, 28) }.buttonStyle(SideRow())
                    }
                }
            }
            if groups.isEmpty { Text("Nothing is called that").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(8) }
            Spacer(minLength: 0)
        }
        .animation(Moves.choice, value: part).animation(Moves.room, value: words)
        .padding(12).frame(width: wide).frame(maxHeight: .infinity).background { Rectangle().fill(Ground.side) }
        .overlay(alignment: .trailing) { Rectangle().fill(theme.hairline).frame(width: 1) }
        .gripped(at: .trailing, width: $wide, in: 190...340, usual: 232).zIndex(1)
    }

    /// Nil where neither its name nor anything in it has the words.
    private func found(in part: Part) -> [String]? {
        guard !words.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let own = part == .projects ? panel.state?.projects.map(\.name) ?? [] : part == .machines ? app.control.value?.machines.map(\.name) ?? [] : []
        let held = (part.holds.map { String(localized: $0) } + own).filter { [$0].match(words) }
        return held.isEmpty && ![String(localized: part.name)].match(words) ? nil : held
    }

    @ViewBuilder private var page: some View {
        if part == .app { AppPart() } else if part == .usage { UsagePart() } else if part == .providers { ProvidersSettings(place: Binding { panel.provider } set: { panel.provider = $0 }).environment(\.hasStrongTitles, true) } else if part == .kit { KitLists(scope: .init(project: "", machine: "", provider: "", own: nil)).environment(\.hasStrongTitles, true) } else if part == .ci { RunnersPart() } else if panel.isMissing { InstallPart() } else if panel.state == nil { Spinner().frame(maxWidth: .infinity, minHeight: 200) } else {
            switch part {
            case .service: ServicePart()
            case .phone: PhonePart()
            case .access: AccessPart()
            case .machines: MachinesPart()
            case .projects: ProjectsPart()
            case .app, .usage, .providers, .kit, .ci: EmptyView()
            }
        }
    }
}

/// Which runner takes which jobs, as on the page CI.
private struct RunnersPart: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        LoadedContent(loaded: app.runners) { runners, _ in
            if !runners.problem.isEmpty { Sign(Text(verbatim: runners.problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
            RunnerRoutes(runners: runners)
        }
        .follows(.runners)
    }
}

/// What to do where the program is not here yet.
private struct InstallPart: View {
    private static let commands = ["uv tool install touchstone-agent", "touchstone setup"]
    @Environment(Panel.self) private var panel

    var body: some View {
        SettingGroup("Install Touchstone in Terminal") {
            ForEach(Self.commands, id: \.self) { command in
                SettingRow(title: Text(verbatim: command).monospaced()) { SettingSign("terminal") } detail: {} end: { Copying(text: command) } under: {}
            }
        }
        Doing(title: "Look again", symbol: "arrow.clockwise") { await panel.read() }
    }
}

struct Copying: View {
    var text: String
    @State private var hasCopied = false

    var body: some View {
        Button(hasCopied ? "Copied" : "Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc") {
            Clipboard.put(text)
            hasCopied = true
        }
        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small).contentTransition(.symbolEffect(.replace))
        .task(id: hasCopied) { if hasCopied, (try? await Task.sleep(for: .seconds(2))) != nil { hasCopied = false } }
    }
}
