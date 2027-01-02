import MisotoMotion
import MisotoTheme
import SwiftUI

/// Where one goes from anywhere: the parts of the app, the projects that come first with their sessions under them, and how the service is.
struct Sidebar: View {
    /// Until the owner moves its edge, and how far that goes.
    static let width: CGFloat = 248, least: CGFloat = 200, most: CGFloat = 420
    /// How much further in a session stands than its project.
    private static let step: CGFloat = 20
    /// Where it is kept whether the owner put it away.
    static let hidden = "hidesSidebar"
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel
    @Environment(\.misotoTheme) private var theme
    @AppStorage("side.closed") private var closed = ""
    @AppStorage(Branches.kept) private var turned = ""
    @AppStorage(Branches.order) private var order = TalkOrder.side
    @State private var problem: String?
    @Namespace private var parts
    @Namespace private var lists

    var body: some View {
        let branches = Branches(app, choices: choices, order: order), open = open(in: branches)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                NewButton().menusLikeButtons().buttonStyle(SideRow())
                Button { app.showsSearch = true } label: { Label { Text(LocalizedStringResource("side.search", defaultValue: "Search")) } icon: { Image(systemName: "magnifyingglass") } }
                    .buttonStyle(SideRow())
                ForEach(AppTab.allCases, id: \.self) { tab in
                    Button { app.show(tab) } label: { Label { Text(tab.word) } icon: { Image(systemName: tab.sign) } }
                        .buttonStyle(SideRow(isOn: app.tab == tab && open == nil && app.side == .part, space: parts))
                }
            }
            .labelStyle(SideLabel()).padding(.horizontal, 8).padding(.bottom, 12).animation(Moves.choice, value: app.tab).animation(Moves.choice, value: open)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    group("Projects", branches.all) { branch in
                        self.branch(branch, open: open)
                        if branch.isOpen { under(branch, open: open) }
                    }
                    ForEach(branches.sections) { section in
                        group(section.title, Array(section.talks.prefix(section.most))) { talk in session(talk, open: open, inset: 0) }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 8).animation(Moves.choice, value: open)
                .animation(Moves.news, value: branches.all.map(\.id)).animation(Moves.news, value: branches.talks.map(\.id))
            }
            .scrollIndicators(.never)
            foot
        }
        .padding(.top, 52).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ground.side)
        .overlay(alignment: .trailing) { Rectangle().fill(theme.hairline).frame(width: 1) }
        .ignoresSafeArea(edges: .top)
        .refusal($problem)
        .follows(.projects, .talks, .providers)
    }

    private var choices: [String] { turned.split(separator: "\n").map(String.init) }

    private func branch(_ branch: Branch, open: Place?) -> some View {
        let project = branch.project
        return Button { if Pointer.wantsBeside { app.open(beside: .project(project.name)) } else { app.open(project.name) } } label: {
            SideLine(name: project.name, hue: project.matters.first?.hue ?? (project.isBusy ? .blue : nil)) { Color.clear }
        }
        .buttonStyle(SideRow(isOn: open == .project(project.name), space: lists, isNear: app.way(showing: .project(project.name)) != nil))
        .overlay(alignment: .leading) {
            BranchMark(project: project, isOpen: branch.isOpen) { withAnimation(Moves.room) { turned = Branches.turned(project.name, isOpen: !branch.isOpen, in: choices).joined(separator: "\n") } }.padding(.leading, 6)
        }
        .menuAtPointer {
            Button("Open beside", systemImage: "rectangle.split.2x1") { app.makeRoom(); app.open(beside: .project(project.name)) }
            ShelfPicker(project: project).pickerStyle(.inline)
            IconButton(name: project.name)
        }
    }

    /// Its sessions, and the way to all of them or to the first.
    private func under(_ branch: Branch, open: Place?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(branch.talks) { session($0, open: open, inset: Self.step) }
            if branch.count != branch.talks.count || branch.count == 0 {
                Button { (app.side, app.tab, app.paths[.projects]) = (.part, .projects, [.project(branch.project.name, .sessions)]) } label: {
                    (branch.count == 0 ? Text("New session") : Text("All \(branch.count)")).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(.leading, Self.step + 28)
                }
                .buttonStyle(SideRow())
            }
        }
        .transition(.opacity.combined(with: .offset(y: -8)))
    }

    private func session(_ talk: Talk, open: Place?, inset: CGFloat) -> some View {
        Button { if Pointer.wantsBeside { app.open(beside: .session(talk.key)) } else { app.open(talk.key) } } label: {
            SideLine(name: talk.name, hue: app.seenTalks.dot(of: talk), isMuted: app.seenTalks.isMuted(talk.key)) {
                Image(systemName: talk.kind.map { SessionKindLook($0).symbol } ?? "bubble.left").font(.system(size: 12)).foregroundStyle(talk.kind.map { SessionKindLook($0).hue.words } ?? theme.secondaryInk)
            }
            .padding(.leading, inset)
        }
        .buttonStyle(SideRow(isOn: open == .session(talk.key), space: lists, isNear: app.way(showing: .session(talk.key)) != nil))
        .carries(talk)
        .menuAtPointer { TalkActions(talk: talk, problem: $problem) }
    }

    private var foot: some View {
        VStack(spacing: 2) {
            usage
            settings
        }
        .padding(8).overlay(alignment: .top) { Rectangle().fill(theme.hairline).frame(height: 1) }
    }

    /// How much of each subscription is gone, always in sight, and what there is to know behind it.
    private var usage: some View {
        Button { (panel.part, app.showsSettings) = (.usage, true) } label: {
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 14)).frame(width: 20)
                Text("Usage")
                Spacer(minLength: 8)
                HStack(spacing: 6) { ForEach(app.busiest(3)) { ProviderRing(provider: $0) } }
            }
        }
        .buttonStyle(SideRow()).follows(.providers, .usage(days: AppModel.recently))
    }

    private var settings: some View {
        Button {
            // What is used has its own way in.
            if panel.part == .usage { panel.part = .app }
            app.showsSettings = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape").font(.system(size: 14)).frame(width: 20)
                Text("Settings")
                Spacer(minLength: 8)
                Circle().fill((panel.isAnswering && panel.missing.isEmpty ? Hue.green : .amber).tint.ink).frame(width: 7, height: 7)
                    .accessibilityElement().accessibilityLabel(panel.isAnswering && panel.missing.isEmpty ? Text("All is running") : Text("Something is missing"))
            }
        }
        .buttonStyle(SideRow())
    }

    @ViewBuilder
    private func group<Item: Identifiable>(_ title: LocalizedStringResource, _ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        if !items.isEmpty {
            let isOpen = !closed.contains("<\(title.key)>")
            VStack(alignment: .leading, spacing: 2) {
                SideHead(title: title, isOpen: isOpen, order: title.key == "Projects" ? $order : nil) { withAnimation(Moves.room) { closed = isOpen ? closed + "<\(title.key)>" : closed.replacing("<\(title.key)>", with: "") } }
                if isOpen { ForEach(items) { row($0).transition(.opacity.combined(with: .offset(y: -8))) } }
            }
            .clipped()
        }
    }

    /// The project or session in this list whose page is open. For a session that is not in it, its project.
    private func open(in branches: Branches) -> Place? {
        func project(_ name: String?) -> Place? { branches.all.contains { $0.project.name == name } ? name.map { .project($0) } : nil }
        switch app[app.side].first {
        case .project(let name, _): return project(name)
        case .session(let key):
            if branches.talks.contains(where: { $0.key == key }) { return .session(key) }
            return project(app.talks.value?.sessions.first { $0.key == key }.flatMap { app.home(of: $0.project)?.name })
        default: return nil
        }
    }
}

