import MisotoTheme
import SwiftUI

/// What one can look for.
enum FindKind: CaseIterable {
    case all, sessions, projects, code, agents, packages, machines, actions

    var name: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .sessions: "Sessions"
        case .projects: "Projects"
        case .code: "Code"
        case .agents: "Runs"
        case .packages: "Packages"
        case .machines: "Machines"
        case .actions: "Actions"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .sessions: "bubble.left.and.bubble.right"
        case .projects: "square.stack.3d.up"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .agents: "sparkles"
        case .packages: "shippingbox"
        case .machines: "desktopcomputer"
        case .actions: "bolt"
        }
    }
}

/// Something that was found: what it is, where it belongs, and what happens when it is chosen.
struct Finding: Identifiable {
    enum Mark { case project(String), symbol(String, Hue), machine(Machine), package(String, String) }
    enum Way { case page(AppTab, [Place]), web(URL), deed(@MainActor (AppModel) -> Void) }

    var id: String
    var mark: Mark
    var title: String
    /// Where it belongs.
    var note = ""
    /// At the end of the line.
    var end = ""
    /// There is something to look at.
    var hue: Hue?
    var way: Way
}

struct FindingGroup: Identifiable {
    var title: LocalizedStringResource
    var kind: FindKind
    var items: [Finding]
    /// How many there are, of which only the first are here.
    var count: Int
    var id: String { "\(title.key)" }
}

extension AppModel {
    /// Everything that has all of the words, or, without words, what is worth a look and what one was at.
    func find(_ words: String, _ kind: FindKind = .all, at: Date = .now) -> [FindingGroup] {
        let words = words.trimmingCharacters(in: .whitespaces), isOpen = words.isEmpty, all = projects.value ?? [], most = kind == .all ? 5 : 60
        var groups: [FindingGroup] = []
        func add(_ title: LocalizedStringResource, _ of: FindKind, _ items: [Finding]) {
            guard kind == .all || kind == of, !items.isEmpty else { return }
            groups.append(.init(title: title, kind: of, items: Array(items.prefix(most)), count: items.count))
        }
        /// Those that begin with the words come first.
        func fitting<Value>(_ values: [Value], _ texts: @escaping (Value) -> [String]) -> [Value] {
            guard !isOpen else { return values }
            let fit = values.filter { texts($0).match(words) }, isFirst = { (value: Value) in texts(value).first?.lowercased().hasPrefix(words.lowercased()) == true }
            return fit.filter(isFirst) + fit.filter { !isFirst($0) }
        }
        func each<Value>(_ values: (Repository) -> [Value]) -> [(project: Project, place: Repository, value: Value)] {
            all.flatMap { project in project.repositories.flatMap { place in values(place).map { (project, place, $0) } } }
        }

        let sessions = (talks.value?.sessions ?? []).sorted { $0.updated > $1.updated }
        func session(_ talk: Talk) -> Finding {
            Finding(
                id: "session \(talk.key)", mark: talk.kind.map { .symbol(SessionKindLook($0).symbol, SessionKindLook($0).hue) } ?? .symbol("bubble.left", .gray), title: talk.name, note: talk.project, end: ago(talk.at, at: at),
                hue: seenTalks.dot(of: talk), way: .page(.sessions, [.session(talk.key)]))
        }
        if isOpen, kind == .all {
            let matters = all.flatMap(\.matters).map { matter in
                Finding(id: "matter \(matter.project) \(matter.sentence)", mark: .project(matter.project), title: matter.sentence, note: matter.project, hue: matter.hue, way: .page(.projects, [.project(matter.project), matter.way]))
            }
            add("Needs you", .all, sessions.filter(\.asks).map(session) + matters + sessions.filter { seenTalks.isNew($0) }.prefix(3).map(session))
            add("Recent", .sessions, sessions.filter { $0.isArchived != true && !$0.asks && !seenTalks.isNew($0) }.map(session))
        } else {
            add("Sessions", .sessions, fitting(sessions) { [$0.name, $0.project, $0.kind ?? "", $0.folder] }.map(session))
        }
        if !isOpen, sayings.words == words {
            add("What was said", .sessions, (sayings.found?.found ?? []).map { found in
                var one = session(found.talk)
                (one.id, one.note) = ("said \(found.talk.key)", found.places.last?.text ?? "")
                return one
            })
        }
        if !isOpen || kind == .projects {
            add("Projects", .projects, fitting(all) { [$0.name, $0.about] + $0.repositories.map(\.name) + $0.techs }.map { project in
                Finding(id: "project \(project.name)", mark: .project(project.name), title: project.name, note: project.about, hue: project.matters.first?.hue, way: .page(.projects, [.project(project.name)]))
            })
        }
        if !isOpen || kind == .code {
            add("Open pull requests", .code, fitting(each(\.changes)) { [$0.value.title, "#\($0.value.number)", $0.place.name] }.map { it in
                Finding(id: it.value.url.absoluteString, mark: .symbol("arrow.triangle.pull", .green), title: Headline(it.value.title).words, note: it.place.name, end: "#\(it.value.number)", way: .web(it.value.url))
            })
            add("Open issues", .code, fitting(each { $0.development?.issues ?? [] }) { [$0.value.title, "#\($0.value.number)", $0.place.name] }.map { it in
                Finding(id: it.value.url.absoluteString, mark: .symbol("smallcircle.filled.circle", .green), title: Headline(it.value.title).words, note: it.place.name, end: "#\(it.value.number)", way: .web(it.value.url))
            })
            add("Commits", .code, fitting(each { $0.development?.commits ?? [] }.sorted { $0.value.at > $1.value.at }) { [$0.value.title, $0.place.name] }.map { it in
                Finding(id: it.value.url.absoluteString, mark: .symbol("point.topleft.down.to.point.bottomright.curvepath", .gray), title: Headline(it.value.title).words, note: it.place.name, end: ago(it.value.at, at: at), way: .web(it.value.url))
            })
        }
        if !isOpen || kind == .agents {
            add("Runs", .agents, fitting(each(\.runs).sorted { $0.value.started > $1.value.started }) { [$0.value.title, $0.value.loop, $0.place.name] }.map { it in
                Finding(id: "run \(it.value.id)", mark: .symbol(AgentLook(it.value.loop).symbol, .gray), title: it.value.title.isEmpty ? it.value.loop : it.value.title, note: it.place.name, end: ago(it.value.started, at: at), hue: it.value.isRunning ? .blue : nil, way: .page(.agents, [.run(it.value.id)]))
            })
        }
        if !isOpen || kind == .packages {
            add("Known holes", .packages, fitting(each(\.holes)) { [$0.value.package, $0.place.name] }.map { it in
                Finding(id: "hole \(it.place.id) \(it.value.id)", mark: .package(it.value.package, it.value.ecosystem), title: it.value.package, note: it.place.name, end: String(localized: it.value.severity.title), hue: it.value.severity.hue, way: .page(.projects, [.project(it.project.name), .topic(.security, project: it.project.name)]))
            })
            add("Package updates", .packages, fitting(each(\.updates)) { [$0.value.update?.package ?? $0.value.title, $0.place.name, "#\($0.value.number)"] }.map { it in
                Finding(id: it.value.url.absoluteString, mark: .package(it.value.update?.package ?? "", it.value.update?.ecosystem ?? ""), title: it.value.update?.package ?? it.value.title, note: it.place.name, end: "#\(it.value.number)", way: .web(it.value.url))
            })
        }
        if !isOpen || kind == .machines {
            add("Machines", .machines, fitting(control.value?.machines ?? []) { [$0.name, $0.id] }.map { machine in
                Finding(id: "machine \(machine.id)", mark: .machine(machine), title: machine.name, note: machine.system, way: .page(.machines, [.machine(machine.id)]))
            })
        }
        add("Actions", .actions, fitting(Self.actions) { [$0.title] })
        return groups
    }

