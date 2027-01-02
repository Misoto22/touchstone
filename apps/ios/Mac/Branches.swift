import SwiftUI

/// A project in the sidebar, and those of its sessions that stand under it.
struct Branch: Identifiable {
    var project: Project
    var talks: [Talk]
    /// How many it has in all.
    var count: Int
    var isOpen: Bool
    var id: String { project.id }
}

/// What the sidebar shows: every session under its project, and those of no project by themselves.
struct Branches {
    /// Where it is kept which projects the owner opened or closed, each as `+name` or `-name`.
    static let kept = "side.branches"
    /// Where it is kept which sessions stand there, and how.
    static let order = "side.order"
    private static let most = 8, each = 5
    var all: [Branch]
    /// Those that stand under no project: of no project, or all where the owner put them together by something else.
    var sections: [TalkSection]
    /// Sessions stand under their projects.
    var isTree: Bool

    /// As they stand there, one below the other.
    var talks: [Talk] { all.flatMap { $0.isOpen ? $0.talks : [] } + sections.flatMap { $0.talks.prefix($0.most) } }

    @MainActor
    init(_ app: AppModel, choices: [String], order: TalkOrder) {
        isTree = order.group == .project
        let talks = order.sorted((app.talks.value?.sessions ?? []).filter { $0.isArchived != true && order.takes($0, in: app) })
        var homes: [String: [Talk]] = [:], strays: [Talk] = [], known: [String: Project?] = [:]
        for talk in talks {
            let home = known[talk.project] ?? app.home(of: talk.project)
            known[talk.project] = .some(home)
            if let home { homes[home.name, default: []].append(talk) } else { strays.append(talk) }
        }
        // Worked on last. Without a word of the owner, these are open and the others closed.
        let latest = Set(talks.sorted { $0.updated > $1.updated }.prefix(Self.most).compactMap { known[$0.project].flatMap { $0?.name } })
        let isTree = isTree
        all = Self.projects(app, with: latest).map { project in
            let own = homes[project.name] ?? [], isOpen = isTree && (choices.contains("+" + project.name) || (latest.contains(project.name) && !choices.contains("-" + project.name)))
            let few = choices.contains("+" + project.name) ? Self.each : 3
            return Branch(project: project, talks: Array(own.prefix(own.count <= few + 1 ? own.count : few)), count: own.count, isOpen: isOpen)
        }
        sections = isTree ? (strays.isEmpty ? [] : [.init(id: "-", title: "Other folders", most: 4, talks: strays)]) : order.sections(of: talks, in: app, at: .now)
    }

    /// What needs its owner, then what is at work, then those with a session or a commit of late.
    @MainActor
    private static func projects(_ app: AppModel, with latest: Set<String>) -> [Project] {
        let all = app.projects.value ?? [], needing = all.needing(app.outlook).prefix(most - 3), known = Set(needing.map(\.name))
        func rank(_ project: Project) -> (Int, Date) { (project.isBusy ? 2 : latest.contains(project.name) ? 1 : 0, project.lastCommit ?? .distantPast) }
        let rest = all.filter { !known.contains($0.name) && ($0.isBusy || $0.isMain || latest.contains($0.name)) }.sorted { rank($0) > rank($1) }
        return Array((needing + rest).prefix(most))
    }

    /// What is kept after this project was opened or closed.
    static func turned(_ project: String, isOpen: Bool, in choices: [String]) -> [String] { choices.filter { $0.dropFirst() != project } + [(isOpen ? "+" : "-") + project] }
}

extension TalkOrder {
    /// As the sidebar begins: under their projects.
    static var side: Self { .init(group: .project) }
}
