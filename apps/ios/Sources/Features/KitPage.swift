import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The MCP servers and skills of one project, or of all of them.
struct KitPage: View {
    var project: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text("Skills and MCP"), refresh: app.readKit) { KitLists(scope: .init(project: project ?? "", machine: "", provider: "", own: nil)) }
    }
}

/// Those of one session, over its page.
struct KitSheet: View {
    var choice: KitChoice

    var body: some View {
        NavigationStack {
            SheetPage(Text("Skills and MCP"), leaves: .close) {
                Text("For this session alone, from your next message on.").font(.app(.footnote)).foregroundStyle(Hue.gray.words).padding(.horizontal, Ground.isTable ? 0 : Space.margin)
                KitLists(scope: choice.scope, own: choice.switches)
            }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }
}

/// What one session has, and what its owner switched for it.
struct KitChoice {
    var project: String
    var machine: String
    var provider: String
    /// Nil as long as nobody switched anything.
    @Binding var own: KitSwitches?

    /// The programs that take a list of Touchstone when a session begins.
    static func isFor(_ provider: String) -> Bool { ["claude", "codex"].contains(provider) }

    var switches: Binding<KitSwitches> { Binding { own ?? .init(servers: [:], skills: [:]) } set: { own = $0 } }
    var scope: KitScope { KitScope(project: project, machine: machine, provider: provider, own: switches.wrappedValue) }
}

/// Every server and every skill in a line with its switch.
struct KitLists: View {
    var scope: KitScope
    /// Where the switches of one session are kept. Nil: they are those of the project, or of all.
    var own: Binding<KitSwitches>?
    @Environment(AppModel.self) private var app
    @State private var kind = KitKind.servers
    @State private var words = ""
    /// What was switched and is not taken yet, so that a switch stays where it was put.
    @State private var turned: [String: Bool] = [:]
    @State private var opened: Opened?
    @State private var problem: String?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        LoadedContent(loaded: app.kit) { kit, _ in
            let view = kitView(kit: kit, scope: scope)
            PageTabs(selection: $kind, choices: [.init(value: .servers, name: "MCP servers", symbol: "point.3.connected.trianglepath.dotted"), .init(value: .skills, name: "Skills", symbol: "sparkles.rectangle.stack")])
            VStack(alignment: .leading, spacing: Space.section) {
                switch kind {
                case .servers: servers(view.servers)
                case .skills: skills(view)
                }
                silent(kit)
            }
            .id(kind).transition(.opacity)
        }
        .follows(.kit, .control)
        .refusal($problem)
        .sheet(item: $opened) { what in
            NavigationStack {
                switch what {
                case .server(let name): KitServerSheet(name: name, scope: scope)
                case .skill(let name): KitSkillSheet(name: name, scope: scope)
                case .new: KitServerForm()
                case .takes(let all): KitTakeSheet(all: all)
                }
            }
            .environment(\.isFirst, true).asSheet()
        }
    }

    private enum Opened: Identifiable {
        case server(String), skill(String), new, takes([KitTake])
        var id: String {
            switch self {
            case .server(let name): "server \(name)"
            case .skill(let name): "skill \(name)"
            case .new: "new"
            case .takes: "takes"
            }
        }
    }

    /// What is said here counts for all machines, and not for one project or session.
    private var isForAll: Bool { own == nil && scope.project.isEmpty }

