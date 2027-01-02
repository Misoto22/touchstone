import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A page's content once it was read, and until then why it is not there.
struct LoadedContent<Value: Sendable, Content: View>: View {
    var loaded: Loaded<Value>
    @ViewBuilder var content: (Value, Date) -> Content

    var body: some View {
        if let value = loaded.value {
            if let trouble = loaded.trouble { OldNote(trouble: trouble, at: loaded.at) }
            content(value, loaded.at)
        } else { Pending(trouble: loaded.trouble, minHeight: 240) }
    }
}

/// What stands where something will be: that it is on its way, after a while that it takes long, or why it does not come.
struct Pending: View {
    var trouble: Trouble?
    var minHeight: CGFloat = 160
    @State private var isSlow = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let trouble { TroubleNote(trouble: trouble).frame(maxWidth: .infinity, minHeight: minHeight) } else {
            VStack(spacing: 14) {
                Spinner()
                if isSlow { Text("This takes longer than usual").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { withAnimation(Moves.news) { isSlow = true } }
            }
        }
    }
}

/// How many there are, at the end of a line that leads to them.
struct Count: View {
    /// Nil until it was read.
    var number: Int?
    var trouble: Trouble?

    var body: some View {
        if let number { if number > 0 { Text(number, format: .number) } } else if trouble != nil {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(Hue.amber.words).accessibilityLabel(Text("Could not be read"))
        } else { Awaited(width: 22) }
    }
}

/// What is shown is from before.
private struct OldNote: View {
    var trouble: Trouble
    var at: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: trouble == .Offline ? "wifi.slash" : "moon.zzz.fill").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(trouble.title).font(.app(.footnote, .semibold))
                Text("This is from \(moment(at, at: .now)).")
            }
        }
        .font(.app(.footnote))
        .foregroundStyle(Hue.amber.words)
        .padding(.horizontal, Space.margin).padding(.vertical, Space.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Hue.amber.tint.soft, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct TroubleNote: View {
    var trouble: Trouble
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if trouble.isConnection { LostNote(trouble: trouble) } else {
            EmptyScene {
                Label { Text(trouble.title) } icon: { Image(systemName: trouble.symbol) }
            } words: {
                Text(trouble.advice)
            }
            .foregroundStyle(theme.ink)
        }
    }
}

/// The computer cannot be reached: how far one gets, and what may help there.
private struct LostNote: View {
    var trouble: Trouble
    @State private var hasTailscale = true
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.misotoTheme) private var theme

    /// Another program on the same computer is asked without a network.
    private var isHere: Bool { ["127.0.0.1", "localhost"].contains(app.client?.server.host()) }
    private var lacksTailscale: Bool { trouble == .Away && !hasTailscale && !isHere }

    var body: some View {
        VStack(spacing: 28) {
            LinkPath(stops: stops)
            VStack(spacing: 6) {
                Text(lacksTailscale ? "Tailscale is off on this device" : trouble.title).font(.app(.headline)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                Text(lacksTailscale ? "Turn it on, and this loads by itself." : trouble.advice).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center).contentTransition(.opacity)
            HStack(spacing: Space.gap) {
                if lacksTailscale, let url = URL(string: "tailscale://") {
                    Button("Open Tailscale", systemImage: "arrow.up.forward.app") { openURL(url) }.buttonStyle(.prominent)
                } else if trouble == .Away {
                    StartsComputer()
                    Act("Try again", symbol: "arrow.clockwise") { await app.lookAgain() }.buttonStyle(.prominent)
                }
            }
            .font(.app(.callout, .medium)).buttonBorderShape(.capsule)
        }
        .frame(maxWidth: 380).frame(maxWidth: .infinity).padding(.vertical, 56)
        .animation(Moves.news, value: hasTailscale).animation(Moves.news, value: trouble)
        .task {
            while !Task.isCancelled {
                hasTailscale = Tailnet.isOn
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var stops: [LinkPath.Stop] {
        let isOffline = trouble == .Offline
        let here = LinkPath.Stop(name: Text("This device"), symbol: Ground.device, state: isOffline && !isHere ? .lost : .well)
        let computer = LinkPath.Stop(name: Text("Your computer"), symbol: "desktopcomputer", state: isOffline || lacksTailscale ? .unknown : .lost)
        if isHere { return [here, computer] }
        return [here, .init(name: Text(verbatim: "Tailscale"), symbol: "point.3.connected.trianglepath.dotted", state: isOffline ? .unknown : hasTailscale ? .well : .lost), computer]
    }
}
