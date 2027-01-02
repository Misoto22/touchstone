import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One simulator, as if it were in the hand: its screen, its buttons, its apps, and what to put on it.
struct SimulatorPage: View {
    var udid: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var asks: Ask?
    @State private var showsApps = false
    @State private var isWhole = ProcessInfo.processInfo.arguments.contains("-whole")

    private enum Ask: String, Identifiable {
        case erase, remove
        var id: Self { self }
    }

    var body: some View {
        let simulator = app.control.value?.simulators.first { $0.udid == udid }
        SidePages(
            selection: $showsApps,
            choices: [.init(value: false, name: "Screen", symbol: simulator?.kind.symbol ?? "iphone.gen3")] + (simulator?.isOn == true ? [.init(value: true, name: "Apps", symbol: "square.grid.2x2")] : []),
            refresh: app.readControl
        ) { showsApps in
            LoadedContent(loaded: app.control) { control, at in
                if let simulator {
                    if showsApps { InstalledApps(simulator: simulator) } else { screen(simulator, control.jobs.filter { $0.target == udid }, at) }
                } else {
                    EmptyScene("This simulator is gone", systemImage: "iphone.slash")
                }
            }
        }
        .named(simulator.map { Text(verbatim: $0.name) } ?? Text(verbatim: "Simulator"))
        .toolbar {
            if let simulator {
                if simulator.isOpen { BarItem { Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { isWhole = true } } }
                BarItem {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Build an app on it", systemImage: "hammer") { app.draft = Draft(kind: .build, simulator: udid) }
                        if simulator.isOn { Button("Turn off", systemImage: "power") { tell("stop") } }
                        Button("Erase", systemImage: "eraser", role: .destructive) { asks = .erase }
                        Button("Remove", systemImage: "trash", role: .destructive) { asks = .remove }
                    }
                }
            }
        }
        .confirms(Text("Erase everything on it?"), isPresented: Binding { asks == .erase } set: { if !$0 { asks = nil } }, note: Text("This cannot be undone.")) { Button("Erase", role: .destructive) { tell(Ask.erase.rawValue) } }
        .confirms(Text("Remove this simulator?"), isPresented: Binding { asks == .remove } set: { if !$0 { asks = nil } }, note: Text("This cannot be undone.")) { Button("Remove", role: .destructive) { tell(Ask.remove.rawValue) } }
        .refusal($problem)
        .fullScreenCover(isPresented: $isWhole) { if let simulator { SimulatorWhole(simulator: simulator).fillsWindow() } }
        .follows(.control)
    }

    @ViewBuilder
    private func screen(_ simulator: Simulator, _ jobs: [Job], _ at: Date) -> some View {
        if simulator.isOn {
            if simulator.isOpen { SimulatorScreen(simulator: simulator, problem: $problem) }
            SimulatorButtons(simulator: simulator, problem: $problem)
        } else {
            Head(title: Text(verbatim: simulator.name), detail: Text(verbatim: "\(simulator.platform) \(simulator.version)")) { WorkIcon(symbol: simulator.kind.symbol, tint: Hue.gray.tint, size: 56) }
        }
        ForEach(jobs.prefix(2)) { JobCard(job: $0, place: simulator.name, at: at) }
        if !simulator.isOn, !jobs.contains(where: \.isGoing) {
            EmptyScene {
                Label("It is off", systemImage: simulator.kind.symbol)
            } words: {} actions: {
                Act("Start", symbol: "power") { try await app.command(.tellSimulator(simulator: udid, wish: .init(action: "start"))) }
                    .font(.app(.callout, .semibold)).buttonStyle(.prominent).buttonBorderShape(.capsule).controlSize(.large)
            }
        }
    }

    private func tell(_ action: String) {
        Task {
            problem = await whyRefused { try await app.command(.tellSimulator(simulator: udid, wish: .init(action: action))) }
            if action == "remove", problem == nil { dismiss() }
        }
    }
}

