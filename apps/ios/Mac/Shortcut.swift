import SwiftUI

/// Everything that a key does, once: for the menus of the bar, for the pages that hear it, and for the layer that shows all of them.
enum Shortcut: Hashable, Identifiable {
    case part(AppTab), search, last, next, previous
    case newSession, stop, changes, allow, unread, window
    case beside, go(PaneTree.Edge), push(PaneTree.Edge), whole, layouts, close, sidebar
    case files, save
    case back, find, readAgain, settings, keys

    var id: Self { self }

    struct Group: Identifiable {
        var title: LocalizedStringResource
        var all: [Shortcut]
        var id: String { title.key }
    }

    static let groups = [
        Group(title: "Go to", all: AppTab.allCases.map(Shortcut.part) + [.search, .last, .next, .previous]),
        Group(title: "Session", all: [.newSession, .stop, .changes, .files, .allow, .unread, .window]),
        Group(title: "Panes", all: [.beside] + PaneTree.Edge.allCases.map(Shortcut.go) + PaneTree.Edge.allCases.map(Shortcut.push) + [.whole, .layouts, .close, .sidebar]),
        Group(title: "On a page", all: [.back, .find, .save, .readAgain, .settings, .keys]),
    ]

    var name: LocalizedStringResource {
        switch self {
        case .part(let tab): tab.word
        case .search: "Search"
        case .last: "Session before this one"
        case .next: "Next session in the sidebar"
        case .previous: "Previous session in the sidebar"
        case .newSession: "New session"
        case .stop: "Stop the agent"
        case .changes: "Changes of this session"
        case .files: "Files of this session"
        case .save: "Save the file"
        case .allow: "Allow, or send the answer"
        case .unread: "Mark as unread"
        case .window: "Open in its own window"
        case .beside: "Put this page beside the others"
        case .go(.left): "To the pane on the left"
        case .go(.right): "To the pane on the right"
        case .go(.up): "To the pane above"
        case .go(.down): "To the pane below"
        case .push(.left): "Move this pane to the left"
        case .push(.right): "Move this pane to the right"
        case .push(.up): "Move this pane up"
        case .push(.down): "Move this pane down"
        case .whole: "Fill the window with this pane, and back"
        case .layouts: "Layouts"
        case .close: "Close this pane"
        case .sidebar: "Sidebar"
        case .back: "Back"
        case .find: "Find on this page"
        case .readAgain: "Read again"
        case .settings: "Settings…"
        case .keys: "Keyboard shortcuts"
        }
    }

    var key: KeyboardShortcut {
        switch self {
        case .part(let tab): .init(KeyEquivalent(Character("\((AppTab.allCases.firstIndex(of: tab) ?? 0) + 1)")))
        case .search: .init("k")
        case .last: .init(.tab, modifiers: .control)
        case .next: .init("}")
        case .previous: .init("{")
        case .newSession: .init("n")
        case .stop: .init(".")
        case .changes: .init("d", modifiers: [.command, .shift])
        case .files: .init("e", modifiers: [.command, .shift])
        case .save: .init("s")
        case .allow: .init(.return)
        case .unread: .init("u", modifiers: [.command, .shift])
        case .window: .init("o", modifiers: [.command, .shift])
        case .beside: .init(.rightArrow, modifiers: [.command, .control])
        case .go(let edge): .init(edge.key, modifiers: [.command, .option])
        case .push(let edge): .init(edge.key, modifiers: [.control, .option])
        case .whole: .init(.return, modifiers: [.control, .option])
        case .layouts: .init("l", modifiers: [.control, .option])
        case .close: .init("w")
        case .sidebar: .init("\\")
        case .back: .init("[")
        case .find: .init("f")
        case .readAgain: .init("r")
        case .settings: .init(",")
        case .keys: .init("/")
        }
    }

    /// As it stands on the keys, in the order of Apple. A bracket with Shift is another letter to macOS: written as the plain one, it
    /// would also be heard without Shift, which is the way back.
    var signs: [String] {
        let held: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        if let plain = ["{": "[", "}": "]"][key.key.character] { return ["⇧", "⌘", plain] }
        let last = switch key.key {
        case .tab: "⇥"
        case .return: "↩"
        case .leftArrow: "←"
        case .rightArrow: "→"
        case .upArrow: "↑"
        case .downArrow: "↓"
        default: key.key.character.uppercased()
        }
        return held.filter { key.modifiers.contains($0.0) }.map(\.1) + [last]
    }

    /// A button of the page that is open hears it, where there is one.
    var isOfPage: Bool { [.allow, .back, .find, .save, .readAgain].contains(self) }
    /// It is about the window with the sidebar, whichever is in front.
    var isOfMain: Bool { ![.stop, .changes, .files, .unread, .window, .last, .next, .previous].contains(self) }
}

extension AppModel {
    func can(_ shortcut: Shortcut) -> Bool {
        switch shortcut {
        case .stop, .changes, .files, .unread: session(in: front) != nil
        case .window: window == nil && session(in: front) != nil
        case .beside: side.pane.map { $0 == 0 ? !self[.part].isEmpty : self[side].count > 1 } ?? false
        case .go, .whole, .close: desk.isShared
        default: client != nil
        }
    }

