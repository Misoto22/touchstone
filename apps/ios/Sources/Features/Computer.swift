import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Which computer everything in the app comes from, and whether it answers.
struct Computer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let isLost = app.projects.trouble != nil || app.control.trouble != nil
        let machine = app.control.value?.machines.first(where: \.isHere)
        Section {
            NavigationLink { ComputerPage() } label: {
                HStack(spacing: Space.gap) {
                    if let machine { MachineIcon(machine: machine, size: 52) } else { WorkIcon(symbol: "desktopcomputer", tint: Hue.gray.tint, size: 52) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: machine?.name ?? app.client?.server.host() ?? "").font(.app(.headline)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                        Sign(isLost ? Text("Does not answer") : Text("Connected"), isLost ? "wifi.slash" : "checkmark.circle.fill", isLost ? .red : .green).font(.app(.subheadline))
                    }
                }
                .padding(.vertical, 6).accessibilityElement(children: .combine)
            }
            LastingRow()
        } header: {
            Text("Your computer")
        } footer: {
            Text("Touchstone works on this computer. This app shows what happens there and passes on what you ask.")
        }
    }
}

/// How it is reached, and what the app may reach through it.
private struct ComputerPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let control = app.control.value
        Form {
            Section {
                LabeledContent { Text(verbatim: app.client?.server.host() ?? "").textSelection(.enabled) } label: { SettingLabel("Address", "network", .blue) }
                LabeledContent { Text(verbatim: moment(app.projects.at, at: .now)) } label: { SettingLabel("Last answer", "clock.arrow.circlepath", .gray) }
                if let version = control?.version { LabeledContent { Text(verbatim: version) } label: { SettingLabel("Version of Touchstone", "shippingbox", .gray) } }
            }
            if let reach = control?.reach {
                Section {
                    row("Sessions", reach.sessions) { WorkIcon(symbol: "bubble.left.and.bubble.right", tint: Hue.blue.tint, size: Ground.sign) }
                    row("Agents write to each other", reach.talk == true) { WorkIcon(symbol: "bubble.left.and.text.bubble.right", tint: Hue.blue.tint, size: Ground.sign) }
                    row("Screens of the Macs", reach.screens == true) { WorkIcon(symbol: "display", tint: Hue.blue.tint, size: Ground.sign) }
                    row("Terminal", reach.terminals == true) { WorkIcon(symbol: "terminal", tint: Hue.gray.tint, size: Ground.sign) }
                    row("Simulators", reach.simulators) { WorkIcon(symbol: "iphone", tint: Hue.gray.tint, size: Ground.sign) }
                    row("Speaking instead of typing", reach.dictation) { WorkIcon(symbol: "mic", tint: Hue.red.tint, size: Ground.sign) }
                    row("App Store Connect", reach.appStore) { TechIcon(name: "appstore", symbol: "bag", size: Ground.sign) }
                    row("Google Search Console", reach.searchAccount) { WorkIcon(symbol: "magnifyingglass", tint: Hue.blue.tint, size: Ground.sign) }
                    row("Cloudflare", reach.cloudflare) { TechIcon(name: "cloudflare", symbol: "cloud", size: Ground.sign) }
                    row("CI runners", reach.ci) { TechIcon(name: "actions", symbol: "gearshape.2", size: Ground.sign) }
                } header: {
                    Text("What the app reaches through it")
                } footer: {
                    Text("Run `touchstone setup` on the computer to add what is missing.")
                }
            }
        }
        .font(.app(.body)).scrollContentBackground(.hidden).sheetGround().navigationTitle(Text(verbatim: control?.machines.first(where: \.isHere)?.name ?? "")).toolbarTitleDisplayMode(.inline)
    }

    private func row(_ title: LocalizedStringResource, _ isOn: Bool, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 12) {
            icon().saturation(isOn ? 1 : 0).opacity(isOn ? 1 : 0.5)
            Text(title).foregroundStyle(isOn ? theme.ink : theme.secondaryInk)
            Spacer(minLength: 8)
            Image(systemName: isOn ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(isOn ? Hue.green.words : theme.colors.tertiaryInk).accessibilityLabel(isOn ? Text("Turned on") : Text("Turned off"))
        }
        .accessibilityElement(children: .combine)
    }
}
