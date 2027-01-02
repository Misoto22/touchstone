import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What somebody wants to deploy, as far as that was said where they began.
struct DeployWish: Identifiable, Hashable {
    /// Empty: the first that can be deployed.
    var repository = ""
    var environment = ""
    var version = ""
    var id: Self { self }
}

/// Opens the sheet.
struct DeployButton: View {
    var project: String
    var wish = DeployWish()
    var title: LocalizedStringResource = "Deploy"
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { Label { Text(title) } icon: { Image(systemName: "paperplane") } }.buttonStyle(.quiet)
            .sheet(isPresented: $isOpen) { DeploySheet(project: project, wish: wish).asSheet() }
    }
}

/// What goes where, and how. Only ways that a workflow or the owner's configuration names, and one button that says it all.
struct DeploySheet: View {
    var project: String
    @State var wish: DeployWish
    @State private var offer: CiOffer?
    @State private var trouble: Trouble?
    @State private var way: String?
    @State private var inputs: [String: String] = [:]
    @State private var between: CiBetween?
    @State private var kind = CiVersionKind.tag
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    private var repositories: [Repository] { app.project(project)?.repositories ?? [] }
    /// Those with something that can be deployed, as far as their workflows say.
    private var bringing: [Repository] { repositories.filter { $0.repository == repository || $0.actions.flows?.contains(where: \.delivers) == true } }
    private var repository: String { wish.repository.isEmpty ? repositories.first { $0.actions.flows?.contains { $0.delivers && $0.starts.contains("workflow_dispatch") } == true }?.repository ?? repositories.first?.repository ?? "" : wish.repository }
    private var chosen: CiWay? { offer?.ways.first { $0.id == way } ?? offer?.ways.first }
    /// Where nothing names one, those that GitHub knows say where it may go.
    private var places: [String] { chosen?.environments ?? [] }
    private var environment: String { places.first { $0.caseInsensitiveCompare(wish.environment) == .orderedSame } ?? places.first { $0.lowercased().hasPrefix("prod") } ?? places.first ?? "" }
    private var versions: [CiVersion] { (offer?.versions ?? []).filter { chosen?.takes.contains($0.kind) == true } }
    private var version: CiVersion? {
        guard !wish.version.isEmpty else { return versions.first }
        return versions.first { $0.name == wish.version || $0.name == "v\(wish.version)" || ($0.commit.hasPrefix(wish.version) && wish.version.count > 6) } ?? versions.first
    }

    /// What runs there now.
    private var there: Deployed? { app.deployed.value?.first { $0.repository == repository && $0.environment.caseInsensitiveCompare(environment) == .orderedSame } }
    private var base: String { there.map { $0.version.isEmpty ? $0.commit : $0.version } ?? "" }