    @ViewBuilder
    private func servers(_ all: [KitServer]) -> some View {
        let found = all.filter { $0.shared == nil }
        RowSection("For all agents") {
            ForEach(all.filter { $0.shared != nil }) { line($0) }
            Button { opened = .new } label: {
                Row(title: Text("Add an MCP server")) { WorkIcon(symbol: "plus", tint: Hue.blue.tint, size: Space.icon) } detail: {
                    Text("In every agent, on every machine").oneLine()
                } end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
        ShortSection("Connectors of Claude", items: found.filter(\.isConnector).sorted { $0.rank < $1.rank }, most: 6, texts: { [$0.title, $0.line] + $0.skills.map(\.name) }) { line($0) }
        ShortSection("Only in one agent", items: found.filter { !$0.isConnector }, most: 5, texts: { [$0.name, $0.line] }) { line($0) }
    }

    private func line(_ server: KitServer) -> some View {
        Row(title: Text(verbatim: server.title), endsInControl: true) { KitMark(server: server) } detail: {
            HStack(spacing: 6) {
                if server.shared == nil, !server.isConnector { Marks(providers: server.providers) }
                if let sign = server.sign { sign } else { Text(verbatim: server.line) }
            }
            .oneLine()
        } end: {
            KitSwitch(name: server.title, isOff: server.isOff, isOn: binding(.servers, server.names, isOn: server.isOn, else: server.isOnElse))
        } under: {}
        .opens { opened = .server(server.name) }
    }

    @ViewBuilder
    private func skills(_ view: KitView) -> some View {
        let all = view.skills.sorted { ($0.uses ?? 0, $1.name) > ($1.uses ?? 0, $0.name) }.filter { words.isEmpty || [$0.name, $0.about].match(words) }
        let brought = view.servers.flatMap { server in server.skills.map { Brought(server: server, skill: $0) } }.filter { words.isEmpty || [$0.skill.name, $0.skill.about, $0.server.title].match(words) }
        let loose = view.loose.map(\.names.count).reduce(0, +)
        if isForAll, loose > 0 {
            notice("square.stack.3d.up", .blue, Text("\(loose) skills are not shared yet"), Text("Kept in Touchstone, every agent on every machine has them")) {
                Button("Look at them") { opened = .takes(view.loose) }
            }
        } else if !view.unused.isEmpty, own == nil {
            notice("moon.zzz", .amber, Text("\(view.unused.count) skills were not used in 90 days"), Text("Each of them is described to the agent in every session")) {
                Act("Turn them off", symbol: "moon") { try await turn(.skills, view.unused, false) }.labelStyle(.titleOnly)
            }
        }
        if view.skills.isEmpty, brought.isEmpty, words.isEmpty { EmptyScene("No skills yet", systemImage: "sparkles.rectangle.stack", description: Text("Put a folder with a SKILL.md into ~/.claude/skills or ~/.agents/skills on a machine.")) } else {
            TextField("Search", text: $words).seeking()
            ShortSection("For all agents", items: all.filter(\.isShared), most: words.isEmpty ? 6 : 40, texts: { [$0.name, $0.about] }) { line($0) }
            ShortSection("From MCP servers", items: brought, most: words.isEmpty ? 6 : 40, texts: { [$0.skill.name, $0.skill.about, $0.server.title] }) { it in
                Row(title: Text(verbatim: it.skill.name)) { KitMark(server: it.server) } detail: {
                    if !it.skill.about.isEmpty { Text(verbatim: it.skill.about).oneLine().help(Text(verbatim: it.skill.about)) }
                } end: {
                    Text(verbatim: it.server.title).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                } under: {}
                .opens { opened = .server(it.server.name) }
            }
            ShortSection("Only on some machines", items: all.filter { !$0.isShared }, most: words.isEmpty ? 6 : 40, texts: { [$0.name, $0.about] }) { line($0) }
            if all.isEmpty, brought.isEmpty { Text("Nothing is called that").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
        }
    }

    private func line(_ skill: KitSkill) -> some View {
        Row(title: Text(verbatim: skill.name), endsInControl: true) { TechIcon(name: skill.name, symbol: "sparkles", size: Space.icon) } detail: {
            HStack(spacing: 6) {
                if !skill.differs.isEmpty { Sign(Text("Differs on \(skill.differs.count) machines"), "exclamationmark.triangle", .amber) } else {
                    if !skill.isShared { Marks(providers: skill.providers) }
                    Text(verbatim: skill.about).help(Text(verbatim: skill.about))
                }
            }
            .oneLine()
        } end: {
            HStack(spacing: 12) {
                if let uses = skill.uses { Text(uses == 0 ? "Not used" : "\(uses) times").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                KitSwitch(name: skill.name, isOff: skill.isOff, isOn: binding(.skills, [skill.name], isOn: skill.isOn, else: skill.isOnElse))
            }
        } under: {}
        .opens { opened = .skill(skill.name) }
    }

    private func notice(_ symbol: String, _ hue: Hue, _ title: Text, _ detail: Text, @ViewBuilder act: () -> some View) -> some View {
        HStack(spacing: Space.gap) {
            WorkIcon(symbol: symbol, tint: hue.tint, size: Space.icon)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                detail.font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 8)
            act().buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium))
        }
        .padding(.horizontal, Space.margin).padding(.vertical, 12).card()
        .transition(.opacity)
    }

    /// Machines that say nothing, for what is missing here may be there.
    @ViewBuilder
    private func silent(_ kit: Kit) -> some View {
        ForEach(kit.machines.filter { !$0.problem.isEmpty && (scope.machine.isEmpty || scope.machine == $0.machine) }, id: \.machine) { it in
            Sign(Text("\(app.control.value?.machines.first { $0.id == it.machine }?.name ?? it.machine) does not answer"), "moon.zzz", .gray).font(.app(.footnote))
        }
    }

    private func binding(_ kind: KitKind, _ names: [String], isOn: Bool, else other: Bool) -> Binding<Bool> {
        let key = "\(kind)/\(names.first ?? "")"
        return Binding { turned[key] ?? isOn } set: { now in
            // As it is further out already: then nothing has to be said here.
            let said = now == other ? nil : now
            if let own {
                for name in names {
                    switch kind {
                    case .servers: own.wrappedValue.servers[name] = said
                    case .skills: own.wrappedValue.skills[name] = said
                    }
                }
                return
            }
            turned[key] = now
            Task {
                problem = await whyRefused { try await turn(kind, names, said) }
                // Not where it was switched again meanwhile.
                if turned[key] == now { turned[key] = nil }
            }
        }
    }

    private func turn(_ kind: KitKind, _ names: [String], _ isOn: Bool?) async throws {
        try await app.changeKit(.turnKit(kind: kind, names: names, isOn: isOn, project: scope.project))
    }
}

/// On or off. What its own program has off stays so, and says it.
private struct KitSwitch: View {
    var name: String
    var isOff: Bool
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: isOff ? .constant(false) : $isOn) { Text(verbatim: name) }.labelsHidden().disabled(isOff)
            .help(isOff ? Text("Off in the settings of its agent") : Text(verbatim: ""))
    }
}