    private static var actions: [Finding] {
        func act(_ title: LocalizedStringResource, _ symbol: String, _ way: Finding.Way) -> Finding { Finding(id: "act \(symbol)", mark: .symbol(symbol, .gray), title: String(localized: title), way: way) }
        return [
            act("New session", "square.and.pencil", .deed { ($0.tab, $0.paths[.sessions], $0.beginsSession) = (.sessions, [], true) }),
            act("New project", "square.stack.3d.up", .deed { $0.draft = Draft(kind: .project) }),
            act("New task", "text.badge.plus", .deed { $0.draft = Draft(kind: .task) }),
            act("New automation", "clock.badge", .deed { $0.draft = Draft(kind: .automation) }),
            act("Run an agent", "play", .deed { $0.draft = Draft(kind: .run) }),
            act("Build an app", "hammer", .deed { $0.draft = Draft(kind: .build) }),
            act("Settings", "gearshape", .deed { $0.showsSettings = true }),
            act("Deployments", "globe", .page(.ops, [.deployments])),
            act("App releases", "bag", .page(.ops, [.releases])),
            act("Automations", "clock.arrow.2.circlepath", .page(.agents, [.automations])),
            act("Usage", "chart.bar.xaxis", .page(.agents, [.usage])),
            act("Skills and MCP", "puzzlepiece.extension", .page(.agents, [.kit()])),
            act("Conventions", "checkmark.shield", .page(.agents, [.conventions()])),
            act("Simulators", "iphone", .page(.machines, [.simulators])),
        ]
    }

    /// Goes where something leads that was found.
    func follow(_ finding: Finding, _ openURL: OpenURLAction) {
        switch finding.way {
        case .page(let tab, let places):
            // A session may be open already, beside this or in its own window.
            if case .session(let key) = places.last { open(key) } else { (self.tab, paths[tab], side) = (tab, places, .part) }
        case .web(let url): openURL(url)
        case .deed(let act): act(self)
        }
    }
}

struct FindingMark: View {
    var mark: Finding.Mark
    var size: CGFloat

    var body: some View {
        switch mark {
        case .project(let name): TalkTile(name: name, size: size)
        case .symbol(let symbol, let hue): Image(systemName: symbol).font(.system(size: size * 0.68)).foregroundStyle(hue.words).frame(width: size, height: size)
        case .machine(let machine): MachineIcon(machine: machine, size: size)
        case .package(let name, let source): TechIcon(name: name, source: source, symbol: "shippingbox", size: size)
        }
    }
}
