import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The worktrees of some machines: what can go, what still holds work, and how much room each takes.
struct Worktrees: View {
    var machines: [Machine]
    /// Only those of this project. Nil: all.
    var project: Project?
    var at: Date
    @Environment(AppModel.self) private var app

    private var entries: [WorktreeEntry] {
        let names = project.map { Set([$0.name.lowercased()] + $0.repositories.map { $0.name.lowercased() }) }
        return machines.flatMap { machine in
            (app.trees[machine.id]?.value?.trees ?? []).filter { names?.contains($0.project.lowercased()) ?? true }.map { WorktreeEntry(tree: $0, machine: machine, namesMachine: machines.count > 1) }
        }
    }

    var body: some View {
        let entries = entries, all = entries.filter { !$0.tree.isMain }
        // The order is that of their age, which no size that comes later changes.
        let free = all.filter(\.tree.canGo).sorted { ($0.tree.isMerged ? 0 : 1, $0.tree.made) < ($1.tree.isMerged ? 0 : 1, $1.tree.made) }
        let needed = all.filter { !$0.tree.canGo }.sorted { $0.tree.made > $1.tree.made }
        let isKnown = machines.contains { app.trees[$0.id]?.value?.at != nil }
        Group {
            ForEach(machines.filter { app.trees[$0.id]?.value?.problem.isEmpty == false }) { machine in
                Sign(Text("\(machine.name) does not answer"), "wifi.slash", .amber).font(.app(.subheadline))
            }
            if all.isEmpty {
                if isKnown { nothing } else { Pending(trouble: machines.lazy.compactMap { app.trees[$0.id]?.trouble }.first) }
            } else {
                Merged(entries: free.filter(\.tree.isMerged))
                ShortSection("Can be put away", items: free, most: 6, texts: \.texts) { WorktreeRow(entry: $0, at: at) }
                ShortSection("Still needed", items: needed, most: 6, texts: \.texts) { WorktreeRow(entry: $0, at: at) }
                ShortSection("Main checkouts", items: entries.filter(\.tree.isMain), most: 2, texts: \.texts) { WorktreeRow(entry: $0, at: at) }
            }
        }
        .animation(Moves.news, value: entries.map { "\($0.id) \($0.tree.why)" })
        .follows(machines.map { .trees(machine: $0.id) } + [.talks])
    }

    private var nothing: some View {
        EmptyScene {
            Label("No worktrees", systemImage: "arrow.triangle.branch")
        } words: {
            Text("A session can work in one of its own, beside what is open in the folder.")
        } actions: {
            Button("New session", systemImage: "square.and.pencil") { (app.tab, app.paths[.sessions], app.beginsSession) = (.sessions, [], true) }.buttonStyle(.quiet)
        }
    }
}

/// One of them, and where it is.
struct WorktreeEntry: Identifiable {
    var tree: Tree
    var machine: Machine
    /// Whether others are on another machine.
    var namesMachine: Bool
    var id: String { "\(machine.id) \(tree.folder)" }
    var texts: [String] { [tree.name, tree.project, tree.folder, machine.name] }
}

extension Tree {
    var canGo: Bool { why == .free }
    /// The main one is what its project is called after. Of the others, the branch says what they are for.
    var name: String { isMain ? project : branch.isEmpty ? URL(filePath: folder).lastPathComponent : branch }

    /// How it stands with git.
    var sign: Sign? {
        if files > 0 { return Sign(Text("\(files) files not committed"), "pencil", .amber) }
        if commits > 0 { return Sign(Text("\(commits) commits not pushed"), "arrow.up.circle", .amber) }
        if why == .unread { return Sign(Text("Could not be read"), "questionmark.circle", .gray) }
        if isMain { return nil }
        if isMerged { return Sign(Text("Merged"), "arrow.triangle.merge", .green) }
        return isNew ? Sign(Text("Nothing in it yet"), "circle.dashed", .gray) : Sign(Text("Pushed"), "checkmark.circle", .gray)
    }

    /// Who is in it, which keeps it whatever git says.
    var keeper: Sign? {
        switch why {
        case .session: Sign(Text("Session at work"), "bubble.left.and.bubble.right", .blue)
        case .open: Sign(by.isEmpty ? Text("A program is open in it") : Text("\(by) is open in it"), "terminal", .blue)
        case .locked: Sign(Text("Locked"), "lock", .gray)
        case .free, .main, .files, .commits, .unread: nil
        }
    }
}

/// What is left of work that is done, and one button for all of it.
private struct Merged: View {
    var entries: [WorktreeEntry]
    @State private var asks = false
    @State private var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let open = entries.filter { !$0.tree.isLeaving }
        if open.count > 1 {
            let sizes = open.compactMap(\.tree.size), room = size(sizes.reduce(0, +)), isWhole = sizes.count == open.count
            HStack(alignment: .center, spacing: Space.gap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(open.count) worktrees are merged").font(.app(.headline)).contentTransition(.numericText())
                    Awaited(sizes.isEmpty ? nil : isWhole ? Text("They take \(room)") : Text("They take more than \(room)"), width: 120)
                        .font(.app(.subheadline).monospacedDigit()).foregroundStyle(Hue.gray.words).contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Button("Put away all merged", systemImage: "archivebox") { asks = true }.buttonStyle(.quiet).fixedSize()
            }
            .confirms(Text("Put away \(open.count) merged worktrees?"), isPresented: $asks, note: isWhole ? Text("This frees \(room). \(Text(Self.note))") : Text(Self.note)) {
                Button("Put away") { Task { problem = await whyRefused { try await app.putAway(open) } } }
            }
            .refusal($problem)
            .transition(.opacity.combined(with: .offset(y: -8)))
        }
    }

    private static let note: LocalizedStringResource = "Their branches go too, since all of their work is in the main one. Files that git ignores, such as .env, are gone with them."
}

