import MisotoTheme
import SwiftUI

extension AppModel {
    /// The sessions of a project, the newest first. Each belongs to one project, that of its folder.
    func talks(of project: String) -> [Talk] { (talks.value?.sessions ?? []).filter { home(of: $0.project)?.name == project }.sorted { $0.updated > $1.updated } }

    /// Which side of its project a session is for, by its category. Nil where it has none yet.
    func duty(of talk: Talk) -> Duty? { talk.kind.flatMap { kind in conventions.value?.common.kinds.first { $0.name == kind } }.map { Duty($0.duty) } }
}

/// The work of a project, session by session, and where the next one begins.
struct ProjectSessions: View {
    var project: Project
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @AppStorage(Self.order) private var order = TalkOrder()
    static let order = "project.sessions.order"

    var body: some View {
        let all = app.talks(of: project.name), there = all.filter { $0.isArchived != true }, shown = there.filter { order.takes($0, in: app) }
        if Ground.writesOnPage { NewSession(project: project.name, isOnPage: true).padding(.bottom, -12) }
        if Duty.allCases.allSatisfy({ side in there.contains { app.duty(of: $0) == side } }) {
            Pills(selection: $order.side.animation(Moves.room), choices: [.init(value: nil, name: Text("All"))] + Duty.allCases.map { .init(value: $0, name: Text($0.title)) }) { Image(systemName: $0?.symbol ?? "square.stack.3d.up").font(.system(size: 13)) }
        }
        TalkGroups(talks: shown, order: order, namesProject: false, at: at)
        if shown.isEmpty, !there.isEmpty {
            HStack {
                Text("No sessions match this choice").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                Spacer(minLength: 8)
                Button("Show all") { withAnimation(Moves.room) { order = order.unfiltered } }.buttonStyle(.quiet)
            }
            .frame(minHeight: 44)
        }
        if there.isEmpty {
            if app.talks.value == nil { Pending(trouble: app.talks.trouble, minHeight: 120) } else { Text("No sessions yet").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).frame(minHeight: 44) }
        }
        let archived = all.filter { $0.isArchived == true }
        ShortSection("Archived", items: archived, most: 1, texts: { [$0.name] }) { TalkLine(talk: $0, at: at, namesProject: false) }
    }
}
