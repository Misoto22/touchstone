import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Tasks that no run has taken up yet. They can still be taken back.
struct TaskQueue: View {
    var projects: [Project]
    var namesProject: Bool
    var at: Date
    @Environment(AppModel.self) private var app
    @State private var problem: String?

    private struct Waiting: Identifiable {
        var project: Project
        var place: Repository
        var task: QueuedTask
        var id: String { task.id }
    }

    var body: some View {
        let queued = projects.flatMap { project in project.repositories.flatMap { place in place.tasks.map { Waiting(project: project, place: place, task: $0) } } }
        if !queued.isEmpty {
            ShortSection("Queued", items: queued) { each in
                    Row(title: title(each.task), endsInControl: true) {
                        if namesProject { ProjectTile(each.project) } else { AgentIcon(name: each.task.loop) }
                    } detail: {
                        if namesProject { Text("\(each.project.name) · \(ago(each.task.created, at: at))") } else { Text(verbatim: ago(each.task.created, at: at)) }
                    } end: {
                        Button("Take back", systemImage: "xmark") {
                            Task {
                                problem = await whyRefused { try await app.withdraw(each.task.id, in: each.place.repository) }
                            }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
                    } under: {
                    }
            }
            .refusal($problem)
        }
    }
}

extension TaskQueue {
    private func title(_ task: QueuedTask) -> Text {
        if task.loop == Run.upgrade { return Text("Upgrade packages, #\(task.text)") }
        return task.text.isEmpty ? Text("Run \(AgentLook(task.loop).title) once") : Text(verbatim: task.text)
    }
}
