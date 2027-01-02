import MisotoComponents
import MisotoTheme
import SwiftUI

/// The providers of the models: how each stands, and behind it what can be set there.
struct ProvidersSettings: View {
    /// Shown somewhere else, with the way back to all of them.
    var place: Binding<String>?
    @Environment(AppModel.self) private var app
    /// Empty: all of them.
    @State private var own: String
    @Environment(\.misotoTheme) private var theme

    init(chosen: String = "", place: Binding<String>? = nil) { (self.place, _own) = (place, State(initialValue: chosen)) }

    private var chosen: String { place?.wrappedValue ?? own }

    var body: some View {
        LoadedContent(loaded: app.providers) { providers, _ in
            let setups = app.setups.value ?? []
            VStack(alignment: .leading, spacing: Space.section) {
                if place == nil, !chosen.isEmpty {
                    Button { choose("") } label: { Label("All providers", systemImage: "chevron.left").font(.app(.subheadline, .medium)).foregroundStyle(theme.secondaryInk).frame(minHeight: Ground.touch).contentShape(.rect) }.buttonStyle(Pressable())
                }
                if let provider = providers.first(where: { $0.id == chosen }) { ProviderSettings(provider: provider) } else if let setup = setups.first(where: { $0.id == chosen }) { SetupSettings(setup: setup) } else if chosen == "local" { LocalSettings() } else {
                    all(providers, setups)
                }
            }
            .id(chosen).transition(.opacity)
        }
        .follows(.providers, .control, .setups, .locals, .studios)
    }

    private func choose(_ id: String) { withAnimation(Moves.room) { if let place { place.wrappedValue = id } else { own = id } } }

    @ViewBuilder
    private func all(_ providers: [Provider], _ setups: [Setup]) -> some View {
        RowSection("Subscriptions") {
            ForEach(providers) { provider in
                line(provider.id, provider.name) { ProviderIcon(id: provider.id) } detail: { provider.standing } end: {
                    if let used = provider.tightest?.used {
                        HStack(spacing: 7) {
                            Text(used, format: .percent.precision(.fractionLength(0))).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                            UsageRing(share: used, size: 16)
                        }
                    }
                }
            }
            ForEach(setups.filter { $0.wants == .nothing }, content: line)
        }
        RowSection("On your machines") {
            line("local", ProviderLook.name("local")) { ProviderIcon(id: "local") } detail: { local } end: {}
        }
        let keyed = setups.filter { $0.wants != .nothing }
        if !keyed.isEmpty { RowSection("With a key") { ForEach(keyed, content: line) } }
    }

    private func line(_ setup: Setup) -> some View {
        line(setup.id, setup.name) { WorkIcon(symbol: SetupLook.symbol(setup.id), tint: Hue.gray.tint, size: Space.icon) } detail: { setup.sign } end: {
            if setup.spent > 0 { Text(setup.spent, format: .currency(code: "USD")).font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
        }
    }

    private func line(_ id: String, _ name: String, @ViewBuilder mark: () -> some View, @ViewBuilder detail: () -> some View, @ViewBuilder end: () -> some View) -> some View {
        Button { choose(id) } label: { Row(title: Text(verbatim: name), way: .on, mark: mark, detail: detail, end: end) {} }.buttonStyle(Pressable())
    }

    private var local: Sign {
        let models = (app.locals.value ?? []).flatMap(\.servers).flatMap(\.models), draws = app.studios.value?.contains { $0.provider == "local" && $0.problem.isEmpty } == true
        if models.isEmpty { return draws ? Sign(Text("ComfyUI is ready"), "checkmark.circle", .green) : Sign(Text("Nothing runs now"), "moon.zzz", .gray) }
        return Sign(draws ? Text("\(models.count) models, and ComfyUI") : Text("\(models.count) models"), "checkmark.circle", .green)
    }
}

private extension Provider {
    /// How it stands on all machines, in one line: what somebody has to do comes first.
    var standing: Sign {
        let there = (environments ?? []).filter { $0.isInstalled != false }, out = there.filter { $0.isSignedIn == false }
        if isNowhere { return Sign(Text("Not installed"), "circle.dashed", .gray) }
        if !out.isEmpty { return Sign(Text("Sign in on \(out.map(\.name).formatted(.list(type: .and)))"), "exclamationmark.triangle", .amber) }
        return Sign(Text("Ready on \(there.map(\.name).formatted(.list(type: .and)))"), "checkmark.circle", .green)
    }
}

private struct ProviderSettings: View {
    var provider: Provider
    @Environment(AppModel.self) private var app

