import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Every session with an agent, on every machine: what is at work, and what was before.
struct SessionsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @AppStorage("sessions.order") private var order = TalkOrder()
    @State private var showsArchive = false

    var body: some View {
        @Bindable var app = app
        Page("Sessions", refresh: read) {
            LoadedContent(loaded: app.talks) { talks, at in
                if Ground.writesOnPage { NewSession(machine: order.machine, project: order.project.project, isOnPage: true).padding(.top, 8).padding(.bottom, -12).zIndex(1) } else { Lead(sentence: sentence(talks)) }
                MachineFilter(places: talks.environments, chosen: $order.machine)
                let all = talks.sessions.filter { order.takes($0, in: app) }
                let shown = all.filter { $0.isArchived != true }, archived = all.filter { $0.isArchived == true }
                // Nothing is said of what has not answered yet.
                let isUnread = talks.environments.contains { !$0.isKnown && $0.problem.isEmpty && (order.machine == nil || $0.machine == order.machine) }
                if shown.isEmpty { if isUnread { Pending() } else { nothing(talks, at) } }
                WaitingToBegin(waiting: talks.waiting.filter { $0.session.isEmpty && (order.machine == nil || $0.machine == order.machine) })
                TalkGroups(talks: shown, order: order, at: at)
                if !archived.isEmpty {
                    Button { showsArchive = true } label: {
                        Row(title: Text("Archived"), way: .on, minHeight: Ground.sign) { WorkIcon(symbol: "archivebox", tint: Hue.gray.tint, size: Ground.sign) } detail: {} end: { Text(archived.count, format: .number) } under: {}
                    }
                    .buttonStyle(Pressable()).rows()
                }
            }
        }
        .animation(Moves.news, value: app.talks.value?.sessions.map { [$0.isBusy, $0.asks] }).animation(Moves.room, value: order)
        .named("Sessions")
        .toolbar {
            BarItem { TalkMenu(order: $order) }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            BarItem { Button("New session", systemImage: "square.and.pencil") { app.beginsSession = true } }
        }
        .navigationDestination(isPresented: $showsArchive) { ArchivedSessions(order: order).opensAsPage() }
        .sheet(isPresented: Ground.writesOnPage ? .constant(false) : $app.beginsSession) { NewSession(machine: order.machine, project: order.project.project).asSheet() }
        .follows(.talks, .projects, .control)
        .task { if app.conventions.value == nil { await app.readConventions() } }
    }

    /// What was chosen has none. The latest of the others are a better next step than a blank page.
    @ViewBuilder private func nothing(_ talks: Talks, _ at: Date) -> some View {
        let others = talks.sessions.filter { $0.isArchived != true }.sorted { $0.updated > $1.updated }
        HStack(spacing: 12) {
            (order.isFiltered ? Text("No sessions match this choice") : Text("No sessions yet")).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
            Spacer(minLength: 8)
            if order.isFiltered { Button("Show all") { withAnimation(Moves.choice) { order = order.unfiltered } }.buttonStyle(.quiet) }
            if !Ground.writesOnPage { Button("New session", systemImage: "square.and.pencil") { app.beginsSession = true }.buttonStyle(.quiet) }
        }
        .frame(minHeight: 44)
        if order.isFiltered { ShortSection("Recent elsewhere", items: others, most: 5, texts: { [$0.name, $0.project, $0.folder] }) { TalkLine(talk: $0, at: at) } }
    }

    private func read() async { await app.renew(.talks, .projects, .control) }

    private func sentence(_ talks: Talks) -> Text {
        let busy = talks.sessions.count { $0.isBusy && $0.isArchived != true }
        return busy > 0 ? Text("\(busy) sessions at work.") : Text("No session is at work.")
    }
}

/// Those that were put away. One that somebody goes on with leaves by itself.
private struct ArchivedSessions: View {
    var order: TalkOrder
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(refresh: app.readTalks) {
            LoadedContent(loaded: app.talks) { talks, at in
                let shown = order.sorted(talks.sessions.filter { $0.isArchived == true && order.takes($0, in: app) })
                if shown.isEmpty { EmptyScene("Nothing is archived", systemImage: "archivebox") } else { RowSection("Archived", note: Text(shown.count, format: .number)) { ForEach(shown) { TalkLine(talk: $0, at: at) } } }
            }
        }
        .named("Archived")
    }
}

/// Puts a session away, or brings it back. One that is at work stays where it can be seen.
struct ArchiveButton: View {
    var talk: Talk
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let isAway = talk.isArchived == true
        Button(isAway ? "Bring back" : "Archive", systemImage: isAway ? "tray.and.arrow.up" : "archivebox") {
            Task {
                problem = await whyRefused { try await app.client?.perform(.archive(talk: talk.key, away: !isAway)) }
                await app.readTalks()
            }
        }
        .disabled(talk.isBusy)
    }
}

/// A session in a list: its project, what it is about, where it is, and who works in it.
struct TalkLine: View {
    var talk: Talk
    var at: Date
    /// Not where the project is the subject of the page.
    var namesProject = true
    @Environment(AppModel.self) private var app
    @State private var problem: String?