private extension View {
    /// A line with a switch at its end cannot be a button as a whole.
    func opens(_ open: @escaping () -> Void) -> some View {
        contentShape(.rect).onTapGesture(perform: open).answersPointer().accessibilityAction(named: Text("Details"), open)
    }
}

/// A skill that a server brings along.
private struct Brought: Identifiable {
    var server: KitServer
    var skill: KitAbout
    var id: String { "\(server.name)/\(skill.name)" }
}

/// The small marks of the programs that have something.
private struct Marks: View {
    var providers: [String]
    var body: some View { ForEach(providers, id: \.self) { if let tech = Tech($0) { TechMark(tech: tech, size: 12) } } }
}

/// The picture of a server: its own, that of the product it is for, or that of the project of its owner that it comes from.
struct KitMark: View {
    var server: KitServer
    var size: CGFloat = Space.icon
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.misotoTheme) private var theme

    /// A full square weighs more than the signs over and under it.
    private var side: CGFloat { Ground.isTable && size <= Space.icon ? size * 0.72 : size }

    var body: some View { look.frame(width: size, height: size, alignment: .leading) }

    @ViewBuilder
    private var look: some View {
        if let picture = KitPictures.picture(server.icon) {
            framed { Image(decorative: picture, scale: scale).resizable().interpolation(.high).scaledToFit() }
        } else if let project = app.project(called: server.title) {
            ProjectTile(project, size: side)
        } else if server.icon.hasPrefix("https://"), let url = URL(string: server.icon) {
            AsyncImage(url: url, transaction: .init(animation: Moves.light)) { phase in
                if let image = phase.image { framed { image.resizable().interpolation(.high).scaledToFit() } } else { sign }
            }
        } else { sign }
    }

    private var sign: some View { TechIcon(name: server.title.lowercased(), symbol: server.isRemote ? "globe" : "terminal", size: size) }

    private func framed(@ViewBuilder _ picture: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.27, style: .continuous)
        // White, for most of them are drawn for it and clear around their sign.
        return picture().frame(width: side, height: side).background(.white).clipShape(shape)
            .overlay { shape.strokeBorder(theme.hairline, lineWidth: 1 / scale) }.accessibilityHidden(true)
    }
}

