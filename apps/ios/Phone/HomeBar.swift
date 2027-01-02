import SwiftUI

/// The bar of the first page: looking for something, beginning something, and the settings.
struct HomeBar: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { app.showsUsage = true } label: { UsageRing(share: app.tightest?.window.used, size: 20) }.accessibilityLabel(Text("Usage")) }
            BarItem { NavigationLink(value: Place.search) { Label("Search", systemImage: "magnifyingglass") } }
            BarItem { NewButton() }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            BarItem { Button("Settings", systemImage: "gearshape") { app.showsSettings = true } }
        }
        .modifier(SettingsPlace())
        .choosing($app.showsUsage) {
            UsageGlance { way in
                app.showsUsage = false
                switch way {
                case .figures: (app.tab, app.paths[.agents]) = (.agents, [.usage])
                case .providers: app.showsSettings = true
                }
            }
        }
        .follows(.providers)
    }
}
