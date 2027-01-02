import MisotoFoundation
import MisotoTheme
import SwiftUI

@main
struct TouchstoneApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var app: AppModel
    @State private var panel: Panel

    init() {
        // It begins where it always does. After a crash macOS would ask about windows before it shows one.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        #if DEBUG
            let app = Fixture.launched() ?? AppModel()
            let panel = Fixture.panel() ?? Panel()
        #else
            let app = AppModel(), panel = Panel()
        #endif
        app.restoreDesk()
        app.notices.start()
        (_app, _panel) = (State(initialValue: app), State(initialValue: panel))
    }

    var body: some Scene {
        Window("Touchstone", id: "main") {
            FirstPage().modifier(Layers()).modifier(ThisMac()).modifier(ApartPlace())
                #if DEBUG
                    .staysInside()
                #endif
                .environment(app).environment(panel).misotoTheme(.touchstone).frame(minWidth: 640, minHeight: 480)
                .onAppear { delegate.app = app }
                .onOpenURL { url in
                    if let project = ProjectLink.project(url) { app.open(project) }
                    if let address = ComputerLink.address(url) { app.offered = address }
                }
        }
        .defaultSize(width: 1180, height: 820).restorationBehavior(.disabled)
        .commands { KeyCommands(app: app) }

        MenuBarExtra { MenuBar().environment(app).environment(panel).misotoTheme(.touchstone) } label: {
            MenuMark(isWell: panel.isAnswering && panel.missing.isEmpty)
                .task {
                    await panel.read()
                    while !Task.isCancelled {
                        await panel.knock()
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
        }
        .menuBarExtraStyle(.window)

        #if DEBUG
            // What hangs from the menu bar, where a picture can be taken of it.
            Window("Menu bar", id: "menubar") { MenuBar().staysInside().environment(app).environment(panel).misotoTheme(.touchstone) }
                .windowResizability(.contentSize).windowStyle(.hiddenTitleBar).restorationBehavior(.disabled).commandsRemoved()
                .defaultLaunchBehavior(CommandLine.arguments.contains("-menubar") ? .presented : .suppressed)
        #endif

        // A session that somebody wants beside everything else, on another screen for instance.
        WindowGroup(for: TalkKey.self) { $key in
            if let key { ApartPage(key: key)
                #if DEBUG
                    .staysInside()
                #endif
                .environment(app).environment(panel).formStyle(.grouped).manners().misotoTheme(.touchstone).frame(minWidth: 460, minHeight: 420) }
        }
        .defaultSize(width: 760, height: 820).restorationBehavior(.disabled).commandsRemoved()

        WindowGroup(for: Remote.self) { $remote in
            if let remote { RemotePage(remote: remote).modifier(RemoteWindow(remote: remote))
                #if DEBUG
                    .staysInside()
                #endif
                .environment(app).frame(minWidth: 560, minHeight: 360) }
        }
        .defaultSize(width: 1280, height: 830)
        .restorationBehavior(.disabled)
    }
}

/// As dark as what it shows, and called after the machine.
private struct RemoteWindow: ViewModifier {
    var remote: Remote
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let (id, what) = switch remote { case .screen(let machine): (machine, Text("Screen")); case .terminal(let machine): (machine, Text("Terminal")) }
        content.navigationTitle(Text("\(Text(verbatim: app.control.value?.machines.first { $0.id == id }?.name ?? id)) / \(what)"))
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar).background(Color.black.ignoresSafeArea()).preferredColorScheme(.dark)
    }
}

/// A Mac on which the service runs needs nobody to type its address.
private struct ThisMac: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel

    func body(content: Content) -> some View {
        content.task(id: app.client == nil) {
            // It may be installed while this page is open.
            while app.client == nil, panel.sharing == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await panel.read()
            }
        }
        .task(id: panel.sharing?.address) {
            guard app.client == nil, let address = panel.sharing?.address, let server = ServerAddress.url(from: address) else { return }
            try? await app.connect(to: server)
        }
    }
}

/// What AppKit tells only its delegate.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?
    private var signs: [Task<Void, Never>] = []

    func applicationDidFinishLaunching(_: Notification) {
        Pinned.followsScrolling()
        #if DEBUG
            if let count = UserDefaults.standard.string(forKey: "types").flatMap(Int.init) { TypingMeter.begin(count) }
        #endif
        // A Mac that is left alone locks itself, and the app with it.
        signs = [
            Task { [weak self] in
                for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.screenIsLocked")).map({ _ in () }) { self?.app?.lock.change(to: .background) }
            },
            Task { [weak self] in
                for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.screenIsUnlocked")).map({ _ in () }) { self?.app?.lock.change(to: .active) }
            },
        ]
    }

    func applicationDidBecomeActive(_: Notification) { app?.notices.clear() }
    func applicationWillTerminate(_: Notification) { app?.keep() }
}
