import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A finger that rests on the bar of tabs.
struct Hold: Equatable {
    var tab: AppTab
    /// Where it is, in the window.
    var finger: CGPoint
    /// It has left the glass. The menu stays until something is chosen.
    var isOver = false
    /// The middle of the tab, and the upper edge of the bar.
    var root: CGPoint
}

/// Listens on the system's own bar, which has no menus by itself.
struct TabHold: UIViewRepresentable {
    @Binding var hold: Hold?

    func makeUIView(context: Context) -> Finder { Finder { context.coordinator.listen(on: $0) } }
    func updateUIView(_: Finder, context: Context) { context.coordinator.hold = $hold }
    func makeCoordinator() -> Coordinator { Coordinator(hold: $hold) }

    /// Finds the bar once there is a window.
    final class Finder: UIView {
        private let found: (UITabBar) -> Void

        init(found: @escaping (UITabBar) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            // The bar is put in after this view.
            DispatchQueue.main.async { [weak self] in if let bar = Self.bar(in: window) { self?.found(bar) } }
        }

        private static func bar(in view: UIView) -> UITabBar? { (view as? UITabBar) ?? view.subviews.lazy.compactMap { bar(in: $0) }.first }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var hold: Binding<Hold?>
        private let feel = UIImpactFeedbackGenerator(style: .medium)

        init(hold: Binding<Hold?>) { self.hold = hold }

        func listen(on bar: UITabBar) {
            guard !(bar.gestureRecognizers ?? []).contains(where: { $0.name == "hold" }) else { return }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
            (press.name, press.delegate, press.minimumPressDuration) = ("hold", self, 0.4)
            bar.addGestureRecognizer(press)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            guard let bar = press.view as? UITabBar else { return }
            let finger = press.location(in: nil)
            switch press.state {
            case .began:
                // The glass stands in from the sides of the bar.
                let inset: CGFloat = 21, width = (bar.bounds.width - inset * 2) / CGFloat(AppTab.allCases.count)
                let at = min(max(Int((press.location(in: bar).x - inset) / width), 0), AppTab.allCases.count - 1)
                let root = bar.convert(CGPoint(x: inset + width * (CGFloat(at) + 0.5), y: 0), to: nil)
                feel.impactOccurred()
                hold.wrappedValue = Hold(tab: AppTab.allCases[at], finger: finger, root: root)
            case .changed: hold.wrappedValue?.finger = finger
            case .ended, .cancelled, .failed: hold.wrappedValue?.isOver = true
            default: break
            }
        }
    }
}

/// What is used most behind a tab, over the tab. A finger can go on to it without leaving the glass.
struct TabMenu: View {
    var hold: Hold
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var frames: [String: CGRect] = [:]
    @State private var isShown = false
    @Environment(\.misotoTheme) private var theme

    private static let width: CGFloat = 272

