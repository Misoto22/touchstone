import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The provider that is the owner's own machines: the language models on them, and pictures, which other providers can make as well.
struct LocalPage: View {
    @State private var making: Place.Making
    @State private var desk = PictureDesk()
    @Namespace private var space
    @Environment(AppModel.self) private var app

    init(making: Place.Making) { _making = State(initialValue: making) }

    var body: some View {
        SidePages(
            selection: $making, choices: [.init(value: .models, name: "Models", symbol: "text.bubble"), .init(value: .pictures, name: "Pictures", symbol: "photo.on.rectangle.angled")],
            refresh: { await app.renew(.studios, .gallery, .locals) }
        ) { side in
            switch side {
            case .models: LocalModels()
            case .pictures: PicturesSide(desk: desk, space: space)
            }
        }
        .environment(desk)
        .opensLarge(desk, in: space)
        .modifier(PictureHands(desk: desk, isInFront: Ground.writesOnPage || desk.viewing == nil))
        .named(making == .models ? Text("Local") : Text("Pictures"))
        .follows(.studios, .gallery, .locals, .control)
    }
}

// MARK: language models

/// The language models of each machine, and what each can do now. There is no quota: they work, or they are away.
private struct LocalModels: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        LoadedContent(loaded: app.locals) { machines, _ in
            let there = machines.filter { $0.servers.contains { !$0.models.isEmpty } || !$0.problem.isEmpty }
            if there.isEmpty {
                EmptyScene("No language models yet", systemImage: "memorychip", description: Text("Start Ollama, LM Studio, llama.cpp, vLLM or Splash on one of your machines, and its models stand here."))
            }
            ForEach(there) { LocalShelf(place: $0) }
        }
    }
}

/// One machine: how much of its memory models take, and each of them.
struct LocalShelf: View {
    var place: LocalMachine
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private struct Line: Identifiable {
        var server: LocalServer
        var model: LocalModel
        var id: String { "\(server.url) \(model.name)" }
    }

    var body: some View {
        let lines = place.servers.flatMap { server in server.models.map { Line(server: server, model: $0) } }.sorted { $0.model.state.order < $1.model.state.order }
        let held = lines.reduce(0) { $0 + $1.model.memory }
        VStack(alignment: .leading, spacing: Space.title) {
            HStack(spacing: 8) {
                if let machine = app.control.value?.machines.first(where: { $0.id == place.machine }) { SystemMark(kind: machine.kind, size: 15) }
                Text(verbatim: place.name).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if held > 0 { Text("\(size(held)) in memory").font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText()) }
            }
            if !place.problem.isEmpty { Sign(Text(verbatim: place.problem), "wifi.slash", .amber).font(.app(.subheadline)) }
            if !lines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(lines) { line in
                        if line.id != lines.first?.id { Between(inset: Space.words) }
                        LocalModelRow(machine: place.machine, server: line.server, model: line.model)
                    }
                }
                .rows()
            }
        }
    }
}

extension LocalState {
    fileprivate var order: Int { switch self { case .loaded: 0; case .loading: 1; case .asleep: 2; case .off: 3 } }

    var sign: Sign {
        switch self {
        case .loaded: Sign(Text("In memory"), "circle.fill", .green)
        case .loading: Sign(Text("Loading"), "circle.dotted", .blue)
        case .asleep: Sign(Text("Asleep"), "moon", .gray)
        case .off: Sign(Text("Server is off"), "power", .gray)
        }
    }
}

private struct LocalModelRow: View {
    var machine: String
    var server: LocalServer
    var model: LocalModel
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Row(title: Text(verbatim: model.name.split(separator: "/").last.map(String.init) ?? model.name), endsInControl: true) {
            TechIcon(name: model.name, symbol: "text.bubble")
        } detail: {
            HStack(spacing: 6) {
                model.state.sign.melts(with: model.state)
                facts.foregroundStyle(theme.secondaryInk)
            }
            .oneLine()
        } end: {
            HStack(spacing: 10) {
                if model.speed > 0 { Text("\(model.speed.formatted(.number.precision(.fractionLength(0)))) tokens/s").font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).lineLimit(1).fixedSize() }
                if model.state == .loading { Spinner(size: 18) }
                if model.state == .asleep, server.loads { hold("Load", "play", true) }
                if model.state == .loaded, server.unloads { hold("Unload", "eject", false) }
            }
        } under: {}
    }

    private func hold(_ title: LocalizedStringResource, _ symbol: String, _ isLoaded: Bool) -> some View {
        Act(title, symbol: symbol) { try await app.make(.holdModel(machine: machine, url: server.url, model: model.name, isLoaded: isLoaded)) }
            .buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium))
    }

    private var facts: Text {
        var said = [server.kind]
        if model.context > 0 { said.append("\(Int(model.context / 1024))K") }
        if model.memory > 0 || model.size > 0 { said.append(size(model.memory > 0 ? model.memory : model.size)) }
        let words = Text(verbatim: "· " + said.joined(separator: " · "))
        return model.sees ? Text("\(words) · sees pictures") : words
    }
}

/// The local models in one line, where the subscriptions stand.
/// The page it stands on follows `.locals` and `.studios`: while it is empty it cannot.
struct LocalLine: View {
    /// Nil: of all machines.
    var machine: String?
    var isWay = true
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let servers = (app.locals.value ?? []).filter { machine == nil || $0.machine == machine }.flatMap(\.servers)
        let models = servers.flatMap(\.models), loaded = models.filter { $0.state == .loaded }
        let draws = app.studios.value?.contains { $0.provider == "local" && $0.problem.isEmpty && (machine == nil || $0.id == machine) } == true
        if !models.isEmpty || draws {
            let now = if let first = loaded.first { Text("\(first.name) in memory") } else if draws { Text("ComfyUI is ready") } else { Text("\(models.count) models, none in memory") }
            if isWay {
                NavigationLink(value: Place.local(.models)) {
                    Row(title: Text("Local"), way: .on) { ProviderIcon(id: "local") } detail: { now.oneLine() } end: {} under: {}
                }
                .buttonStyle(Pressable())
            } else {
                // As the providers over it look in the glance.
                HStack(spacing: 10) {
                    ProviderIcon(id: "local", size: 22)
                    Text("Local").font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
                    Spacer(minLength: 8)
                    now.font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                }
                .lineLimit(1).accessibilityElement(children: .combine)
            }
        }
    }
}