/// The icon of a project. Under the pointer it is the arrow that opens what stands below.
private struct BranchMark: View {
    var project: Project
    var isOpen: Bool
    var turn: () -> Void
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button(action: turn) {
            ZStack {
                ProjectTile(project, size: 18).opacity(isOver ? 0 : 1)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.secondaryInk).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 20, height: 20)
                    .background(theme.ink.opacity(0.08), in: .rect(cornerRadius: 5, style: .continuous)).opacity(isOver ? 1 : 0)
            }
            .frame(width: 24, height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver).animation(Moves.room, value: isOpen)
        .accessibilityLabel(Text("Sessions of \(project.name)")).accessibilityValue(isOpen ? Text("Open") : Text("Closed"))
    }
}

/// A name with its picture before it, and a dot at the end where there is something to look at.
private struct SideLine<Mark: View>: View {
    var name: String
    var hue: Hue?
    var isMuted = false
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: 8) {
            mark.frame(width: 20)
            Text(verbatim: name).lineLimit(1).melts(with: name)
            Spacer(minLength: 4)
            if isMuted { MutedSign().transition(.scale.combined(with: .opacity)) } else if let hue { Circle().fill(hue.tint.ink).frame(width: 6, height: 6).transition(.scale.combined(with: .opacity)) }
        }
        .animation(Moves.choice, value: hue).animation(Moves.choice, value: isMuted)
    }
}

