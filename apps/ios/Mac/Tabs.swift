import MisotoMotion
import MisotoTheme
import SwiftUI

/// The window: the sidebar, and the desk beside it.
struct Tabs: View {
    var tiles: Namespace.ID

    var body: some View {
        Desk(tiles: tiles)
        .ignoresSafeArea(edges: .top).background(Ground.paper).modifier(NamesDesk())
        // The buttons of the window stand in the middle of a bar, which it has for this one only.
        .toolbar { ToolbarItem(placement: .navigation) { SideSign() }.sharedBackgroundVisibility(.hidden) }.toolbar(removing: .title).toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

/// The window is called after the pane in front.
private struct NamesDesk: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let front = app.desk.pane(app.side.pane ?? 0)?.bars.front(at: app[app.side].last)
        content.modifier(NamesWindow(place: front?.place, name: front?.name ?? .none))
    }
}

/// Shows and hides the sidebar, beside the buttons of the window.
private struct SideSign: View {
    @AppStorage(Sidebar.hidden) private var hidesSide = false

    var body: some View {
        Button("Sidebar", systemImage: "sidebar.left") { hidesSide.toggle() }.buttonStyle(BarSign())
    }
}

extension View {
    /// The first page of a part says what the head of its pane holds, as those do that are opened from it.
    func tabWords() -> some View { modifier(SaysItsBar()) }

    /// The sidebar has all that the bar of the first page has on a phone.
    func homeBar() -> some View { self }
}