    var body: some View {
        GeometryReader { room in
            let space = room.frame(in: .global), entries = entries
            let left = min(max(hold.root.x - space.minX - Self.width / 2, 12), max(room.size.width - Self.width - 12, 12))
            ZStack(alignment: .bottomLeading) {
                Color.black.opacity(0.08).ignoresSafeArea().contentShape(.rect).onTapGesture(perform: close).accessibilityLabel(Text("Close")).accessibilityAddTraits(.isButton)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        if entry.isApart { Divider().padding(.horizontal, 14).padding(.vertical, 4) }
                        Button { choose(entry) } label: { line(entry) }.buttonStyle(Pressable())
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[entry.id] = $0 }
                    }
                }
                .padding(.vertical, 8).frame(width: Self.width)
                .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
                .scaleEffect(isShown ? 1 : 0.5, anchor: UnitPoint(x: (hold.root.x - space.minX - left) / Self.width, y: 1)).opacity(isShown ? 1 : 0)
                .offset(x: left, y: -(space.maxY - hold.root.y) - 10)
                .accessibilityElement(children: .contain).accessibilityIdentifier("tab menu")
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(Moves.room) { isShown = true } }
        .onChange(of: hold.isOver) { if let entry = entries.first(where: { $0.id == under }) { choose(entry) } }
        .sensoryFeedback(.selection, trigger: under)
        .task { if hold.tab == .sessions, app.talks.value == nil { await app.readTalks() } }
    }

    /// The entry that the finger has come to.
    private var under: String? { frames.first { $0.value.contains(hold.finger) }?.key }

    private func choose(_ entry: Entry) {
        close()
        entry.act()
    }

    private func line(_ entry: Entry) -> some View {
        HStack(spacing: 12) {
            entry.mark.frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                entry.title.font(.app(.callout, .medium, most: 1.4)).foregroundStyle(theme.ink).lineLimit(1)
                entry.detail?.font(.app(.footnote, most: 1.4)).foregroundStyle(theme.secondaryInk).lineLimit(1)
            }
            Spacer(minLength: 4)
            if entry.isBusy { Spinner(size: 18) } else if entry.isNew { NewDot() }
        }
        .padding(.horizontal, 14).frame(minHeight: 50).contentShape(.rect)
        .background { if entry.id == under { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.ink.opacity(0.08)).padding(.horizontal, 6) } }
    }

    struct Entry: Identifiable {
        var id: String
        var title: Text
        var detail: Text?
        var mark: AnyView
        var isBusy = false
        var isNew = false
        /// A line stands over it.
        var isApart = false
        var act: () -> Void
    }

    private func go(_ tab: AppTab, _ place: Place) {
        app.tab = tab
        app.paths[tab] = [place]
    }

    private func plain(_ id: String, _ title: LocalizedStringResource, _ symbol: String, _ hue: Hue = .gray, isApart: Bool = false, act: @escaping () -> Void) -> Entry {
        Entry(id: id, title: Text(title), mark: AnyView(WorkIcon(symbol: symbol, tint: hue.tint, size: 30)), isApart: isApart, act: act)
    }

    private var entries: [Entry] {
        switch hold.tab {
        case .projects:
            (app.projects.value ?? []).sorted { ($0.isBusy ? 1 : 0, $0.isMain ? 1 : 0) > ($1.isBusy ? 1 : 0, $1.isMain ? 1 : 0) }.prefix(4).map { project in
                Entry(id: project.name, title: Text(verbatim: project.name), mark: AnyView(TalkTile(name: project.name, size: 30)), isBusy: project.isBusy) { go(.projects, .project(project.name)) }
            } + [plain("search", "Search", "magnifyingglass", isApart: true) { go(.projects, .search) }]
        case .sessions:
            (app.talks.value?.sessions ?? []).filter { $0.isArchived != true }.sorted { ($0.isBusy ? 1 : 0, $0.updated) > ($1.isBusy ? 1 : 0, $1.updated) }.prefix(4).map { talk in
                Entry(id: "\(talk.key)", title: Text(verbatim: talk.name), detail: Text(verbatim: talk.project), mark: AnyView(TalkTile(name: talk.project, size: 30)), isBusy: talk.isBusy, isNew: app.seenTalks.isNew(talk)) { go(.sessions, .session(talk.key)) }
            } + [
                plain("new", "New session", "plus", .blue, isApart: true) {
                    app.tab = .sessions
                    app.paths[.sessions] = []
                    app.beginsSession = true
                }
            ]
        case .agents:
            (app.runs.value ?? []).filter(\.run.isRunning).prefix(3).map { each in
                Entry(id: each.id, title: each.run.title.isEmpty ? AgentLook(each.run.loop).title : Text(verbatim: each.run.title), detail: Text(verbatim: each.project), mark: AnyView(AgentIcon(name: each.run.loop, size: 30)), isBusy: true) { go(.agents, .run(each.id)) }
            } + [
                plain("task", "New task", "square.and.pencil", .blue, isApart: true) { app.draft = Draft(kind: .task) },
                plain("run", "Run an agent", "play", .green) { app.draft = Draft(kind: .run) },
                plain("models", "Models", "cpu") { go(.agents, .models) },
                plain("history", "History", "clock.arrow.circlepath") { go(.agents, .history) },
            ]
        case .ops:
            [
                plain("deployments", "Deployments", "globe", .blue) { go(.ops, .deployments) },
                plain("releases", "App releases", "bag", .blue) { go(.ops, .releases) },
                plain("websites", "SEO, AEO, GEO", "text.magnifyingglass", .blue) { go(.ops, .websites) },
                plain("ci", "CI", "gearshape.2") { go(.ops, .runners) },
            ] + (app.cloudflare.value?.isOn == true ? [Entry(id: "cloudflare", title: Text("Cloudflare"), mark: AnyView(TechIcon(name: "cloudflare", symbol: "cloud", size: 30))) { go(.ops, .cloudflare) }] : [])
        case .machines:
            (app.control.value?.machines ?? []).prefix(5).map { machine in
                Entry(id: machine.id, title: Text(verbatim: machine.name), mark: AnyView(MachineIcon(machine: machine, size: 30))) { go(.machines, .machine(machine.id)) }
            } + [plain("simulators", "Simulators", "iphone", isApart: true) { go(.machines, .simulators) }, plain("build", "Build an app", "hammer", .blue) { app.draft = Draft(kind: .build) }]
        }
    }
}

/// Opens the menu of a tab where a finger rests on it.
struct TabMenus: ViewModifier {
    @State private var hold: Hold?

    func body(content: Content) -> some View {
        content
            .background { TabHold(hold: $hold) }
            .overlay { if let hold { TabMenu(hold: hold) { self.hold = nil } } }
            .animation(Moves.choice, value: hold?.tab)
    }
}