/// The name of a group, which closes and opens it.
private struct SideHead: View {
    var title: LocalizedStringResource
    var isOpen: Bool
    /// How the sessions stand in the sidebar, where that is chosen here.
    var order: Binding<TalkOrder>?
    var turn: () -> Void
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        button.overlay(alignment: .trailing) {
            if let order {
                TalkMenu(order: order).labelStyle(.iconOnly).font(.system(size: 12)).foregroundStyle(order.wrappedValue.isFiltered ? theme.accent : theme.secondaryInk).frame(width: 24, height: 24).contentShape(.rect)
                    .opacity(isOver || order.wrappedValue.isFiltered ? 1 : 0.55).padding(.trailing, 4)
            }
        }
        .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
    }

    private var button: some View {
        Button(action: turn) {
            HStack(spacing: 4) {
                Text(title).font(.app(.caption))
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(isOpen ? 90 : 0)).opacity(isOver || !isOpen ? 1 : 0)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.secondaryInk).padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityValue(isOpen ? Text("Open") : Text("Closed"))
    }
}

struct SideLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 14)).frame(width: 20)
            configuration.title
        }
    }
}

struct SideRow: ButtonStyle {
    var isOn = false
    /// What is chosen glides from row to row within it.
    var space: Namespace.ID?
    /// Open as well, beside what is chosen.
    var isNear = false
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.app(.subheadline)).foregroundStyle(theme.ink).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 30)
            .background { plate.fill(theme.ink.opacity(!isOn && (isNear || isOver || configuration.isPressed) ? 0.05 : 0)).animation(Moves.pointer(isOver), value: isOver) }
            .background { if isOn { if let space { plate.fill(theme.ink.opacity(0.09)).matchedGeometryEffect(id: "chosen", in: space) } else { plate.fill(theme.ink.opacity(0.09)) } } }
            .contentShape(.rect).onHover { isOver = $0 }
            .givesWay(to: configuration.isPressed, by: 0.98).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var plate: RoundedRectangle { RoundedRectangle(cornerRadius: Ground.corner, style: .continuous) }
}

extension AppTab {
    var word: LocalizedStringResource {
        switch self {
        case .projects: "Projects"
        case .sessions: "Sessions"
        case .agents: "Agents"
        case .ops: "Ops"
        case .machines: "Machines"
        }
    }

    var sign: String {
        switch self {
        case .projects: "square.stack.3d.up"
        case .sessions: "bubble.left.and.bubble.right"
        case .agents: "sparkles"
        case .ops: "waveform.path.ecg"
        case .machines: "desktopcomputer"
        }
    }
}
