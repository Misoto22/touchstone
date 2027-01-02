import MisotoComponents
import MisotoFoundation
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Where the service is. Nothing else is asked: Tailscale says who this is.
struct ConnectPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var address = ""
    @State private var trouble: Trouble?
    @State private var isAsking = false
    @State private var hasCopied = false
    @State private var isScanning = false
    @FocusState private var isTyping: Bool

    private static let command = "uv tool install touchstone-agent && touchstone setup"

    var body: some View {
        ScrollView {
            // Lower while the keyboard is there, which would hide the button.
            Cover(picture: .lighthouse, height: isTyping ? 130 : 280)
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("See what Touchstone is doing").font(.app(.title)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                }
                // Who comes with an address has done all this.
                if address.isEmpty, !isTyping {
                    RowSection("Get started") {
                        Link(destination: SystemSettings.tailscale) {
                            Row(title: Text("Tailscale on this device"), way: .on) { TechIcon(name: "tailscale", symbol: "point.3.filled.connected.trianglepath.dotted") } detail: { Text("Sign in with the account your computer uses") } end: {} under: {}
                        }
                        .buttonStyle(Pressable())
                        Row(title: Text("On your computer, run"), endsInControl: true) { WorkIcon(symbol: "terminal", tint: Hue.green.tint, size: Space.icon) } detail: { Text(verbatim: Self.command).font(.app(.footnote).monospaced()).textSelection(.enabled) } end: {
                            Button(hasCopied ? "Copied" : "Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc") {
                                Clipboard.put(Self.command)
                                hasCopied = true
                            }
                            .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small).contentTransition(.symbolEffect(.replace))
                        } under: {}
                        #if os(iOS)
                        if ScanPage.isPossible {
                            Button { isScanning = true } label: { Row(title: Text("Scan the code it shows"), way: .on) { scanIcon } detail: { Text("Opens the camera") } end: {} under: {} }.buttonStyle(Pressable())
                        } else {
                            Row(title: Text("Scan the code it shows")) { scanIcon } detail: { Text("With the Camera app, or type the address below") } end: {} under: {}
                        }
                        #endif
                    }
                }
                HStack(spacing: 4) {
                    TextField("Address", text: $address, prompt: Text(verbatim: "mac.tailnet.ts.net"))
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.app(.body))
                        .submitLabel(.go)
                        .focused($isTyping)
                        .onSubmit(connect)
                    if ScanPage.isPossible {
                        Button("Scan the code", systemImage: "qrcode.viewfinder") { isScanning = true }
                            .labelStyle(.iconOnly).font(.system(size: 20, weight: .medium)).frame(width: 44, height: 44).contentShape(.rect).buttonStyle(.plain).foregroundStyle(theme.accent)
                    }
                }
                .padding(.leading, 16).padding(.trailing, ScanPage.isPossible ? 6 : 16).frame(minHeight: 52)
                .card()
                if let trouble {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trouble.title).font(.app(.footnote, .semibold))
                        Text(trouble.advice)
                    }
                    .font(.app(.footnote))
                    .foregroundStyle(theme.colors.error)
                    .accessibilityElement(children: .combine)
                }
                Button(action: connect) {
                    Group { if isAsking { Text("Connecting…") } else { Text("Connect") } }
                        .font(.app(.headline)).foregroundStyle(theme.colors.onAccent).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.prominent)
                .disabled(ServerAddress.url(from: address) == nil || isAsking)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(edges: .top).passesUnderBar()
        .sheetGround()
        .animation(Moves.room, value: isTyping)
        // Who holds the phone in front of the code wants just that, unlike a link that came from somewhere.
        .fullScreenCover(isPresented: $isScanning) {
            ScanPage { found in
                address = found
                connect()
            }
        }
        .onChange(of: app.offered, initial: true) { if let offered = app.offered { address = offered } }
    }

    private var scanIcon: some View { WorkIcon(symbol: "qrcode.viewfinder", tint: Hue.amber.tint, size: Space.icon) }

    private func connect() {
        guard let server = ServerAddress.url(from: address), !isAsking else { return }
        isTyping = false
        isAsking = true
        trouble = nil
        Task {
            do { try await app.connect(to: server) } catch { trouble = Trouble(error) }
            isAsking = false
        }
    }
}
