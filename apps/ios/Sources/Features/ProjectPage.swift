import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// One project in pages side by side: what it is, how it is built, and what keeps it running.
struct ProjectPage: View {
    var name: String
    @State var part: Place.Part
    @AppStorage(ProjectSessions.order) private var order = TalkOrder()
    @Environment(AppModel.self) private var app

    var body: some View {
        SidePages(
            selection: $part,
            choices: [
                .init(value: .overview, name: "Overview", symbol: "square.grid.2x2"), .init(value: .sessions, name: "Sessions", symbol: "bubble.left.and.bubble.right"),
                .init(value: .dev, name: "Dev", symbol: Duty.dev.symbol), .init(value: .ops, name: "Ops", symbol: Duty.ops.symbol),
            ], refresh: app.readProjects
        ) { part in
            LoadedContent(loaded: app.projects) { _, at in
                if let project = app.project(name) {
                    switch part {
                    case .overview: Overview(project: project, at: at) { part in withAnimation(Moves.room) { self.part = part } }
                    case .sessions: ProjectSessions(project: project, at: at)
                    case .dev: ProjectDev(project: project, at: at)
                    case .ops: ProjectOps(project: project, at: at)
                    }
                } else {
                    Gone()
                }
            }
        }
        .environment(\.backdrop, app.icons.tone(of: name, in: app.project(name)?.repositories.map(\.repository) ?? [])?.colour)
        .named(Text(verbatim: name))
        .toolbar {
            if part == .sessions {
                BarItem { TalkMenu(order: $order, groups: TalkOrder.Group.allCases.filter { $0 != .project }, choosesProject: false) }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            BarItem { NewButton(project: name) }
        }
        .follows(feeds)
    }

    private var feeds: [Feed] {
        switch part {
        case .overview: [.projects, .talks, .control, .conventions, .releases]
        case .sessions: [.projects, .talks, .control, .conventions]
        case .dev: [.projects]
        case .ops: [.projects, .deployed, .releases, .websites, .control, .runners, .cloudflare, .helpers, .talks, .automations]
        }
    }
}

struct Gone: View {
    var body: some View {
        EmptyScene(
            "This project is no longer shown", systemImage: "square.stack.3d.up.slash", description: Text("Its permissions may have changed."))
    }
}

/// What goes on: what comes first with its picture, and the others in a line each.
struct GoingOn: View {
    var going: [Going]
    var namesPlace = false
    /// With the picture of the first. Without it where something else is the subject of the page.
    var showsScene = true
    var at: Date
    private static let most = 3
    @State private var showsAll = false

    private var order: [Going] { going.sorted { rank($0) < rank($1) } }

    /// What can be seen to move stands on top.
    private func rank(_ one: Going) -> Int { if case .run = one.source { 0 } else { 1 } }

    var body: some View {
        if !going.isEmpty {
            let seen = showsScene ? order.prefix(Ground.scenes) : [], rest = order.dropFirst(seen.count)
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Now"), note: going.count > (Ground.saysOnlyMore ? seen.count + Self.most : 1) ? Text(going.count, format: .number) : nil)
                if !seen.isEmpty { HStack(alignment: .top, spacing: Space.gap) { ForEach(seen) { GoingCard(going: $0, namesPlace: namesPlace, at: at) } }.fixedSize(horizontal: false, vertical: true) }
                if !rest.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(rest.count <= Self.most ? Array(rest) : Array(rest.prefix(Self.most - 1))) { each in
                            if each.id != rest.first?.id { Between(inset: Space.words) }
                            GoingRow(going: each, at: at)
                        }
                        if rest.count > Self.most {
                            Between()
                            ToAll(count: going.count) { showsAll = true }
                        }
                    }
                    .rows()
                }
            }
            .navigationDestination(isPresented: $showsAll) {
                Page(name: Text("Now"), refresh: {}) { LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Space.gap, alignment: .top)], spacing: Space.gap) { ForEach(order) { GoingCard(going: $0, namesPlace: namesPlace, at: at) } } }.named("Now").opensAsPage()
            }
        }
    }
}
