import MisotoComponents
import MisotoTheme
import SwiftUI

/// The computer that does the work, how this phone shows it, and leaving it.
struct SettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var asksToLeave = false
    @AppStorage(Notices.isOnKey) private var notifies = false
    @AppStorage(Lock.isOnKey) private var locks = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        NavigationStack {
            Form {
                Computer()
                Section("This iPhone") {
                    NavigationLink { LookSettings() } label: { SettingLabel("Appearance", "circle.lefthalf.filled", .gray) }
                    NavigationLink { NoticeSettings(notices: app.notices) } label: {
                        LabeledContent { Text(notifies ? "Turned on" : "Turned off") } label: { SettingLabel("Notifications", "bell.badge.fill", .red) }
                    }
                    LanguageRow()
                    if let means = Lock.means {
                        Toggle(isOn: Binding { locks } set: { on in Task { await app.lock.turn(on) } }) { SettingLabel("Ask for \(means.name)", means.symbol, .green) }
                    }
                }
                Section("Agents") {
                    let projects = app.projects.value ?? []
                    NavigationLink { AutomationSettings(projects: projects) } label: {
                        LabeledContent { Text(projects.flatMap(\.repositories).count { !$0.agents.isEmpty }, format: .number) } label: { SettingLabel("Automation", "sparkles", .blue) }
                    }
                    NavigationLink { Page(name: Text("Providers"), refresh: app.readProviders) { ProvidersSettings() }.navigationTitle("Providers") } label: { SettingLabel("Providers", "cpu", .amber) }
                    NavigationLink { KitPage().navigationTitle("Skills and MCP") } label: { SettingLabel("Skills and MCP", "puzzlepiece.extension", .blue) }
                    way("Conventions", "ruler", .green, to: .conventions(), in: .projects)
                }
                Section("About") {
                    LabeledContent { Text(verbatim: About.version) } label: { SettingLabel("Version", "info.circle", .gray) }
                    NavigationLink { Licences() } label: { SettingLabel("Licences", "doc.text", .gray) }
                    Link(destination: URL(string: "https://github.com/Misoto22/touchstone")!) {
                        LabeledContent { Image(systemName: "arrow.up.forward").font(.app(.footnote, .semibold)) } label: { SettingLabel("Source code", "chevron.left.forwardslash.chevron.right", .gray) }
                    }
                    .tint(theme.ink)
                }
                Section {
                    Button("Disconnect", role: .destructive) { asksToLeave = true }
                        .confirms(Text("Disconnect from this computer?"), isPresented: $asksToLeave, note: Text("What this phone keeps is deleted. The computer goes on.")) {
                            Button("Disconnect", role: .destructive) {
                                dismiss()
                                app.disconnect()
                            }
                        }
                }
            }
            .font(.app(.body))
            .scrollContentBackground(.hidden)
            .sheetGround()
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
            .task { await app.readControl() }
            .task { await app.readLasting() }
        }
        .presentationDetents([.large])
    }

    /// Something that has its page elsewhere in the app.
    private func way(_ title: LocalizedStringResource, _ symbol: String, _ hue: Hue, to place: Place, in tab: AppTab) -> some View {
        Button {
            dismiss()
            app.tab = tab
            app.paths[tab] = [place]
        } label: {
            LabeledContent { Chevron() } label: { SettingLabel(title, symbol, hue).foregroundStyle(theme.ink) }
        }
    }
}

enum About {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
}

