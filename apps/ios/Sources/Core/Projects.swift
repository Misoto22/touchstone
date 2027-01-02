import Foundation

// What the pages ask of projects besides what the core has worked out already.

extension Project: Identifiable {
    public var id: String { name }
    var isWatched: Bool { repositories.contains(where: \.watched) }
    var isMain: Bool { shelf != .side && shelf != .hidden }
    var goingWorkflows: [Workflow] { repositories.flatMap(\.goingWorkflows) }
    var failing: [Workflow] { repositories.flatMap(\.failing) }
    /// The latest run of each workflow of each repository, newest first.
    var latestWorkflows: [Workflow] { repositories.flatMap(\.latestWorkflows).sorted { $0.started > $1.started } }
    /// Pull requests that wait for a person at the terminal.
    var toDecide: [Pull] { repositories.flatMap(\.pulls).filter(\.decide) }
    var running: [Work] { agents.flatMap(\.running) }
    /// The latest run of any agent.
    var latest: Work? { agents.compactMap(\.latest).max { $0.run.started < $1.run.started } }
    /// The latest version of any of its repositories.
    var release: DevelopmentRelease? { repositories.compactMap(\.development?.release).max { $0.published < $1.published } }
    var lastCommit: Date? { repositories.compactMap { $0.development?.commits.first?.at }.max() }
    /// The repository that something is about, by `owner/name`.
    func repository(_ name: String) -> Repository? { repositories.first { $0.repository == name } }
}

extension [Project] {
    /// Who uses something of a project, and what.
    func using(_ project: String) -> [(project: Project, needs: [Need])] {
        compactMap { each in
            let needs = (each.needs ?? []).filter { $0.on == project }
            return needs.isEmpty || each.name == project ? nil : (each, needs)
        }
    }

    /// Those that ask for their owner, the most pressing first.
    func needing(_ outlook: Outlook) -> [Project] { outlook.needing.compactMap { name in first { $0.name == name } } }
}

extension Repository: Identifiable {
    public var id: String { repository }
    var goingWorkflows: [Workflow] { (actions.workflows ?? []).filter(\.isGoing) }
    /// GitHub does not look for known holes here, so that none are told.
    var isUnguarded: Bool { development?.guarded == false }
    var released: Date { development?.release?.published ?? .distantPast }
    /// Updates can be merged from here, by the agent that looks after packages.
    var canUpgrade: Bool { takesTasks && merges == true }
    /// An update that somebody asked for, as far as the app knows.
    func isAsked(_ change: Change) -> Bool { tasks.contains { $0.loop == Run.upgrade && $0.text == String(change.number) } }
    /// The update that closes a hole, where one is proposed.
    func remedy(for hole: Hole) -> Change? { updates.first { $0.update?.package.lowercased() == hole.package.lowercased() } }
}

extension Development {
    var release: DevelopmentRelease? { releases.first }
}

extension Run: Identifiable {
    /// What runs for a person's own request go by.
    static let request = "task"
    /// What brings packages up to date goes by.
    static let upgrade = "upgrade"

    var isRunning: Bool { outcome == nil }
    var current: Stage? { stages.first { $0.state == .running } }
    var seconds: Double? { finished.map { $0.timeIntervalSince(started) } }
    var tokens: Int { stages.compactMap(\.tokens).reduce(0, +) }
    func clock(at now: Date) -> RunClock { runClock(run: self, now: now) }
}

extension Workflow: Identifiable {
    var isGoing: Bool { finished == nil && (state == .queued || state == .running) }
    /// An estimate that has gone by is none.
    func end(at now: Date) -> Date? { due.flatMap { $0 > now ? $0 : nil } }
}

extension Work: Identifiable { public var id: String { run.id } }

extension Agent: Identifiable {
    public var id: String { name }
    var running: [Work] { work.filter(\.run.isRunning) }
    /// The one that says how it stands.
    var latest: Work? { running.first ?? work.first }
}

extension Going: Identifiable {
    init(_ run: Run, place: String, repositories: [String] = []) {
        self.init(id: run.id, place: place, repositories: repositories, source: .run(run), activity: run.activity, started: run.started, share: nil)
    }

    func share(at now: Date) -> Double? { if case .run(let run) = source { run.clock(at: now).share } else { share } }
}

extension ListedRun: Identifiable { public var id: String { run.id } }
extension RepositorySubject: Identifiable {}
extension QueuedTask: Identifiable {}
extension Ended: Identifiable {}
extension CiJob: Identifiable {
    func seconds(at now: Date) -> Double? { started.map { max((finished ?? now).timeIntervalSince($0), 0) } }
}
extension Matter: Identifiable {}
extension Hole: Identifiable { public var id: String { package } }
extension Need: Identifiable { public var id: String { "\(repository) \(to) \(kind) \(name)" } }

extension Staff {
    enum Role: String, CaseIterable, Identifiable {
        case author, reviewer, scout, spare
        var id: Self { self }
    }

    subscript(role: Role) -> Choice? {
        switch role {
        case .author: author
        case .reviewer: reviewer
        case .scout: scout
        case .spare: spare
        }
    }
}

extension Outlook {
    /// Before anything was read.
    static let none = Outlook(matters: [], needing: [], working: 0, unknown: 0, allowance: [], events: [], known: [])

    /// What is left of each window that still lasts.
    func allowance(at now: Date) -> [Allowance] { allowance.filter { $0.until > now } }
}

extension Headline {
    init(_ title: String) { self = headline(title: title) }
}

extension GraphEdge: Identifiable { public var id: String { "\(from) \(to)" } }

extension Activity {
    /// Work on the code itself, or what brings it out and keeps it running.
    enum Category { case development, operations }

    var category: Category {
        switch self {
        case .reading, .writing, .testing, .reviewing, .talking: .development
        case .proposing, .checking, .deploying, .upgrading, .building, .starting, .installing, .linting, .scanning, .packing, .browsing, .releasing: .operations
        }
    }
}