    func press(_ shortcut: Shortcut) {
        // What lies over the page is about something else.
        if shortcut.isOfMain { (showsSettings, showsSearch, showsKeys) = (shortcut == .settings, shortcut == .search, shortcut == .keys) }
        let key = session(in: front)
        switch shortcut {
        case .part(let tab): show(tab)
        case .last: Walk.step(self)
        case .next: step(1)
        case .previous: step(-1)
        case .newSession: beginSession()
        case .stop: if let key { stop(key) }
        case .changes: if let key { withAnimation(Moves.room) { showChanges(of: key, from: front) } }
        case .files: if let key { withAnimation(Moves.room) { showFiles(of: .session(talk: key), from: front) } }
        case .unread: if let key, let talk = talks.value?.sessions.first(where: { $0.key == key }) { seenTalks.mark(unread: talk, isOpen: true) }
        case .window: if let key { open(apart: key) }
        case .beside:
            guard let place = self[side].last else { return }
            makeRoom()
            open(beside: place)
        case .go(let edge): step(to: edge)
        case .push(let edge):
            if !desk.isShared { makeRoom() }
            push(edge)
        case .whole: fillDesk()
        case .layouts: desk.choosesLayout = desk.choosesLayout == nil ? desk.shown(side) : nil
        case .close: close(side)
        case .sidebar: UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: Sidebar.hidden), forKey: Sidebar.hidden)
        case .search, .settings, .keys, .allow, .back, .find, .save, .readAgain: break
        }
    }

    /// Chosen again, a part goes back to its first page.
    func show(_ tab: AppTab) {
        side = .part
        if self.tab == tab { paths[tab] = [] } else { self.tab = tab }
    }

    func beginSession() { (tab, paths[.sessions], side, beginsSession) = (.sessions, [], .part, true) }

    /// The sessions of the sidebar, as they stand there.
    var latestTalks: [Talk] {
        let kept = UserDefaults.standard
        return Branches(self, choices: (kept.string(forKey: Branches.kept) ?? "").split(separator: "\n").map(String.init), order: kept.string(forKey: Branches.order).flatMap(TalkOrder.init) ?? .side).talks
    }

    private func step(_ by: Int) {
        let all = latestTalks.map(\.key)
        guard !all.isEmpty else { return }
        let at = session(in: front).flatMap(all.firstIndex)
        openToWrite(all[at.map { ($0 + by + all.count) % all.count } ?? (by > 0 ? 0 : all.count - 1)])
    }

    /// Who goes there with the keys wants to go on with them.
    fileprivate func openToWrite(_ key: TalkKey) {
        open(key)
        writesIn = front
    }

    private func stop(_ key: TalkKey) {
        guard talks.value?.sessions.first(where: { $0.key == key })?.isBusy == true || reader(of: key).isRunning else { return }
        Task {
            refused = await whyRefused { try await client?.perform(.halt(talk: key)) }
            await reader(of: key).read(client)
        }
    }
}

/// Through the sessions in the order in which they were looked at. That order is held for as long as Control is down, so that one
/// press leads to the session before this one and back, and more of them go further.
@MainActor
private enum Walk {
    private static var order: [TalkKey] = []
    private static var at = 0
    private static var monitor: Any?

    static func step(_ app: AppModel) {
        if monitor == nil {
            let open = app.session(in: app.front), all = (app.talks.value?.sessions ?? []).filter { $0.isArchived != true && $0.key != open }
            order = (open.map { [$0] } ?? []) + all.sorted { (app.seenTalks.seen($0.key) ?? .distantPast, $0.at) > (app.seenTalks.seen($1.key) ?? .distantPast, $1.at) }.prefix(8).map(\.key)
            at = open == nil ? -1 : 0
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                if !event.modifierFlags.contains(.control) { MainActor.assumeIsolated { end() } }
                return event
            }
        }
        guard !order.isEmpty else { return end() }
        at = (at + 1) % order.count
        app.openToWrite(order[at])
    }

    private static func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        (monitor, order) = (nil, [])
    }
}

extension View {
    /// The button that a page has for it. With several pages beside each other, only the one with the keys hears it.
    func pressed(by shortcut: Shortcut) -> some View { modifier(Pressed(shortcut: shortcut)) }

    /// The button that agrees.
    func answersToReturn() -> some View { pressed(by: .allow) }
}

private struct Pressed: ViewModifier {
    var shortcut: Shortcut
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let isOurs = way.pane == nil || way == app.side
        content.keyboardShortcut(isOurs ? shortcut.key : nil)
    }
}

/// The menus of the bar.
struct KeyCommands: Commands {
    var app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) { item(.settings) }
        CommandGroup(replacing: .newItem) {
            item(.newSession)
            item(.search)
        }
        CommandGroup(replacing: .sidebar) {
            items([.sidebar, .beside, .whole, .layouts])
            Divider()
            items(PaneTree.Edge.allCases.map(Shortcut.go))
            Divider()
            items(PaneTree.Edge.allCases.map(Shortcut.push))
        }
        CommandMenu("Go") {
            items(AppTab.allCases.map(Shortcut.part))
            Divider()
            items([.last, .next, .previous])
        }
        CommandMenu("Session") { items([.stop, .changes, .unread, .window]) }
        CommandGroup(replacing: .help) { item(.keys) }
    }

    private func items(_ all: [Shortcut]) -> some View { ForEach(all) { item($0) } }

    private func item(_ shortcut: Shortcut) -> some View { Item(shortcut: shortcut, app: app) }

    /// A view of its own, since only a view follows what can be done now.
    private struct Item: View {
        var shortcut: Shortcut
        var app: AppModel
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            Button {
                if shortcut.isOfMain, app.window != nil || NSApp.keyWindow == nil { openWindow(id: "main") }
                app.press(shortcut)
            } label: { Text(shortcut.name) }
                .keyboardShortcut(shortcut.key).disabled(!app.can(shortcut))
        }
    }
}

extension PaneTree.Edge { fileprivate var key: KeyEquivalent { switch self { case .left: .leftArrow; case .right: .rightArrow; case .up: .upArrow; case .down: .downArrow } } }
