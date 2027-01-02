import CoreImage.CIFilterBuiltins
import MisotoComponents
import MisotoTheme
import SwiftUI

/// The code for the phone, and who may look.
struct PhonePart: View {
    @Environment(Panel.self) private var panel
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let sharing = panel.sharing {
            if let code = Self.code(sharing.link) {
                HStack(spacing: 32) {
                    Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: 188, height: 188).padding(14).background(.white, in: .rect(cornerRadius: 20, style: .continuous))
                        .accessibilityLabel(Text("A code for the camera of your phone")).accessibilityHidden(false)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scan it with your phone").font(.system(size: 24, weight: .light)).foregroundStyle(theme.ink)
                        Text("Touchstone and Tailscale have to be on it, signed in with the account of this Mac.").font(.app(.callout)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Text(verbatim: sharing.address).font(.system(size: 12).monospaced()).foregroundStyle(theme.secondaryInk).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Copying(text: sharing.address)
                        }
                        .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }
                .padding(22).card()
            } else {
                SettingRow(title: sharing.problem.isEmpty ? Text("Not shared with your devices yet") : Text(verbatim: sharing.problem)) {
                    TechIcon(name: "tailscale", symbol: "point.3.filled.connected.trianglepath.dotted", size: 20)
                } detail: { Text("Only your own devices reach it, through Tailscale. Nothing is open to the internet.") } end: {
                    if sharing.problem.isEmpty { Doing(title: "Share", symbol: "iphone.radiowaves.left.and.right") { try await panel.repair("sharing") } }
                } under: {}
                .card()
            }
        }
        if let serve = panel.serve, serve.isInstalled {
            SettingGroup("Who and what") {
                Listing(title: "Logins that may look and act", symbol: "person.badge.key", hue: .blue, prompt: "name@example.com", items: serve.arguments["--allow"] ?? [], needsOne: true) { start(["--allow": $0]) }
                Listing(title: "Repositories shown, by owner or one by one", symbol: "square.stack.3d.up", hue: .green, prompt: "owner/*", items: serve.arguments["--actions"] ?? []) { start(["--actions": $0]) }
                Listing(title: "Several repositories as one project", symbol: "rectangle.3.group", hue: .amber, prompt: "name=owner/one,owner/two", items: serve.arguments["--project"] ?? []) { start(["--project": $0]) }
            }
        }
    }

    private func start(_ flags: [String: [String]]) { Task { panel.problem = await whyRefused { try await panel.start("serve", with: flags) } } }

    private static func code(_ text: String) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        (filter.message, filter.correctionLevel) = (Data(text.utf8), "M")
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
