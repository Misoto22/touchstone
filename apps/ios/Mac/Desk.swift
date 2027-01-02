import MisotoTheme
import SwiftUI

/// The sidebar, and beside it the panes in rows and columns. Each pane is made once and only ever moved, so that what is typed in it and
/// how far it was read stay.
struct Desk: View {
    var tiles: Namespace.ID
    @Environment(AppModel.self) private var app
    @AppStorage(Sidebar.hidden) private var hidesSide = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Floor(tiles: tiles, hidesSide: hidesSide, phase: phase)
            .hearsPresses { place in
                let at = CGPoint(x: place.x - (hidesSide ? 0 : app.desk.side), y: place.y)
                guard let id = app.desk.frames(in: app.desk.size, front: app.side).first(where: { $0.value.contains(at) })?.key, app.side != Way(pane: id) else { return }
                app.side = Way(pane: id)
            }
            // Before the menu of AppKit, which closes the window with it. With one pane left, that is what it does.
            .hears { event in
                guard event.charactersIgnoringModifiers == "w", event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, app.can(.close) else { return false }
                app.press(.close)
                return true
            }
            .modifier(DeskKeeps())
    }
}

/// What follows from a change on the desk, apart from it, so that the desk is not looked at for it.
private struct DeskKeeps: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onAppear { app.desk.sights = { [weak app] in app.map { app in app.desk.open.compactMap { app.session(in: $0.way) }.map { app.reader(of: $0).sight } } ?? [] } }
            // Somebody goes to a part of the app that was closed.
            .onChange(of: app.side) { if app.side == .part { app.showPart() } }
            .onChange(of: app.tab) { app.showPart() }
            .onChange(of: app.paths[app.tab]) { if app.paths[app.tab]?.isEmpty == false { app.showPart() } }
            .background { ForEach(app.desk.open) { pane in Follows(way: pane.way) } }
            .background { Writes() }
    }

    /// On its own, since it is looked at for each point that a line is moved.
    private struct Writes: View {
        @Environment(AppModel.self) private var app
        var body: some View { Color.clear.onChange(of: app.keptDesk) { app.keepDesk() } }
    }

    /// The changes beside a session become those of the next one.
    private struct Follows: View {
        var way: Way
        @Environment(AppModel.self) private var app
        var body: some View { Color.clear.onChange(of: app.session(in: way)) { app.changesFollow(way, from: $0, to: $1) } }
    }
}

/// What is in a pane.
struct PanePage: View {
    var pane: Pane
    var tiles: Namespace.ID

    var body: some View {
        Group {
            if pane.id == 0 { PartPage(tiles: tiles) } else if let first = pane.pages.first { PathPage(pane: pane, first: first).id(first) } else { EmptyPane(way: pane.way) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Ground.paper)
        .environment(\.way, pane.way).environment(\.paneBars, pane.bars)
    }
}

/// The part of the app that is chosen in the sidebar. What is open in each is kept in the model.
private struct PartPage: View {
    var tiles: Namespace.ID
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.tab {
            case .projects: Tabbed(tab: .projects) { ProjectsPage(tiles: tiles) }
            case .sessions: Tabbed(tab: .sessions) { SessionsPage() }
            case .agents: Tabbed(tab: .agents) { AgentsPage() }
            case .ops: Tabbed(tab: .ops) { OpsPage() }
            case .machines: Tabbed(tab: .machines) { MachinesPage() }
            }
        }
        .id(app.tab)
    }
}

/// A page that was put into a pane, and what was opened from it.
private struct PathPage: View {
    var pane: Pane
    var first: Place

    var body: some View {
        NavigationStack(path: Binding { Array(pane.pages.dropFirst()) } set: { pane.pages = [first] + $0 }) {
            PlacePage(place: first).arrivesAsPage(isInFront: pane.pages.count < 2).modifier(SaysItsBar(place: first))
                .navigationDestination(for: Place.self) { PlacePage(place: $0).opensAsPage($0, isInFront: pane.pages.last == $0) }
        }
    }
}
