import MisotoTheme
import SwiftUI

/// Where else a session can be opened.
struct OpenApart: View {
    var talk: Talk
    /// It is open where this is asked.
    var isOpen = false
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    var body: some View {
        if way.pane != nil {
            Section {
                if !isOpen { Button("Open beside", systemImage: "rectangle.split.2x1") { app.makeRoom(); app.open(beside: .session(talk.key)) } }
                window
            }
        } else {
            Section { Button("Put into the main window", systemImage: "rectangle.split.2x1") { app.comeBack(talk.key) } }
        }
    }

    private var window: some View { Button("Open in its own window", systemImage: "macwindow.badge.plus") { app.open(apart: talk.key) } }
}

/// Opens the window that is asked for, or brings it to the front.
struct ApartPlace: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.appearsActive) private var isActive

    func body(content: Content) -> some View {
        content
            .onChange(of: app.apart, initial: true) {
                guard let key = app.apart else { return }
                app.apart = nil
                openWindow(value: key)
            }
            .onChange(of: isActive) { if isActive { app.window = nil } }
            .onChange(of: app.desk.returning) { if app.desk.returning != nil { openWindow(id: "main") } }
    }
}

/// A session with the whole of a window, and what is opened from it.
struct ApartPage: View {
    var key: TalkKey
    @State private var name = PageName()
    @Environment(AppModel.self) private var app
    @Environment(\.appearsActive) private var isActive
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        NavigationStack(path: Binding { Array((app.own[key] ?? []).dropFirst()) } set: { app.own[key] = [.session(key)] + $0 }) {
            SessionPlace(key: key).environment(\.pageName, name).modifier(NamesWindow(place: .session(key), name: name))
                .toolbar(removing: .title).toolbar {
                    ToolbarItem(placement: .navigation) { BarTitle(place: .session(key), name: name) }.sharedBackgroundVisibility(.hidden)
                    // Keeps the name apart from the buttons at the end.
                    SwiftUI::ToolbarSpacer(.flexible)
                }
                .navigationDestination(for: Place.self) { PlacePage(place: $0).opensAsPage($0, isInFront: app.own[key]?.last == $0) }
        }
        .environment(\.way, .window(key)).background(Ground.paper)
        .background { LandsWhereLetGo(desk: app.desk) }
        // With all that was opened from it, where it comes from a pane.
        .onAppear { if app.own[key]?.first != .session(key) { app.own[key] = [.session(key)] } }
        .onChange(of: app.desk.returning) {
            guard app.desk.returning == key else { return }
            app.desk.returning = nil
            dismissWindow(value: key)
        }
        .onDisappear {
            app.own[key] = nil
            if app.window == key { app.window = nil }
        }
        .onChange(of: isActive, initial: true) { if isActive { app.window = key } else if app.window == key { app.window = nil } }
    }
}

/// A window that came out of the hand opens under it.
private struct LandsWhereLetGo: NSViewRepresentable {
    var desk: Panes

    func makeNSView(context _: Context) -> Place { Place() }
    func updateNSView(_ view: Place, context _: Context) { view.desk = desk }

    final class Place: NSView {
        weak var desk: Panes?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let place = desk?.opensAt else { return }
            desk?.opensAt = nil
            // After SwiftUI has put it where it likes.
            DispatchQueue.main.async { window.setFrameTopLeftPoint(NSPoint(x: place.x - 120, y: place.y + 26)) }
        }
    }
}