    private struct Model: Identifiable {
        var it: ProviderModel
        var id: String { it.name }
    }

    var body: some View {
        let machines = app.control.value?.machines ?? [], targets = Set(machines.map { "\($0.id)/\(provider.id)" })
        ForEach(app.control.value?.jobs.filter { targets.contains($0.target) && $0.isGoing } ?? []) { ProgramJob(job: $0) }
        if let here = provider.environments?.first, !provider.accounts.isEmpty {
            AccountSection(provider: provider, here: here)
        }
        RowSection("On your machines") {
            ForEach(provider.environments ?? []) { there in
                if let machine = machines.first(where: { $0.id == there.machine }) { ThereSettings(provider: provider.id, there: there, machine: machine) }
            }
        }
        ShortSection("Models", items: provider.models.map(Model.init), most: 6, texts: { [$0.it.title, $0.it.name] }) { model in
            Row(title: Text(verbatim: model.it.title)) { ProviderIcon(id: provider.id) } detail: { Text(verbatim: model.it.name).oneLine() } end: {
                if !model.it.efforts.isEmpty { Text(verbatim: model.it.efforts.joined(separator: " · ")).font(.app(.footnote)).lineLimit(1) }
            } under: {}
        }
    }
}

/// A provider on one machine: the one thing that is to be done there, and the rest in a menu.
private struct ThereSettings: View {
    var provider: String
    var there: ProviderThere
    var machine: Machine
    @State private var signsOut = false
    @State private var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let isGoing = app.control.value?.jobs.contains { $0.target == "\(machine.id)/\(provider)" && $0.isGoing } == true
        Row(title: Text(verbatim: there.name), endsInControl: true) { MachineIcon(machine: machine) } detail: {
            HStack(spacing: 6) {
                there.sign
                if let name = there.accountName, !name.isEmpty { Text(verbatim: name) }
            }
            .oneLine()
        } end: {
            HStack(spacing: 4) {
                if isGoing { Spinner(size: 18) } else if there.isInstalled == false { deed("Install", "arrow.down.circle", .install) } else if there.isSignedIn == false { deed("Sign in", "safari", .signIn) }
                // Its place is kept where there is nothing in it, so that the buttons of all machines stand in one column.
                ZStack {
                    if !isGoing, there.isInstalled != false { Menu {
                        Button("Update", systemImage: "arrow.up.circle") { Task { problem = await whyRefused { try await ask(.update) } } }
                        if there.isSignedIn == true { Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { signsOut = true } }
                    } label: { MoreMark() }
                    .accessibilityLabel(Text("More")) }
                }
                .frame(width: MoreMark.width)
            }
        } under: {}
        .confirms(Text("Sign out on \(machine.name)? Agents there stop working with it."), isPresented: $signsOut) {
            Button("Sign out", role: .destructive) { Task { problem = await whyRefused { try await ask(.signOut) } } }
        }
        .refusal($problem)
    }

    private func deed(_ title: LocalizedStringResource, _ symbol: String, _ deed: ProgramDeed) -> some View {
        Act(title, symbol: symbol) { try await ask(deed) }.buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium))
    }

    private func ask(_ deed: ProgramDeed) async throws { try await app.command(.program(machine: machine.id, provider: provider, deed: deed, account: "default")) }
}
