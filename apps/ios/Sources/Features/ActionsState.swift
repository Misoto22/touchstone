import SwiftUI

/// How GitHub Actions stands in a project, in a few words.
struct ActionsState: View {
    var project: Project
    var at: Date

    var body: some View {
        let bad = project.failing
        if let first = bad.first {
            Sign(bad.count == 1 ? Text("\(first.name) failed") : Text("\(bad.count) failed"), "xmark", .red)
        } else if project.actions.workflows == nil {
            if project.actions.problem.isEmpty { Awaited(width: 120) } else { Text("GitHub did not answer") }
        } else if let going = project.goingWorkflows.first {
            Text(going.state.title)
        } else if let last = project.latestWorkflows.first {
            Sign(Text("\(Text(last.state.title)) · \(moment(last.finished ?? last.started, at: at))"), last.state.symbol, last.state.hue)
        } else {
            Text("No runs lately")
        }
    }
}