/// The marks that are not ours, and under which terms they are here.
private struct Licences: View {
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Form {
            Section("LobeHub Icons") { Text(verbatim: Self.text).font(.app(.footnote)).textSelection(.enabled) }
            Section("SwiftTerm") { Text(verbatim: "MIT. Copyright (c) 2019-2026 Miguel de Icaza, (c) 2017-2019 The xterm.js authors, (c) 2014-2016 SourceLair, (c) 2012-2013 Christopher Jeffrey").font(.app(.footnote)) }
            Section("UniFFI") { Text(verbatim: "MPL 2.0. github.com/mozilla/uniffi-rs").font(.app(.footnote)) }
            Section("Rust: jiff, regex, serde and what they use") { Text(verbatim: "MIT").font(.app(.footnote)) }
            Section("Simple Icons, SVG Logos") { Text(verbatim: "CC0 1.0").font(.app(.footnote)) }
            Section("Figtree") { Text(verbatim: "SIL Open Font License 1.1").font(.app(.footnote)) }
        }
        .font(.app(.body)).scrollContentBackground(.hidden).sheetGround().navigationTitle("Licences").toolbarTitleDisplayMode(.inline)
    }

    private static var text: String { Bundle.main.url(forResource: "lobehub-icons", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT" }
}

/// Where agents are at work, and how far they go by themselves.
private struct AutomationSettings: View {
    var projects: [Project]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let places = projects.flatMap(\.repositories), kept = places.filter { !$0.agents.isEmpty }
        Form {
            Section {
                ForEach(kept) { place in
                    HStack(alignment: .top, spacing: Space.gap) {
                        ProjectTile(place)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: place.name).font(.app(.callout, .semibold))
                            Sign(Text(place.freedom.words), place.freedom.symbol, place.freedom.hue).font(.app(.subheadline))
                            HStack(spacing: 6) {
                                ForEach(place.agents, id: \.name) { agent in
                                    AgentIcon(name: agent.name, size: 28).accessibilityHidden(false).accessibilityLabel(AgentLook(agent.name).title)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                let rest = places.count - kept.count
                if rest > 0 {
                    LabeledContent { Text(rest, format: .number) } label: { Label("Repositories without an agent", systemImage: "moon.zzz") }
                }
            } footer: {
                Text("How far an agent may go is set on the computer, in the settings of each project.")
            }
        }
        .font(.app(.body)).scrollContentBackground(.hidden).sheetGround().navigationTitle("Automation").toolbarTitleDisplayMode(.inline)
    }
}

extension Repository {
    /// How far agents go here by themselves.
    var freedom: Freedom { merges == true ? (alone == true ? .whole : .some) : .none }
}

enum Freedom {
    case none, some, whole

    var words: LocalizedStringResource {
        switch self {
        case .none: "Opens pull requests, merging is yours"
        case .some: "Merges what is low in risk, asks about the rest"
        case .whole: "Mends and merges without asking"
        }
    }

    var symbol: String {
        switch self {
        case .none: "hand.raised.fill"
        case .some: "arrow.triangle.merge"
        case .whole: "bolt.fill"
        }
    }

    var hue: Hue {
        switch self {
        case .none: .amber
        case .some: .green
        case .whole: .blue
        }
    }
}

/// The name of a setting, with its icon.
struct SettingLabel: View {
    var title: LocalizedStringResource
    var symbol: String
    var hue: Hue

    init(_ title: LocalizedStringResource, _ symbol: String, _ hue: Hue) { (self.title, self.symbol, self.hue) = (title, symbol, hue) }

    var body: some View {
        HStack(spacing: 12) {
            WorkIcon(symbol: symbol, tint: hue.tint, size: Ground.sign)
            Text(title)
        }
    }
}

/// iOS keeps the language of each app, and lets it be chosen there.
private struct LanguageRow: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button { if let url = SystemSettings.app { openURL(url) } } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(verbatim: Self.name)
                    Image(systemName: "arrow.up.forward").font(.app(.footnote, .semibold))
                }
            } label: { SettingLabel("Language", "globe", .green).foregroundStyle(theme.ink) }
        }
        .tint(theme.ink).accessibilityHint(Text("Opens the settings of the system"))
    }

    private static var name: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: code).localizedString(forIdentifier: code)?.localizedCapitalized ?? code
    }
}