/// What it has for the fingers besides its screen, and a line to write on.
private struct SimulatorButtons: View {
    var simulator: Simulator
    @Binding var problem: String?
    @State private var text = ""
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(spacing: 14) {
            if simulator.platform == "tvOS" { remote } else if simulator.canBeTouched {
                HStack(spacing: Space.gap) {
                    button("Home", "house", "home")
                    button("Rotate", "rotate.right", "turn")
                }
                .buttonStyle(.quiet).buttonBorderShape(.capsule).controlSize(.large)
            }
            HStack(spacing: 8) {
                TextField(simulator.canBeTouched ? "Text or a web address" : "A web address", text: $text).font(.app(.body)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.send).onSubmit(send)
                Button("Send", systemImage: "arrow.up", action: send).labelStyle(.iconOnly).buttonStyle(.prominent).buttonBorderShape(.circle).controlSize(.small)
                    .disabled(text.isEmpty || !(isAddress || simulator.canBeTouched))
            }
            .padding(.leading, Space.margin).padding(.trailing, Space.gap).frame(minHeight: 50).card()
        }
    }

    private var remote: some View {
        VStack(spacing: 12) {
            button("Up", "chevron.up", "up")
            HStack(spacing: Space.gap) {
                button("Left", "chevron.left", "left")
                button("Select", "circle.inset.filled", "select")
                button("Right", "chevron.right", "right")
            }
            button("Down", "chevron.down", "down")
            HStack(spacing: Space.gap) {
                button("Menu", "arrow.uturn.backward", "menu")
                button("Home", "tv", "home")
                button("Play", "playpause", "play")
            }
            .padding(.top, 8)
        }
        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.large)
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, _ name: String) -> some View {
        Button { tell(.init(action: "press", button: name)) } label: { Label { Text(title) } icon: { Image(systemName: symbol).frame(width: 24, height: 24) } }.font(.app(.callout, .medium))
    }

    private var isAddress: Bool { text.contains("://") && URL(string: text) != nil }

    private func send() {
        guard !text.isEmpty else { return }
        tell(isAddress ? .init(action: "visit", url: text) : .init(action: "type", text: text))
        text = ""
    }

    private func tell(_ wish: SimulatorWish) {
        Task { problem = await whyRefused { try await app.client?.perform(.tellSimulator(simulator: simulator.udid, wish: wish)) } }
    }
}

/// The apps on it that did not come with the system. Each can be opened, closed and taken off.
private struct InstalledApps: View {
    var simulator: Simulator
    /// Nil until it has answered, which takes seconds.
    @State private var apps: [SimulatorInstalled]?
    @State private var trouble: Trouble?
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let apps, apps.isEmpty {
                EmptyScene { Label("No apps of yours on it", systemImage: "square.grid.2x2") } words: { Text("Those that come with the system are left out.") } actions: {
                    Button("Build an app on it", systemImage: "hammer") { app.draft = Draft(kind: .build, simulator: simulator.udid) }
                        .font(.app(.callout, .semibold)).buttonStyle(.prominent).buttonBorderShape(.capsule)
                }
            } else if let apps { list(apps) } else { Pending(trouble: trouble) }
        }
        .animation(Moves.news, value: apps)
        // Again when something was built.
        .task(id: app.control.value?.jobs.filter { $0.target == simulator.udid && !$0.isGoing }.count) { await read() }
    }

    private func list(_ apps: [SimulatorInstalled]) -> some View {
        ShortSection("Apps", items: apps, most: 5) { each in
            Row(title: Text(verbatim: each.name), endsInControl: true) {
                let name = each.id.split(separator: ".").last.map(String.init) ?? each.name
                if let project = app.home(of: name) ?? app.home(of: each.name) { ProjectTile(project, size: Space.icon) } else { ProjectTile(name: each.name, repositories: [], size: Space.icon) }
            } detail: {
                Text(verbatim: each.version.isEmpty ? each.id : "\(each.version) · \(each.id)").oneLine()
            } end: {
                HStack(spacing: 8) {
                    Act("Open", symbol: "play.fill") { try await tell("open", each) }
                    Menu("More", systemImage: "ellipsis") {
                        Button("Close", systemImage: "stop") { Task { try? await tell("close", each) } }
                        Button("Uninstall", systemImage: "trash", role: .destructive) { Task { try? await tell("uninstall", each) } }
                    }
                }
                .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
            } under: {
            }
        }
    }

    private func tell(_ action: String, _ each: SimulatorInstalled) async throws {
        try await app.client?.perform(.tellSimulator(simulator: simulator.udid, wish: .init(action: action, app: each.id)))
        if action == "uninstall" { await read() }
    }

    private func read() async {
        do { (apps, trouble) = (try await app.client?.apps(on: simulator.udid), nil) } catch {
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled { trouble = Trouble(error) }
        }
    }
}
