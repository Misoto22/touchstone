import MisotoComponents
import MisotoTheme
import SwiftUI

/// In the settings: whether the computer stays there when nobody is at it.
struct LastingRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Nil where the service is older than this.
        if let lasting = app.lasting.value {
            let isWhole = lasting.missing == 0
            NavigationLink { LastingPage() } label: {
                LabeledContent {
                    Image(systemName: isWhole ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle((isWhole ? Hue.green : .amber).words)
                        .accessibilityLabel(isWhole ? Text("All set") : Text("\(lasting.missing) missing"))
                } label: { SettingLabel("Always reachable", "bolt.horizontal.circle", .blue) }
            }
        }
    }
}

/// Each thing that it takes, and what puts it right.
private struct LastingPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Form {
            Section {
                ForEach(app.lasting.value?.conditions ?? []) { ConditionRow(condition: $0) }
            } footer: {
                Text("`touchstone setup` on the computer goes through all of this and puts it right.")
            }
        }
        .font(.app(.body)).scrollContentBackground(.hidden).sheetGround().navigationTitle("Always reachable").toolbarTitleDisplayMode(.inline)
        .refreshable { await app.readLasting() }
    }
}

private struct ConditionRow: View {
    var condition: LastingCondition
    @State private var hasCopied = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            condition.icon
            VStack(alignment: .leading, spacing: 2) {
                Text(condition.title).foregroundStyle(theme.ink)
                if let detail = condition.detail { Text(detail).font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                if !condition.command.isEmpty { Text(verbatim: condition.command).font(.footnote.monospaced()).foregroundStyle(theme.secondaryInk).textSelection(.enabled) }
            }
            Spacer(minLength: 8)
            if condition.command.isEmpty {
                Image(systemName: condition.sign.0).foregroundStyle(condition.sign.1.words).accessibilityLabel(Text(condition.sign.2))
            } else {
                Button("Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc") {
                    Clipboard.put(condition.command)
                    hasCopied = true
                }
                .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small).contentTransition(.symbolEffect(.replace))
            }
        }
        .padding(.vertical, 2)
    }
}

/// How each of them is shown, here and in the settings on the Mac itself.
extension LastingCondition {
    @ViewBuilder @MainActor var icon: some View {
        switch name {
        case "tailscale": TechIcon(name: "tailscale", symbol: "point.3.filled.connected.trianglepath.dotted", size: Ground.sign)
        case "docker": TechIcon(name: "docker", symbol: "shippingbox", size: Ground.sign)
        case "awake": WorkIcon(symbol: "powerplug", tint: Hue.amber.tint, size: Ground.sign)
        case "agents": WorkIcon(symbol: "sparkles", tint: Hue.blue.tint, size: Ground.sign)
        case "restart": WorkIcon(symbol: "lock.rotation", tint: Hue.gray.tint, size: Ground.sign)
        default: WorkIcon(symbol: "arrow.clockwise", tint: Hue.green.tint, size: Ground.sign)
        }
    }

    var title: LocalizedStringResource {
        switch name {
        case "service": "Touchstone starts by itself"
        case "awake": "Stays awake while plugged in"
        case "tailscale": "Tailscale is connected"
        case "docker": "Docker starts by itself"
        case "agents": "Agents start by themselves"
        case "restart": "After a restart"
        default: "\(name)"
        }
    }

    var detail: LocalizedStringResource? {
        guard name == "restart" else { return nil }
        return state == "ok" ? "All comes back by itself" : state == "person" ? "FileVault needs your password at the Mac first" : "Waits until somebody signs in"
    }

    var sign: (String, Hue, LocalizedStringResource) {
        switch state {
        case "ok": ("checkmark.circle.fill", .green, "All set")
        case "person": ("hand.raised.fill", .amber, "Needs you")
        default: ("exclamationmark.triangle.fill", .amber, "Missing")
        }
    }
}
