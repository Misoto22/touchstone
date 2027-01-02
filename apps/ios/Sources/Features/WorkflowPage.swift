import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One run of a workflow: how it stands, what waits for what, and the same on one clock. What is chosen opens beneath.
struct WorkflowPage: View {
    enum Look: Hashable, Sendable { case graph, clock }

    var repository: String
    var id: Int
    @Environment(AppModel.self) private var app
    @State private var told: CiJobs?
    @State private var trouble: Trouble?
    @State private var look = Look.graph
    @State private var chosen: String?
    /// What is wrong opens by itself, but only once.
    @State private var hasOpened = false

    private var flow: Workflow? { app.workflow(id, in: repository) }
    private var isGoing: Bool { flow?.isGoing ?? told?.graph.nodes.contains(where: \.isOpen) ?? true }

    var body: some View {
        SidePages(
            selection: $look,
            choices: [.init(value: .graph, name: "Graph", symbol: "point.topleft.down.to.point.bottomright.curvepath"), .init(value: .clock, name: "Clock", symbol: "chart.bar.xaxis")],
            refresh: read
        ) { look in
            if let flow { RunHead(flow: flow, repository: repository, due: told?.graph.due, isWaiting: told?.graph.nodes.contains { $0.state == .waiting } == true, read: read) }
            if let graph = told?.graph, !graph.nodes.isEmpty {
                switch look {
                case .graph: JobGraph(graph: graph, chosen: $chosen)
                case .clock: JobClock(graph: graph, chosen: $chosen)
                }
                if let node = graph.nodes.first(where: { $0.key == chosen }) {
                    JobDetail(node: node, run: id, repository: repository).id(node.key).transition(.opacity.combined(with: .offset(y: 10)))
                }
            } else if told?.jobs?.isEmpty == true {
                EmptyScene("No machine has taken a job yet", systemImage: "clock", description: Text("Jobs show here as soon as GitHub hands them out"))
            } else {
                Pending(trouble: trouble)
            }
        }
        .named(Text(verbatim: flow?.name ?? "CI"))
        .toolbar {
            if let flow { BarItem { if flow.isGoing { CancelRun(repository: repository, run: id) } else { RunAgain(repository: repository, run: id, isAll: true) } } }
            if let flow { BarItem { Link(destination: flow.url) { Label("Open on GitHub", systemImage: "arrow.up.right") } } }
        }
        .keepsReading(every: { isGoing ? 3 : 30 }, read)
        .keepsReading(every: { isGoing ? 5 : 60 }) { await app.readProjects() }
        .follows(.helpers, .talks)
    }

    private func read() async {
        do {
            guard let news = try await app.client?.jobs(of: id, in: repository) else { return }
            if news.jobs != nil {
                // A job moves by itself when its state changes. All sixty at once would be made anew for each picture of it.
                let isSame = told?.graph.nodes.map(\.key) == news.graph.nodes.map(\.key)
                if news.graph != told?.graph { withAnimation(told == nil || (isSame && look == .graph) ? nil : Moves.news) { told = news } }
                if !hasOpened {
                    (hasOpened, chosen) = (true, news.graph.nodes.first { $0.state == .failed || $0.state == .unstarted }?.key)
                }
            }
            trouble = news.jobs == nil && !news.problem.isEmpty ? .Told(problem: news.problem) : nil
        } catch { if !Task.isCancelled { trouble = Trouble(error) } }
    }
}

extension AppModel {
    func workflow(_ id: Int, in repository: String) -> Workflow? {
        projects.value?.lazy.flatMap(\.repositories).first { $0.repository == repository }?.actions.workflows?.first { $0.id == id }
    }
}

/// What the run is about, how far it is, and where it failed what helps.
private struct RunHead: View {
    var flow: Workflow
    var repository: String
    var due: Date?
    /// An environment in it asks before it is used.
    var isWaiting: Bool
    var read: () async -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Space.margin) {
            HStack(alignment: .top, spacing: Space.gap) {
                WorkIcon(symbol: flow.state.symbol, tint: flow.state.hue.tint, size: Space.icon).contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: Headline(flow.title).words).font(.app(.headline)).foregroundStyle(theme.ink).lineLimit(3)
                    Text("\(Text(flow.state.title)) · \(flow.branch)").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1)
                }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: flow.isGoing ? 1 : 3600)) { now in
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(verbatim: length((flow.finished ?? now.date).timeIntervalSince(flow.started))).font(.app(.title3)).foregroundStyle(theme.ink)
                        if flow.isGoing, let due, due > now.date { Text("about \(length(due.timeIntervalSince(now.date))) left").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) } else if !flow.isGoing {
                            Text(verbatim: ago(flow.finished ?? flow.started, at: now.date)).font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                        }
                    }
                    .monospacedDigit()
                }
            }
            if isWaiting { Approval(repository: repository, run: flow.id, read: read).transition(.opacity) }
            if flow.state == .failed || flow.state == .unstarted { WhatHelps(flow: flow, repository: repository) }
        }
    }
}