/// Pictures that came as they are, each decoded once.
@MainActor
private enum KitPictures {
    private static var known: [String: CGImage] = [:]

    static func picture(_ said: String) -> CGImage? {
        let start = "data:image/png;base64,"
        guard said.hasPrefix(start) else { return nil }
        if let it = known[said] { return it }
        guard let data = Data(base64Encoded: String(said.dropFirst(start.count))), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        known[said] = CGImageSourceCreateImageAtIndex(source, 0, nil)
        return known[said]
    }
}

extension KitServer: Identifiable {
    public var id: String { name }

    /// Those that bring the most along come first, and those that do not work last.
    fileprivate var rank: (Int, Int, String) { (-skills.count, state == .ready ? 0 : 1, title.lowercased()) }

    /// How much it brings along.
    var brings: Text? {
        switch (tools, skills.count) {
        case (0, 0): nil
        case (let tools, 0): Text("\(tools) tools")
        case (let tools, let skills): Text(verbatim: [String(localized: "\(tools) tools"), String(localized: "\(skills) skills")].formatted(.list(type: .and, width: .narrow)))
        }
    }

    /// What there is to say or to do about it. Nil: nobody knows more than where it is.
    var sign: Sign? {
        switch state {
        case .ready: Sign(brings ?? Text("Connected"), "checkmark.circle", .green)
        case .unknown: isConnector ? Sign(Text("From your account at claude.ai"), "person.crop.circle", .gray) : nil
        default: state.sign(missing: places.flatMap(\.missing))
        }
    }
}

extension KitState {
    func sign(missing: [String]) -> Sign {
        switch self {
        case .unknown: Sign(Text("Not started yet"), "circle.dashed", .gray)
        case .ready: Sign(Text("Connected"), "checkmark.circle", .green)
        case .signIn: Sign(Text("Wants you to sign in"), "person.badge.key", .amber)
        case .missing: Sign(Text("Needs \(Set(missing).sorted().joined(separator: ", "))"), "key", .amber)
        case .own: Sign(Text("Another one has this name"), "exclamationmark.triangle", .amber)
        case .failed: Sign(Text("Did not start"), "exclamationmark.triangle", .red)
        }
    }
}

/// What a line of a sheet says at its end, as a button.
private struct AtEnd: ViewModifier {
    func body(content: Content) -> some View { content.labelStyle(.titleOnly).buttonStyle(.quiet).buttonBorderShape(.capsule).font(.app(.footnote, .medium)) }
}

/// One server: what it brings, where it is, how it stands there, and what can be done with it.
private struct KitServerSheet: View {
    var name: String
    var scope: KitScope
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    /// As it was last, for it goes by another name when it is taken over.
    @State private var last: KitServer?

    var body: some View {
        let now = app.kit.value.flatMap { kit in kitView(kit: kit, scope: scope).servers.first { $0.names.contains(name) } } ?? last
        SheetPage(Text(verbatim: now?.title ?? name), leaves: .close) { if let now { about(now) } }
            .onChange(of: now, initial: true) { last = now }
    }

