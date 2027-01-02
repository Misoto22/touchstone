import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// GitHub Actions of a project: how they went lately, then each workflow, what failed or goes on before the rest.
struct Checks: View {
    var project: Project
    var title: LocalizedStringResource = "Workflows"
    /// Of its rows, at most, with a way to the page that has all. Nil on that page.
    var most: Int?
    var at: Date
    @Environment(\.misotoTheme) private var theme

    private struct Flow: Identifiable {
        var place: Repository
        var workflow: Workflow
        var id: Int { workflow.id }
    }

    var body: some View {
        let flows = project.repositories.flatMap { place in
            (place.goingWorkflows + place.latestWorkflows.filter { !$0.isGoing }).map { Flow(place: place, workflow: $0) }
        }
        let order = flows.filter { !isCalm($0) } + flows.filter(isCalm)
        let shown = most.map { order.count <= $0 + 1 ? order : Array(order.prefix($0)) } ?? order
        let actions = project.actions
        RowSection(title, note: actions.past.isEmpty ? nil : Text("last \(actions.past.count) runs"), inset: Ground.sign + Space.gap) {
            if actions.past.count > 2 {
                WorkflowColumns(actions: actions, at: at, most: 24, width: 7, fills: true).frame(height: 44)
                    .padding(.horizontal, Space.margin - 4).padding(.vertical, 14)
            }
            if flows.isEmpty {
                ActionsState(project: project, at: at).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                    .padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(shown) { flow in
                NavigationLink(value: Place.workflow(flow.workflow.id, in: flow.place.repository)) { row(flow.workflow, flow.place) }.buttonStyle(Pressable())
            }
            if shown.count < order.count {
                NavigationLink(value: Place.topic(.checks, project: project.name)) { AllLine(count: order.count) }.buttonStyle(Pressable())
            }
        }
    }

    private func isCalm(_ flow: Flow) -> Bool { flow.workflow.state == .passed || flow.workflow.state == .cancelled }

    private func row(_ workflow: Workflow, _ place: Repository) -> some View {
        Row(title: Text(verbatim: workflow.name), minHeight: 0) {
            TechIcon(name: "actions", symbol: "checklist", size: Ground.sign)
                .overlay(alignment: .bottomTrailing) { Circle().fill(workflow.state.hue.tint.ink).frame(width: 9, height: 9).overlay { Circle().strokeBorder(theme.colors.surface, lineWidth: 1.5).padding(-1.5) }.offset(x: 2, y: 2) }
        } detail: {
            (workflow.isGoing && !workflow.step.isEmpty ? Text(verbatim: workflow.step) : Text(workflow.state.title)).of(place, in: project).oneLine()
        } end: {
            if workflow.isGoing, let share = workflow.share { EndShare(share: share) } else {
                When(date: workflow.finished ?? workflow.started, at: at)
            }
        } under: {
        }
    }
}

/// When a version came out, and what it lacks.
struct Since: View {
    var release: DevelopmentRelease
    var at: Date

    var body: some View {
        if let since = release.since, since > 0 {
            Text("\(ago(release.published, at: at)) · \(since) unreleased").oneLine()
        } else {
            Text("Released \(ago(release.published, at: at))").oneLine()
        }
    }
}

/// When something was, small, at the end of a row.
struct When: View {
    var date: Date
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View { Text(verbatim: ago(date, at: at)).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize() }
}