/// A worktree: its branch, what keeps it, and its room. One that can go has the button for it at its end.
private struct WorktreeRow: View {
    var entry: WorktreeEntry
    var at: Date
    @State private var asks = false
    @State private var problem: String?
    @Environment(AppModel.self) private var app
    @Environment(\.way) private var way
    @Environment(\.misotoTheme) private var theme

    private var tree: Tree { entry.tree }
    private var talk: Talk? { tree.session.isEmpty ? nil : app.talks.value?.sessions.first { $0.id == tree.session && $0.machine == entry.machine.id } }

    var body: some View {
        Group {
            // A button in a row that is one itself would be out of reach.
            if let talk, !tree.canGo { NavigationLink(value: Place.session(talk.key)) { row }.buttonStyle(Pressable()) } else { row }
        }
        .opacity(tree.isLeaving ? 0.5 : 1).animation(Moves.choice, value: tree.isLeaving)
        .menuAtPointer {
            if let talk { Button("Open session", systemImage: "bubble.left.and.bubble.right") { app[way].append(.session(talk.key)) } }
            Button("Copy path", systemImage: "square.on.square") { Clipboard.put(tree.folder) }
            if tree.canGo { Button("Put away", systemImage: "archivebox") { asks = true }.disabled(tree.isLeaving) }
        }
        .swipeActions { if tree.canGo, !tree.isLeaving { Button("Put away", systemImage: "archivebox") { asks = true }.tint(Color.indigo) } }
        .confirms(Text("Put away \(tree.name)?"), isPresented: $asks, note: note) {
            Button("Put away") { Task { problem = await whyRefused { try await app.putAway([entry]) } } }
        }
        .refusal($problem)
    }

    private var note: Text {
        let rest = Text("Files that git ignores, such as .env, are gone with it.")
        return tree.isMerged || tree.isNew ? Text("Its branch goes too, since nothing is only there. \(rest)") : Text("Its branch stays. \(rest)")
    }

    private var row: some View {
        Row(title: Text(verbatim: tree.name), endsInControl: true) {
            TalkTile(name: tree.project)
        } detail: {
            if tree.problem.isEmpty {
                // Where there is little room the least goes first, and nothing is cut in the middle.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tree.keeper; tree.sign; words(about) }
                    HStack(spacing: 8) { tree.keeper; tree.sign; words(about.suffix(1)) }
                    HStack(spacing: 8) { tree.keeper; tree.sign }
                    HStack(spacing: 8) { if let keeper = tree.keeper ?? tree.sign { keeper } else { words(about) } }
                }
            } else { Sign(Text(verbatim: tree.problem), "exclamationmark.triangle", .red) }
        } end: {
            HStack(spacing: 10) {
                Awaited(tree.size.map { Text(verbatim: Touchstone.size($0)) }, width: 52)
                    .font(.app(.footnote).monospacedDigit()).foregroundStyle(Hue.gray.words).contentTransition(.numericText(value: tree.size ?? 0)).animation(Moves.news, value: tree.size).fixedSize()
                // As wide whatever stands in it, so that the sizes stand in one column.
                ZStack(alignment: .trailing) {
                    Color.clear.frame(width: 28, height: 1)
                    if talk != nil, !tree.canGo { Chevron() }
                    if tree.canGo {
                    Button("Put away", systemImage: "archivebox") { asks = true }
                        .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
                        .opacity(tree.isLeaving ? 0 : 1).overlay { if tree.isLeaving { Spinner(size: 18) } }.disabled(tree.isLeaving)
                    }
                }
            }
        } under: {
        }
    }

    @ViewBuilder
    private func words(_ parts: some Collection<String>) -> some View { if !parts.isEmpty { Text(verbatim: parts.joined(separator: " · ")).oneLine() } }

    private var about: [String] {
        let age = tree.made > 0 ? ago(Date(timeIntervalSince1970: tree.made), at: at) : ""
        return [entry.namesMachine ? entry.machine.name : "", tree.isMain ? tree.branch : "", talk?.name ?? "", tree.isMain ? "" : age].filter { !$0.isEmpty }
    }
}

/// The worktrees of one project, on every machine.
struct WorktreesPage: View {
    var project: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text("Worktrees"), refresh: app.readControl) {
            LoadedContent(loaded: app.control) { control, at in
                if let project = app.project(project) { Worktrees(machines: control.machines, project: project, at: at) } else { Gone() }
            }
        }
        .named(Text("Worktrees"))
        .follows(.control, .projects)
    }
}