    @ViewBuilder
    private func about(_ server: KitServer) -> some View {
        HStack(spacing: Space.gap) {
            KitMark(server: server, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let sign = server.sign { sign }
                }
                .font(.app(.footnote)).oneLine()
                if !server.line.isEmpty { Text(verbatim: server.line).font(.code(.footnote)).foregroundStyle(theme.ink).lineLimit(3).textSelection(.enabled) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.margin).card()
        ShortSection("Skills it brings", items: server.skills, most: 6, texts: { [$0.name, $0.about] }) { skill in
            Row(title: Text(verbatim: skill.name)) { WorkIcon(symbol: "sparkles", tint: Hue.blue.tint, size: Space.icon) } detail: {
                if !skill.about.isEmpty { Text(verbatim: skill.about).oneLine().help(Text(verbatim: skill.about)) }
            } end: {} under: {}
        }
        RowSection("Where it is") {
            ForEach(together(server.places)) { it in
                let place = it.place
                MachineRow(id: place.machine, endsInControl: place.state == .own) { place.state.sign(missing: place.missing).oneLine().help(Text(verbatim: place.problem)) } end: {
                    HStack(spacing: 10) {
                        if place.state == .own, let shared = server.shared {
                            Act("Use the shared one", symbol: "arrow.triangle.2.circlepath", question: "Use the shared one on this machine? What is there now is kept in a copy.") {
                                try await app.changeKit(.replaceKit(machine: place.machine, names: [shared.name]))
                            }
                            .modifier(AtEnd())
                        }
                        ForEach(it.providers, id: \.self) { provider in
                            if let tech = Tech(provider) { TechMark(tech: tech, size: 14).help(Text(verbatim: ProviderLook.name(provider))).accessibilityLabel(Text(verbatim: ProviderLook.name(provider))) }
                        }
                    }
                }
            }
        }
        ForEach(help(server), id: \.key) { Text($0).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).textSelection(.enabled).padding(.horizontal, Ground.isTable ? 0 : Space.margin) }
        if let shared = server.shared {
            RowSection("The shared list") {
                NavigationLink { KitServerForm(server: shared) } label: { Row(title: Text("Edit"), way: .on) { WorkIcon(symbol: "pencil", tint: Hue.gray.tint, size: Space.icon) } detail: {} end: {} under: {} }.buttonStyle(Pressable())
                Row(title: Text("Remove"), endsInControl: true) { WorkIcon(symbol: "trash", tint: Hue.red.tint, size: Space.icon) } detail: {} end: {
                    Act("Remove", symbol: "trash", role: .destructive, question: "Remove \(server.title) from all agents?") {
                        try await app.changeKit(.removeServer(name: shared.name))
                        dismiss()
                    }
                    .modifier(AtEnd())
                } under: {}
            }
        } else if let offer = server.offer {
            RowSection("The shared list") {
                Row(title: server.isConnector ? Text("Give it to Codex too") : Text("Give it to all agents"), endsInControl: true) { WorkIcon(symbol: "arrow.triangle.branch", tint: Hue.blue.tint, size: Space.icon) } detail: {
                    (server.isConnector ? Text("Claude keeps its connector, Codex signs in by itself") : Text("On every machine, in Claude Code and Codex")).oneLine()
                } end: {
                    Act("Add", symbol: "plus") { try await app.changeKit(.putServer(server: offer, was: "")) }.modifier(AtEnd())
                } under: {}
            }
        }
    }

    /// A machine on which it stands the same with all programs is one line.
    private func together(_ places: [KitPlace]) -> [Together] {
        places.reduce(into: []) { all, place in
            if let at = all.firstIndex(where: { $0.place.machine == place.machine && $0.place.state == place.state && $0.place.problem == place.problem }) { all[at].providers.append(place.provider) } else {
                all.append(Together(place: place, providers: [place.provider]))
            }
        }
    }

    private struct Together: Identifiable {
        var place: KitPlace
        var providers: [String]
        var id: String { "\(place.machine) \(providers.first ?? "")" }
    }

    private func help(_ server: KitServer) -> [LocalizedStringResource] {
        var all: [LocalizedStringResource] = []
        let signsIn = server.places.filter { $0.state == .signIn }.map(\.provider)
        if signsIn.contains("claude") { all.append(server.isConnector ? "Connect it in the settings of claude.ai." : "Type /mcp in Claude Code on that machine and sign in there. Your login stays with it.") }
        if signsIn.contains("codex") { all.append("For Codex, run codex mcp login \(server.name) in the terminal of that machine.") }
        switch server.state {
        case .missing: all.append("Write NAME=value into ~/.config/touchstone/tools.env on that machine, readable by you alone (chmod 600).")
        case .failed: all.append("Claude Code could not start it the last time. Try its command in the terminal of that machine.")
        case .unknown, .ready, .own, .signIn: break
        }
        return all
    }
}