    var body: some View {
        NavigationLink(value: Place.session(talk.key)) {
            Row(title: Text(verbatim: talk.name)) {
                if namesProject { TalkTile(name: talk.project) } else {
                    let look = talk.kind.map(SessionKindLook.init)
                    WorkIcon(symbol: look?.symbol ?? "bubble.left", tint: (look?.hue ?? .gray).tint, size: Space.icon)
                }
            } detail: {
                HStack(spacing: 6) {
                    if let kind = talk.kind { SessionKindTag(name: kind) }
                    if talk.isBusy { Circle().fill((talk.asks ? Hue.amber : .blue).tint.ink).frame(width: 7, height: 7).breathes() }
                    if let machine = app.control.value?.machines.first(where: { $0.id == talk.machine }) { SystemMark(kind: machine.kind, size: 12) }
                    (talk.asks ? Text("Waits for your answer") : talk.isBusy ? (namesProject ? Text("Working in \(talk.project)") : Text("Working")) : Text(verbatim: "\(namesProject ? "\(talk.project) · " : "")\(ago(talk.at, at: at))")).oneLine()
                }
            } end: {
                HStack(spacing: 8) {
                    if app.seenTalks.isMuted(talk.key) { MutedSign().transition(.scale.combined(with: .opacity)) }
                    if app.seenTalks.isNew(talk) { NewDot().transition(.scale.combined(with: .opacity)) }
                    if let pull = talk.pull { PullMark(state: pull.state, checks: pull.checks) }
                    if let tech = Tech(talk.provider) { TechMark(tech: tech, size: 18) }
                }
                .animation(Moves.choice, value: [app.seenTalks.isNew(talk), app.seenTalks.isMuted(talk.key)]).animation(Moves.news, value: talk.pull)
                .besideTitle()
            } under: {
            }
            .opacity(app.naming.contains(talk.key) ? 0.5 : 1)
            .animation(Moves.choice, value: app.naming)
        }
        .buttonStyle(Pressable())
        .menuAtPointer {
            TalkActions(talk: talk, problem: $problem)
            IconButton(name: app.home(of: talk.project)?.name ?? talk.project)
        }
        .swipeActions { ArchiveButton(talk: talk, problem: $problem).tint(Color.indigo) }
        .refusal($problem)
    }
}

/// What can be done with a session from any list.
struct TalkActions: View {
    var talk: Talk
    @Binding var problem: String?

    var body: some View {
        OpenApart(talk: talk)
        PinButton(talk: talk, problem: $problem)
        SeenButton(talk: talk)
        MuteButton(talk: talk)
        NameAgainButton(talk: talk, problem: $problem)
        SessionKindPicker(talk: talk, problem: $problem)
        ArchiveButton(talk: talk, problem: $problem)
    }
}

/// An answer is there that nobody has looked at.
struct NewDot: View {
    var body: some View { Circle().fill(Hue.blue.tint.ink).frame(width: 9, height: 9).accessibilityElement().accessibilityLabel(Text("New")) }
}

/// The icon of the project by that name, or its letter.
struct TalkTile: View {
    var name: String
    var size: CGFloat = Space.icon
    @Environment(AppModel.self) private var app

    var body: some View {
        if let project = app.home(of: name) { ProjectTile(project, size: size) } else { ProjectTile(name: name, repositories: [], size: size) }
    }
}

/// The machines side by side, by the kind of computer. The one that is chosen says its name.
struct MachineFilter: View {
    var places: [TalksPlace]
    @Binding var chosen: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Pills(selection: $chosen, choices: [.init(value: nil, name: Text("All"))] + places.map { .init(value: Optional($0.machine), name: Text(verbatim: $0.name)) }) { id in
            if let id {
                if let machine = app.control.value?.machines.first(where: { $0.id == id }) { SystemMark(kind: machine.kind, size: 15) } else { Image(systemName: "desktopcomputer") }
                if places.contains(where: { $0.machine == id && !$0.problem.isEmpty }) { Image(systemName: "wifi.slash").font(.app(.caption2)).foregroundStyle(Hue.amber.words) }
            } else { Image(systemName: "square.stack.3d.up").font(.system(size: 14, weight: .semibold)) }
        }
    }
}

/// Whose sessions are shown.
enum ProjectChoice: Hashable {
    case all, others
    case one(String)

    var project: String? { if case .one(let name) = self { name } else { nil } }
    func takes(_ name: String?) -> Bool { self == .all || (name.map(Self.one) ?? .others) == self }
}

/// New sessions that wait for their machine.
private struct WaitingToBegin: View {
    var waiting: [TalksWaiting]
    @Environment(AppModel.self) private var app

    var body: some View {
        ShortSection("Waiting to begin", items: waiting, most: 3) { each in
            Row(title: Text(verbatim: each.text), endsInControl: true) { ProviderIcon(id: each.provider.isEmpty ? "claude" : each.provider) } detail: { each.sign } end: {
                Act("Take back", symbol: "xmark") {
                    try await app.client?.perform(.takeBack(number: each.id))
                    await app.readTalks()
                }
                .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
            } under: {
            }
        }
    }
}
