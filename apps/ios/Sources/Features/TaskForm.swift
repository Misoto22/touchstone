import MisotoComponents
import MisotoTheme
import SwiftUI

/// Where a task is written: what is to be done, and in which project.
struct TaskForm: View {
    /// Nil where the writer has to choose.
    var project: String?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var text = ""
    /// What the writer chose, before that the first.
    @State private var choice: String?
    @FocusState private var isWriting: Bool
    /// As the service allows.
    private static let longest = 4000

    var body: some View {
        let places = places
        if places.isEmpty { Closed() } else {
            DraftForm(title: "New task", action: "Set the task", symbol: "arrow.up", canSend: canSend, send: { try await app.setTask(words, in: repository) }) {
                TextField("What is to be done?", text: $text, axis: .vertical)
                    .font(.app(.body)).foregroundStyle(theme.ink).lineLimit(6...).focused($isWriting)
                    .writing()
                Text("It is checked like any other change, and comes back as a pull request.")
                    .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            } choice: {
                chooser(places)
            }
            .interactiveDismissDisabled(!text.isEmpty)
            .onAppear {
                isWriting = true
                // Settled now: which project comes first changes while somebody writes.
                choice = choice ?? places.first?.repository.repository
            }
        }
    }

    private var places: [(project: String, repository: Repository)] { app.workplaces.filter { project == nil || $0.project == project } }
    private var repository: String { choice ?? "" }
    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !words.isEmpty && words.unicodeScalars.count <= Self.longest && !repository.isEmpty }

    private func chooser(_ places: [(project: String, repository: Repository)]) -> some View {
        Menu {
            Picker("Project", selection: Binding { repository } set: { choice = $0 }) {
                ForEach(places, id: \.repository.id) { place in
                    Label { Text(verbatim: name(place)) } icon: { app.icons.small(place.repository.repository) }.tag(place.repository.repository)
                }
            }
        } label: {
            Chooser(isOpen: places.count > 1) {
                if let chosen = places.first(where: { $0.repository.repository == repository }) {
                    ProjectTile(chosen.repository, size: Chooser<EmptyView>.mark)
                    Text(verbatim: name(chosen)).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                }
            }
        }
        .disabled(places.count == 1)
    }

    private func name(_ place: (project: String, repository: Repository)) -> String {
        place.project == place.repository.name ? place.project : "\(place.project) / \(place.repository.name)"
    }
}

/// No project lets the app set anything.
private struct Closed: View {
    var body: some View {
        EmptyScene {
            Label("No tasks can be set here", systemImage: "text.badge.xmark")
        } words: {
            Text("Set the project up with touchstone init, and add \(Text(verbatim: "app = [\"read\", \"task\"]").monospaced()) to [permissions] in its touchstone.toml.")
        }
    }
}

/// Every agent that can be sent off now, by project.
struct RunForm: View {
    var project: String?
    @Environment(\.isFirst) private var isFirst
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let places = app.workplaces.filter { project == nil || $0.project == project }
        if places.isEmpty { Closed() } else {
            SheetPage(Text("Run an agent"), leaves: isFirst ? .cancel : nil) {
                    ForEach(places, id: \.repository.id) { place in
                        RowSection("\(place.repository.name)") {
                            ForEach(place.repository.agents.filter { ![Run.request, Run.upgrade].contains($0.name) }, id: \.name) { agent in row(agent.name, in: place.repository) }
                        }
                    }
            }
        }
    }

    private func row(_ agent: String, in place: Repository) -> some View {
        let isRunning = place.runs.contains { $0.loop == agent && $0.isRunning }, isQueued = place.tasks.contains { $0.loop == agent }
        return Row(title: AgentLook(agent).title, endsInControl: true) {
            AgentIcon(name: agent)
        } detail: {
            if isRunning { Text("Running").foregroundStyle(Hue.blue.words) } else if isQueued { Text("Queued") }
        } end: {
            if !isRunning, !isQueued {
                Act("Run now", symbol: "play.fill") { try await app.setTask("", agent: agent, in: place.repository) }
                    .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
            }
        } under: {
        }
    }
}