/// A machine with what is said about something on it.
private struct MachineRow<Detail: View, End: View>: View {
    var id: String
    var endsInControl = false
    @ViewBuilder var detail: Detail
    @ViewBuilder var end: End
    @Environment(AppModel.self) private var app

    var body: some View {
        let machine = app.control.value?.machines.first { $0.id == id }
        Row(title: Text(verbatim: machine?.name ?? id), endsInControl: endsInControl) {
            if let machine { MachineIcon(machine: machine) } else { WorkIcon(symbol: "desktopcomputer", tint: Hue.gray.tint, size: Space.icon) }
        } detail: { detail } end: { end } under: {}
    }
}

/// One skill: what it is for, where it is, and whether all share it.
private struct KitSkillSheet: View {
    var name: String
    var scope: KitScope
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SheetPage(Text(verbatim: name), leaves: .close) {
            if let skill = app.kit.value.flatMap({ kit in kitView(kit: kit, scope: scope).skills.first { $0.name == name } }) { about(skill) }
        }
    }

    @ViewBuilder
    private func about(_ skill: KitSkill) -> some View {
        if !skill.about.isEmpty {
            Text(verbatim: skill.about).font(.app(.callout)).foregroundStyle(theme.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Space.margin).card()
        }
        RowSection("Where it is") {
            ForEach(skill.machines + skill.differs.filter { !skill.machines.contains($0) }, id: \.self) { machine in
                let differs = skill.differs.contains(machine)
                MachineRow(id: machine, endsInControl: differs) {
                    if differs { Sign(Text("Another version"), "exclamationmark.triangle", .amber) } else if skill.isShared { Sign(Text("The shared one"), "checkmark.circle", .green) } else { Marks(providers: skill.providers) }
                } end: {
                    if differs {
                        Act("Use the shared one", symbol: "arrow.triangle.2.circlepath", question: "Use the shared one on this machine? What is there now is kept in a copy.") {
                            try await app.changeKit(.replaceKit(machine: machine, names: [skill.name]))
                        }
                        .modifier(AtEnd())
                    }
                }
            }
        }
        if !skill.keptBy.isEmpty {
            Text("Something else keeps it up to date, from \(skill.keptBy)").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).textSelection(.enabled).padding(.horizontal, Ground.isTable ? 0 : Space.margin)
        } else {
            if skill.hasVersions { Text("Claude Code and Codex have different versions of it on one machine. The one of Claude Code is kept.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(.horizontal, Ground.isTable ? 0 : Space.margin) }
            RowSection("The shared list") {
                if skill.isShared {
                    Row(title: Text("No longer share it"), endsInControl: true) { WorkIcon(symbol: "trash", tint: Hue.red.tint, size: Space.icon) } detail: { Text("A copy stays on each machine, aside").oneLine() } end: {
                        Act("Remove", symbol: "trash", role: .destructive, question: "Remove \(skill.name) from all agents?") { try await app.changeKit(.leaveSkills(names: [skill.name])) }.modifier(AtEnd())
                    } under: {}
                } else if !skill.source.isEmpty {
                    Row(title: Text("Give it to all agents"), endsInControl: true) { WorkIcon(symbol: "arrow.triangle.branch", tint: Hue.blue.tint, size: Space.icon) } detail: { Text("On every machine, in Claude Code and Codex").oneLine() } end: {
                        Act("Share it", symbol: "plus") { try await app.changeKit(.takeSkills(machine: skill.source, names: [skill.name])) }.modifier(AtEnd())
                    } under: {}
                }
            }
        }
    }
}

/// What would be shared, before anything on a machine is touched.
private struct KitTakeSheet: View {
    var all: [KitTake]
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var left: Set<String> = []

