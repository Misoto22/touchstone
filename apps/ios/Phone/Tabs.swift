import SwiftUI

/// The five parts of the app, in the bar at its foot.
struct Tabs: View {
    var tiles: Namespace.ID
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("Projects", systemImage: "square.stack.3d.up", value: AppTab.projects) { Tabbed(tab: .projects, tiles: tiles) { ProjectsPage(tiles: tiles) } }
            Tab("Sessions", systemImage: "bubble.left.and.bubble.right", value: AppTab.sessions) { Tabbed(tab: .sessions) { SessionsPage() } }
            Tab("Agents", systemImage: "sparkles", value: AppTab.agents) { Tabbed(tab: .agents) { AgentsPage() } }
            Tab("Ops", systemImage: "waveform.path.ecg", value: AppTab.ops) { Tabbed(tab: .ops) { OpsPage() } }
            Tab("Machines", systemImage: "desktopcomputer", value: AppTab.machines) { Tabbed(tab: .machines) { MachinesPage() } }
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(TabMenus())
    }
}
