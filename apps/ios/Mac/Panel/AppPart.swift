import MisotoComponents
import MisotoTheme
import SwiftUI

/// The window itself: how it looks, what it tells, and when it is there.
struct AppPart: View {
    @Environment(AppModel.self) private var app
    @State private var look = Look.chosen
    @State private var opensAtLogin = ThisSystem.opensAtLogin
    @State private var wanted: Set<News.Kind> = []
    @State private var problem: String?
    @State private var asksToLeave = false
    @AppStorage(Notices.isOnKey) private var notifies = false
    @AppStorage(Lock.isOnKey) private var locks = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingGroup("Looks") {
            Choosing(title: "Appearance", symbol: "circle.lefthalf.filled", hue: .gray, choices: Look.Mode.allCases.map { ($0, $0.title) }, selection: $look.mode)
            Choosing(title: "Font", symbol: "character.cursor.ibeam", hue: .blue, choices: Look.Face.allCases.map { ($0, $0.title) }, selection: $look.face)
            Choosing(title: "Text size", symbol: "plus.magnifyingglass", hue: .green, choices: [(.small, "Small"), (.usual, "Usual"), (.large, "Large"), (.larger, "Larger")], selection: $look.size)
            SettingRow(title: Text("Language")) { SettingSign("globe") } detail: {} end: {
                Button("Open Settings", systemImage: "arrow.up.forward") { if let url = SystemSettings.app { openURL(url) } }.buttonStyle(.quiet).font(.system(size: 12))
            } under: {}
        }
        .onChange(of: look) { look.choose() }
        SettingGroup("On this Mac") {
            Switching(title: "Open at login", detail: "It waits in the menu bar", symbol: "power", hue: .green, isOn: Binding { opensAtLogin } set: { atLogin($0) })
            if let means = Lock.means { Switching(title: "Ask for \(means.name)", symbol: means.symbol, hue: .green, isOn: Binding { locks } set: { on in Task { await app.lock.turn(on) } }) }
            Switching(title: "Notifications", symbol: "bell.badge", hue: .red, isOn: Binding { notifies } set: { notify($0) })
        }
        if notifies {
            SettingGroup("Tell me about") {
                ForEach(News.Kind.allCases, id: \.self) { kind in
                    Switching(title: kind.title, symbol: kind.symbol, hue: kind.hue, isOn: Binding { wanted.contains(kind) } set: { isWanted in
                        app.notices.tell(kind, isWanted)
                        if isWanted { wanted.insert(kind) } else { wanted.remove(kind) }
                    })
                }
            }
        }
        SettingGroup("About") {
            SettingRow(title: Text("Version")) { SettingSign("info.circle") } detail: {} end: { Text(verbatim: About.version).font(.system(size: 13)) } under: {}
            SettingRow(title: Text("Source code")) { TechIcon(name: "github", symbol: "chevron.left.forwardslash.chevron.right", size: 20) } detail: {} end: {
                Link(destination: URL(string: "https://github.com/Misoto22/touchstone")!) { Label("Open", systemImage: "arrow.up.forward") }.buttonStyle(.quiet).font(.system(size: 12))
            } under: {}
            if let server = app.client?.server.host() {
                SettingRow(title: Text("Connected")) { SettingSign("network") } detail: { Text(verbatim: server) } end: {
                    Button("Disconnect", role: .destructive) { asksToLeave = true }.buttonStyle(.quiet).font(.system(size: 12))
                        .confirms(Text("Disconnect from this computer?"), isPresented: $asksToLeave, note: Text("What this app keeps is deleted. The computer goes on.")) { Button("Disconnect", role: .destructive) { app.disconnect() } }
                } under: {}
            }
        }
        .refusal($problem)
        .onAppear { wanted = Set(News.Kind.allCases.filter(app.notices.tells)) }
    }

    private func atLogin(_ on: Bool) {
        do { try ThisSystem.openAtLogin(on) } catch { problem = error.localizedDescription }
        opensAtLogin = ThisSystem.opensAtLogin
    }

    private func notify(_ on: Bool) {
        guard on else { return app.notices.turnOff() }
        Task { if await !app.notices.turnOn() { problem = String(localized: "Allow notifications of Touchstone in System Settings first.") } }
    }
}