    var body: some View {
        let chosen = all.map { KitTake(machine: $0.machine, names: $0.names.filter { !left.contains($0) }) }.filter { !$0.names.isEmpty }
        DraftForm(title: "Share skills", action: "Share \(chosen.map(\.names.count).reduce(0, +))", canSend: !chosen.isEmpty) {
            for each in chosen { try await app.changeKit(.takeSkills(machine: each.machine, names: each.names)) }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                fact("square.stack.3d.up", "They are kept once, in the settings of Touchstone.")
                fact("link", "Claude Code and Codex on every machine get them from there.")
                fact("archivebox", "The folders of now are moved to ~/.local/state/touchstone/before, and not deleted.")
                fact("exclamationmark.triangle", "Where a machine has another version, it stays until you say so there.")
            }
            .padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading).card()
            ForEach(all, id: \.machine) { each in
                RowSection("From \(app.control.value?.machines.first { $0.id == each.machine }?.name ?? each.machine)") {
                    ForEach(each.names, id: \.self) { name in
                        Row(title: Text(verbatim: name), endsInControl: true) { TechIcon(name: name, symbol: "sparkles", size: Space.icon) } detail: {} end: {
                            Toggle(isOn: Binding { !left.contains(name) } set: { if $0 { left.remove(name) } else { left.insert(name) } }) { Text(verbatim: name) }.labelsHidden()
                        } under: {}
                    }
                }
            }
        }
    }

    private func fact(_ symbol: String, _ words: LocalizedStringResource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(theme.secondaryInk).frame(width: 18)
            Text(words).foregroundStyle(theme.ink)
        }
        .font(.app(.footnote))
    }
}

/// A server of the shared list, new or changed. It asks for names of variables and never for a key.
struct KitServerForm: View {
    var server: McpServer?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var isRemote: Bool
    @State private var name: String
    @State private var command: String
    @State private var url: String
    @State private var variables: String
    @State private var bearer: String

    init(server: McpServer? = nil) {
        self.server = server
        _isRemote = State(initialValue: server?.command.isEmpty ?? true)
        _name = State(initialValue: server?.name ?? "")
        _command = State(initialValue: server.map { commandLine(server: $0) } ?? "")
        _url = State(initialValue: server?.url ?? "")
        _variables = State(initialValue: server?.variables.joined(separator: " ") ?? "")
        _bearer = State(initialValue: server?.bearer ?? "")
    }

    var body: some View {
        DraftForm(title: server == nil ? "New MCP server" : "Change the MCP server", action: server == nil ? "Add" : "Save", canSend: made != nil) {
            guard let made else { return }
            try await app.changeKit(.putServer(server: made, was: server?.name ?? ""))
        } content: {
            PageTabs(selection: $isRemote, choices: [.init(value: true, name: "Address", symbol: "globe"), .init(value: false, name: "Command", symbol: "terminal")])
            VStack(spacing: 0) {
                line("Name") { TextField(text: $name, prompt: Text(verbatim: "docs")) { Text("Name") } }
                Between()
                if isRemote {
                    line("Address") { TextField(text: $url, prompt: Text(verbatim: "https://docs.example/mcp")) { Text("Address") } }
                    Between()
                    line("Variable with the token") { TextField("None", text: $bearer) }
                } else {
                    line("Command") { TextField(text: $command, prompt: Text(verbatim: "npx -y browser-mcp")) { Text("Command") } }
                    Between()
                    line("Variables it needs") { TextField("None", text: $variables) }
                }
            }
            .rows()
            Text("Only the names of variables, never a key. Their values stand in ~/.config/touchstone/tools.env on each machine.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(.horizontal, Ground.isTable ? 0 : Space.margin)
        }
    }

    private func line(_ title: LocalizedStringResource, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(theme.secondaryInk).fixedSize()
            field().multilineTextAlignment(.trailing).fontWeight(.semibold).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).accessibilityElement(children: .combine)
    }

    /// Nil as long as something is missing.
    private var made: McpServer? {
        func plain(_ words: String) -> String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !plain(name).isEmpty else { return nil }
        if isRemote { return plain(url).isEmpty ? nil : McpServer(name: plain(name), command: "", args: [], url: plain(url), variables: [], bearer: plain(bearer)) }
        guard let words = commandWords(line: command), let first = words.first else { return nil }
        return McpServer(name: plain(name), command: first, args: Array(words.dropFirst()), url: "", variables: variables.split { $0 == "," || $0.isWhitespace }.map(String.init), bearer: "")
    }
}

extension KitSkill: Identifiable { public var id: String { name } }
extension KitAbout: Identifiable { public var id: String { name } }
