import MisotoMotion
import MisotoTheme
import SwiftUI

@main
struct TouchstoneApp: App {
    @UIApplicationDelegateAdaptor private var ways: Ways
    @State private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        let app = Fixture.launched() ?? AppModel()
        #else
        let app = AppModel()
        #endif
        // The blades of `Spinner` stand in its place.
        UIRefreshControl.appearance().tintColor = .clear
        // Before the app has started, or a tap on a notification that starts it is lost.
        app.notices.start()
        _app = State(initialValue: app)
    }

    var body: some Scene {
        WindowGroup {
            FirstPage()
            #if DEBUG
                .staysInside()
            #endif
            .environment(app)
            .misotoTheme(.touchstone)
            .onOpenURL { url in
                if let project = ProjectLink.project(url) { app.open(project) }
                // Anybody can make such a code, so the address is only filled in.
                if let address = ComputerLink.address(url) { app.offered = address }
            }
        }
        .onChange(of: phase, initial: true) {
            app.lock.change(to: phase)
            if phase == .active {
                Look.colour()
                app.notices.clear()
            }
            guard phase == .background, app.client != nil else { return }
            app.keep()
            Notices.schedule()
        }
        .backgroundTask(.appRefresh(Notices.refreshTask)) {
            await Notices.schedule()
            await app.lookFromBackground()
        }
    }
}
