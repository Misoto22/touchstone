import MisotoComponents
import MisotoTheme
import SwiftUI

/// What is being built, from the plan to the merge, how fast, and which agents build it.
struct ProjectDev: View {
    var project: Project
    var at: Date

    var body: some View {
        WayToMerge(project: project, at: at)
        GoingOn(going: project.going.filter { if case .run = $0.source { true } else { false } }, showsScene: false, at: at)
        TaskQueue(projects: [project], namesProject: false, at: at)
        Goals(project: project, at: at)
        Pace(weeks: project.weeks)
        ProjectFiles(project: project.name)
        let agents = project.staff(.dev)
        if project.agents.contains(where: \.isSetUp) {
            if !agents.isEmpty { RowSection("Agents") { AgentRows(agents: agents, project: project.name, at: at) } }
        } else { AgentSetup(project: project) }
    }
}

/// What the work leads to: milestones, and the next version.
private struct Goals: View {
    var project: Project
    var at: Date

    var body: some View {
        let stones = project.repositories.compactMap(\.development).flatMap(\.milestones).filter { $0.done < 1 }
        if !stones.isEmpty || project.release != nil {
            RowSection("Progress") {
                ForEach(stones.prefix(2), id: \.url) { stone in
                    Link(destination: stone.url) {
                        line(Text(verbatim: stone.title), "flag", stone.due.map { Text("Due \($0.formatted(.dateTime.month().day()))") } ?? Text("Milestone"), share: stone.done)
                    }
                    .buttonStyle(Pressable())
                }
                if let release = project.release {
                    let waiting = project.repositories.reduce(0) { $0 + $1.unreleased }
                    NavigationLink(value: Place.list(.releases, project: project.name)) {
                        line(Text("Release \(release.version)"), "tag", waiting > 0 ? Text("\(ago(release.published, at: at)) · \(waiting) commits since") : Text("\(ago(release.published, at: at)) · everything is out"))
                    }
                    .buttonStyle(Pressable())
                }
            }
        }
    }

    private func line(_ title: Text, _ symbol: String, _ detail: Text, share: Double? = nil) -> some View {
        Row(title: title, way: .on) { WorkIcon(symbol: symbol, tint: Hue.gray.tint, size: Space.icon) } detail: { detail.oneLine() } end: { if let share { EndShare(share: share) } } under: {}
    }
}
