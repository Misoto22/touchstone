import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Which app is to be built, and on which simulator it is to run.
struct BuildForm: View {
    @State var app: String?
    @State var simulator: String?
    @State private var words = ""
    @Environment(AppModel.self) private var model
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let control = model.control.value, chosen = control?.apps.first { $0.id == app }
        let fitting = (control?.simulators ?? []).filter { one in chosen.map { $0.platforms.contains(one.platform) } ?? true }.sorted { ($0.isOn ? 0 : 1) < ($1.isOn ? 0 : 1) }
        let target = fitting.first { $0.udid == simulator } ?? (simulator == nil ? fitting.first : nil)
        DraftForm(title: "Build an app", action: "Build", symbol: "hammer", canSend: chosen != nil && target != nil) {
            if let chosen, let target { try await model.command(.build(app: chosen.id, simulator: target.udid)) }
        } content: {
            if let chosen {
                RowSection("App") {
                    Button { withAnimation(Moves.choice) { app = nil } } label: { BuildableRow(app: chosen) }.buttonStyle(Pressable())
                }
                ShortSection("Simulator", items: fitting, most: 6) { one in
                    Button { withAnimation(Moves.choice) { simulator = one.udid } } label: {
                        Row(title: Text(verbatim: one.name), endsInControl: true) {
                            WorkIcon(symbol: one.kind.symbol, tint: (one.isOn ? Hue.green : .gray).tint, size: 40)
                        } detail: {
                            Text(verbatim: "\(one.platform) \(one.version)").oneLine()
                        } end: {
                            Image(systemName: one.udid == target?.udid ? "checkmark.circle.fill" : "circle").contentTransition(.symbolEffect(.replace)).font(.app(.title3)).foregroundStyle(one.udid == target?.udid ? theme.accent : theme.colors.tertiaryInk)
                        } under: {
                        }
                    }
                    .buttonStyle(Pressable()).accessibilityAddTraits(one.udid == target?.udid ? .isSelected : [])
                }
                if fitting.isEmpty { Text("No simulator runs \(chosen.platforms.formatted(.list(type: .or))).").font(.app(.subheadline)).foregroundStyle(Hue.amber.words) }
            } else if let control {
                TextField("Apps, folders, branches", text: $words).font(.app(.body)).textInputAutocapitalization(.never).autocorrectionDisabled().seeking()
                ForEach(control.apps.grouped(words), id: \.name) { each in
                    ShortSection("\(each.name)", items: each.apps, most: 2) { one in Button { withAnimation(Moves.choice) { app = one.id } } label: { BuildableRow(app: one) }.buttonStyle(Pressable()) }
                }
            } else { Pending(trouble: model.control.trouble, minHeight: 200) }
        }
    }
}

/// A new simulator: what it is to be, and which system it runs.
struct SimulatorForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var systems: [SimulatorSystem]?
    @State private var system = ""
    @State private var model = ""
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        let chosen = systems?.first { $0.id == system }, made = chosen?.models.first { $0.id == model }
        DraftForm(title: "New simulator", action: "Create", canSend: made != nil) {
            guard let made else { return }
            try await app.command(.createSimulator(name: words.isEmpty ? made.name : words, model: model, system: system))
        } content: {
            if let systems {
                VStack(spacing: 0) {
                    ChoiceLine(title: "System", words: chosen?.name ?? "", selection: Binding { system } set: { choose($0) }) {
                        ForEach(systems) { one in Label { Text(verbatim: one.name) } icon: { Image(systemName: one.models.first?.kind.symbol ?? "iphone") }.tag(one.id) }
                    }
                    Between()
                    ChoiceLine(title: "Model", words: made?.name ?? "", selection: $model) {
                        ForEach(chosen?.models ?? []) { one in Label { Text(verbatim: one.name) } icon: { Image(systemName: one.kind.symbol) }.tag(one.id) }
                    }
                    Between()
                    HStack(spacing: 10) {
                        Text("Name").foregroundStyle(theme.secondaryInk)
                        TextField(made?.name ?? String(localized: "Name"), text: $name).multilineTextAlignment(.trailing).fontWeight(.semibold)
                    }
                    .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).accessibilityLabel("Name")
                }
                .rows()
                if let made, !Keyboard.isReal { WorkIcon(symbol: made.kind.symbol, tint: Hue.blue.tint, size: 120).frame(maxWidth: .infinity).padding(.top, 20).contentTransition(.symbolEffect(.replace)) }
            } else if let problem {
                Sign(Text(verbatim: problem), "exclamationmark.triangle", .red).font(.app(.footnote))
            } else { Pending(minHeight: 200) }
        }
        .task {
            problem = await whyRefused { systems = try await app.client?.systems().sorted { Self.rank($0) < Self.rank($1) } }
            if let first = systems?.first { choose(first.id) }
        }
    }

    /// Phones first, which is what is mostly wanted, and the others as they came.
    private static func rank(_ system: SimulatorSystem) -> Int { system.name.hasPrefix("iOS") ? 0 : 1 }

    private var words: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func choose(_ id: String) {
        system = id
        let models = systems?.first { $0.id == id }?.models ?? []
        if !models.contains(where: { $0.id == model }) { model = models.first?.id ?? "" }
    }
}