    var body: some View {
        NavigationStack {
            SheetPage(Text("Deploy"), leaves: .close, spacing: 14) {
                if bringing.count > 1 {
                    Labelled("Project") { Pills(selection: Binding { repository } set: { (wish.repository, offer, way) = ($0, nil, nil) }, choices: bringing.map { .init(value: $0.repository, name: Text(verbatim: $0.name)) }) { _ in Image(systemName: "folder") } }
                }
                if let offer, let chosen {
                    if offer.ways.count > 1 {
                        Labelled("How") { Pills(selection: Binding { chosen.id } set: { (way, inputs) = ($0, [:]) }, choices: offer.ways.map { .init(value: $0.id, name: Text(verbatim: $0.name)) }) { id in
                            if offer.ways.first(where: { $0.id == id })?.kind == .compose { TechIcon(name: "docker", symbol: "shippingbox", size: 16) } else { TechIcon(name: "actions", symbol: "gearshape.2", size: 16) }
                        } }
                    }
                    if !places.isEmpty { whereTo(offer) }
                    if !versions.isEmpty { what } else if chosen.takes.isEmpty { Text("The newest image of its compose file is taken.").font(.app(.callout)).foregroundStyle(theme.secondaryInk) }
                    changes
                    asked(chosen)
                    if let machine = app.control.value?.machines.first(where: { $0.id == chosen.machine }) {
                        HStack(spacing: 8) {
                            MachineIcon(machine: machine, size: 22)
                            Text("Runs on \(machine.name). If it does not answer, the earlier version comes back.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                        }
                    }
                } else if let offer { nothing(offer) } else { Pending(trouble: trouble, minHeight: 200) }
            } action: {
                if let chosen, version != nil || chosen.takes.isEmpty {
                    let (version, environment) = (version?.short ?? "", environment.isEmpty ? chosen.name : environment)
                    Act(version.isEmpty ? "Deploy to \(environment)" : "Deploy \(version) to \(environment)", symbol: "paperplane.fill", question: asks ? "It waits on GitHub for an approval before it goes there." : "People get this version as soon as it is there.") { try await deploy(chosen) }.disabled(!isComplete(chosen))
                }
            }
        }
        .task(id: repository) { await read() }
        .task(id: [repository, base, version?.name ?? ""]) { await compare() }
        .follows(.deployed, .control)
    }

    private var asks: Bool { offer?.environments.first { $0.name == environment }?.asks == true }

    private func whereTo(_ offer: CiOffer) -> some View {
        Labelled("Where") { Pills(selection: Binding { environment } set: { wish.environment = $0 }, choices: places.map { .init(value: $0, name: Text(verbatim: $0)) }) { name in
            Image(systemName: offer.environments.first { $0.name == name }?.asks == true ? "hand.raised" : "paperplane").help(Text("Waits for approval"))
        } }
    }

    private var what: some View {
        let kinds = [CiVersionKind.tag, .branch, .commit].filter { kind in versions.contains { $0.kind == kind } }, shown = kinds.contains(kind) ? kind : kinds.first ?? .tag
        return VStack(alignment: .leading, spacing: Space.gap) {
            if kinds.count > 1 {
                Labelled("What") { Pills(selection: Binding { shown } set: { kind = $0 }, choices: kinds.map { .init(value: $0, name: Text($0.title)) }) { Image(systemName: $0.symbol) } }
            }
            ShortSection("Version", items: versions.filter { $0.kind == shown }, most: 3, inset: 0, texts: { [$0.name, $0.title] }) { one in
                let isChosen = one == version
                Button { withAnimation(Moves.choice) { wish.version = one.name } } label: {
                    Row(title: Text(verbatim: one.short), minHeight: 0, endsInControl: true) {} detail: {
                        HStack(spacing: 6) {
                            if runs(one) { Text("Runs there").foregroundStyle(Hue.green.words) }
                            if !one.title.isEmpty { Text(verbatim: Headline(one.title).words) }
                        }
                        .oneLine()
                    } end: {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").contentTransition(.symbolEffect(.replace)).font(.app(.title3)).foregroundStyle(isChosen ? theme.accent : theme.colors.tertiaryInk)
                    } under: {
                    }
                }
                .buttonStyle(Pressable()).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private func runs(_ one: CiVersion) -> Bool { there.map { !$0.commit.isEmpty && one.commit.hasPrefix($0.commit) || one.name == $0.version } ?? false }

    /// What people get, or lose, with it.
    @ViewBuilder
    private var changes: some View {
        if let between {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: between.behind > 0 ? "arrow.uturn.backward" : "arrow.up").foregroundStyle(between.behind > 0 ? Hue.amber.words : Hue.blue.words)
                    (between.behind > 0 ? Text("Goes back by \(between.behind) commits") : between.ahead > 0 ? Text("\(between.ahead) commits are new there") : Text("The same as what runs there")).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                }
                ForEach(between.commits.prefix(4), id: \.name) { Text(verbatim: Headline($0.title).words).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(1) }
                if between.ahead > 4 { Text("\(between.ahead - min(between.commits.count, 4)) more").font(.app(.footnote)).foregroundStyle(theme.colors.tertiaryInk) }
            }
            .transition(.opacity)
        }
    }

    /// The fields that the workflow declares. The one for the environment is filled in already.
    @ViewBuilder
    private func asked(_ way: CiWay) -> some View {
        let fields = way.inputs.filter { $0.kind != "environment" && (way.environments.isEmpty || Set($0.choices) != Set(way.environments)) }
        if !fields.isEmpty {
            VStack(spacing: 0) {
                ForEach(fields, id: \.name) { field in
                    if field.name != fields.first?.name { Between() }
                    let value = Binding { inputs[field.name] ?? field.usual } set: { inputs[field.name] = $0 }
                    if !field.choices.isEmpty { ChoiceLine(title: "\(field.name)", words: value.wrappedValue, selection: value) { ForEach(field.choices, id: \.self) { Text(verbatim: $0).tag($0) } } } else {
                        HStack(spacing: 10) {
                            Text(verbatim: field.name).foregroundStyle(theme.secondaryInk).fixedSize().help(field.about)
                            if field.kind == "boolean" {
                                Spacer()
                                Toggle(isOn: Binding { value.wrappedValue == "true" } set: { value.wrappedValue = $0 ? "true" : "false" }) { Text(verbatim: field.name) }.labelsHidden().tint(Hue.green.tint.ink)
                            } else { TextField(field.about.isEmpty ? field.name : field.about, text: value).textFieldStyle(.plain).multilineTextAlignment(.trailing).fontWeight(.semibold) }
                        }
                        .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
                    }
                }
            }
            .rows()
        }
    }

    private func isComplete(_ way: CiWay) -> Bool {
        way.inputs.allSatisfy { field in !field.isNeeded || field.kind == "environment" || Set(field.choices) == Set(way.environments) || !(inputs[field.name] ?? field.usual).isEmpty }
    }

    /// Somebody else brings it out, or nobody does yet.
    private func nothing(_ offer: CiOffer) -> some View {
        let host = app.chain(of: project)?.links.first { $0.kind == .delivery && $0.why == .byHost }?.place
        return EmptyScene {
            Label { host.map { Text("\($0.hostName) deploys each push by itself") } ?? Text("Nothing here can be started by hand") } icon: { Image(systemName: "paperplane") }
        } words: {
            if !offer.problem.isEmpty { Text(verbatim: offer.problem) } else { Text("A workflow that can be started by hand, or an entry for docker compose in machines.toml, shows up here.") }
        } actions: {
            HelpButton(help: Help(repository: repository, task: .setUp, gap: "production"))
        }
    }

    private func read() async {
        do {
            guard let news = try await app.client?.offer(of: repository) else { return }
            withAnimation(Moves.news) { offer = news }
            if let version { kind = version.kind }
        } catch { if !Task.isCancelled { trouble = Trouble(error) } }
    }

    private func compare() async {
        guard let head = version?.name, !base.isEmpty else { return withAnimation(Moves.room) { between = nil } }
        let news = try? await app.client?.between(base, and: head, in: repository)
        if !Task.isCancelled { withAnimation(Moves.room) { between = news } }
    }

    private func deploy(_ way: CiWay) async throws {
        try await app.client?.perform(.deploy(repository: repository, asked: .init(way: way.id, version: way.takes.isEmpty ? "" : version?.name ?? "", environment: environment, inputs: inputs)))
        await app.renew(.projects, .control)
        dismiss()
    }
}

/// What is chosen here, before the choices.
private struct Labelled<Choices: View>: View {
    var title: LocalizedStringResource
    @ViewBuilder var choices: Choices
    @Environment(\.misotoTheme) private var theme

    init(_ title: LocalizedStringResource, @ViewBuilder choices: () -> Choices) { (self.title, self.choices) = (title, choices()) }

    var body: some View {
        HStack(spacing: Space.gap) {
            Text(title).font(.app(.callout)).foregroundStyle(theme.secondaryInk).frame(width: 52, alignment: .leading)
            choices
        }
    }
}

extension CiVersion: Identifiable {
    public var id: String { "\(kind) \(name)" }
    /// A commit as people write it.
    var short: String { kind == .commit ? String(name.prefix(7)) : name }
}

extension CiVersionKind {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .tag: "Versions"
        case .branch: "Branches"
        case .commit, .other: "Commits"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .tag: "tag"
        case .branch: "arrow.triangle.branch"
        case .commit, .other: "smallcircle.filled.circle"
        }
    }
}
