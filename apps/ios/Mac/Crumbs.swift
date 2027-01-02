import MisotoTheme
import SwiftUI

/// What a page calls itself. What it belongs to is known from its place.
@MainActor @Observable
final class PageName {
    static let none = PageName()
    var words = Text(verbatim: "")
}

extension EnvironmentValues {
    /// Nil for the first page of a part, and in a sheet.
    @Entry var pageName: PageName?
}

/// Something that a page belongs to, and the way there.
struct Crumb: Hashable {
    var name: String
    /// Shown with the icon of a project.
    var isProject = false
    /// Nil leads to the first page of `tab`.
    var place: Place?
    var tab: AppTab?
}

extension AppModel {
    /// What stands before the name of a page: `lantern / cart between visits`.
    func crumbs(before place: Place) -> [Crumb] {
        switch place {
        case .project: []
        case .session(let key): folder(of: key)
        case .changes(let key), .mail(let key): folder(of: key) + [session(key)]
        case .mailThread(let key, _): folder(of: key) + [session(key)]
        case .agent(_, let project), .list(_, let project), .worktrees(let project), .steward(let project): [crumb(project)]
        case .topic(_, let project): project.map { [crumb($0)] } ?? [.init(name: AppTab.ops.name, tab: .ops)]
        case .conventions(let project), .kit(let project): project.map { [crumb($0)] } ?? [.init(name: AppTab.projects.name, tab: .projects)]
        case .run(let id): run(id).map { [crumb($0.project)] } ?? [.init(name: AppTab.agents.name, tab: .agents)]
        case .workflow(_, let repository), .findings(_, let repository), .staff(let repository): project(with: repository).map { [crumb($0)] } ?? []
        case .deployed(let id): deployed.value?.first { $0.id == id }.map { [crumb($0.project)] } ?? []
        case .release(let bundle): releases.value?.apps.first { $0.bundle == bundle }.map { $0.project.isEmpty ? [] : [crumb($0.project)] } ?? []
        case .website(let host): websites.value?.sites.first { $0.host == host }.map { $0.project.isEmpty ? [] : [crumb($0.project)] } ?? []
        case .automation(let id): automation(id)
        case .program(_, let machine): [.init(name: control.value?.machines.first { $0.id == machine }?.name ?? machine, place: .machine(machine))]
        case .runnerHost: [.init(name: AppTab.ops.name, tab: .ops), .init(name: "CI", place: .runners)]
        case .cloudflareMeter: atCloudflare("")
        case .cloudflareWorker(let id): atCloudflare(cloudflare.value?.workers?.first { $0.id == id }?.project ?? "")
        case .cloudflareSite(let id): atCloudflare(cloudflare.value?.sites?.first { $0.id == id }?.project ?? "")
        case .files(let of): whose(of)
        case .file(let of, _, _): whose(of) + [.init(name: String(localized: "Files"), place: .files(of))]
        case .simulator, .apps: [.init(name: "Simulators", place: .simulators)]
        case .runners, .deployments, .releases, .websites, .cloudflare: [.init(name: AppTab.ops.name, tab: .ops)]
        case .machine, .simulators: [.init(name: AppTab.machines.name, tab: .machines)]
        case .local: [.init(name: AppTab.agents.name, tab: .agents), .init(name: String(localized: "Models"), place: .models)]
        case .automations, .results, .history, .models: [.init(name: AppTab.agents.name, tab: .agents)]
        case .shelves, .dependencies: [.init(name: AppTab.projects.name, tab: .projects)]
        case .usage, .search: []
        }
    }

    private func automation(_: String) -> [Crumb] { [.init(name: AppTab.agents.name, tab: .agents), .init(name: String(localized: "Automations"), place: .automations)] }
    private func atCloudflare(_ project: String) -> [Crumb] { project.isEmpty ? [.init(name: AppTab.ops.name, tab: .ops), .init(name: "Cloudflare", place: .cloudflare)] : [crumb(project)] }
    private func crumb(_ project: String) -> Crumb { .init(name: project, isProject: true, place: .project(project)) }
    private func project(with repository: String) -> String? { projects.value?.first { $0.repositories.contains { $0.repository == repository } }?.name }
    private func talk(_ key: TalkKey) -> Talk? { talks.value?.sessions.first { $0.key == key } ?? reader(of: key).session }
    private func session(_ key: TalkKey) -> Crumb { .init(name: talk(key)?.name ?? "Session", place: .session(key)) }

    /// The session or the checkout that files belong to.
    private func whose(_ files: FilesOf) -> [Crumb] {
        switch files {
        case .session(let key): folder(of: key) + [session(key)]
        case .checkout(_, let folder): [.init(name: folder.split(separator: "/").last.map(String.init) ?? folder)]
        }
    }

    private func folder(of key: TalkKey) -> [Crumb] {
        guard let talk = talk(key), !talk.project.isEmpty else { return [.init(name: AppTab.sessions.name, tab: .sessions)] }
        return [home(of: talk.project).map { crumb($0.name) } ?? .init(name: talk.project)]
    }
}

extension AppTab { var name: String { String(localized: word) } }

/// Where a page is, and what it is called. Each part of the way can be gone back to.
struct Crumbs: View {
    var place: Place?
    var name: Text
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let isQuiet = way.pane != nil && app.desk.isShared && app.side != way
        let all = place.map(app.crumbs) ?? []
        // In a narrow pane the project is only its picture, and the name keeps the room.
        ViewThatFits(in: .horizontal) {
            line(all, isShort: false, isQuiet: isQuiet)
            line(all.filter(\.isProject), isShort: true, isQuiet: isQuiet)
        }
        .font(.app(.subheadline)).lineLimit(1).opacity(isQuiet ? 0.7 : 1)
    }

    private func line(_ crumbs: [Crumb], isShort: Bool, isQuiet: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(crumbs, id: \.self) { crumb in
                CrumbSign(crumb: crumb, isShort: isShort) { go(crumb) }
                Text(verbatim: "/").foregroundStyle(theme.colors.tertiaryInk).padding(.horizontal, 2).accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                if case .project(let name, _) = place { TalkTile(name: name, size: 18) }
                name.foregroundStyle(isQuiet ? theme.colors.tertiaryInk : theme.ink).truncationMode(.middle)
            }
            .padding(.horizontal, 6).frame(height: 30).overlay { PaneHandle(way: way, name: name, symbol: place?.symbol ?? app.tab.sign) }.accessibilityAddTraits(.isHeader).layoutPriority(-1)
        }
    }

    private func go(_ crumb: Crumb) {
        guard let place = crumb.place else {
            if let tab = crumb.tab { (app.tab, app.paths[tab], app.side) = (tab, [], .part) }
            return
        }
        // Back to it where it is under this page, and else to it from here.
        if let at = app[way].lastIndex(where: { $0.isSame(as: place) }) { app[way].removeSubrange((at + 1)...) } else { app[way].append(place) }
    }
}

extension Place {
    /// In the hand.
    var symbol: String {
        switch self {
        case .session: "bubble.left"
        case .changes: "plus.forwardslash.minus"
        case .project: "square.stack.3d.up"
        default: "doc.text"
        }
    }

    /// A project is the same one at each of its parts.
    fileprivate func isSame(as other: Place) -> Bool {
        if case .project(let mine, _) = self, case .project(let its, _) = other { mine == its } else { self == other }
    }
}

private struct CrumbSign: View {
    var crumb: Crumb
    var isShort = false
    var go: () -> Void
    @State private var isOver = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let canGo = crumb.place != nil || crumb.tab != nil
        Button(action: go) {
            HStack(spacing: 6) {
                if crumb.isProject { TalkTile(name: crumb.name, size: 18) }
                if !isShort { Text(verbatim: crumb.name).foregroundStyle(isOver && canGo ? theme.ink : theme.secondaryInk).frame(maxWidth: 220, alignment: .leading).fixedSize() }
            }
            .padding(.horizontal, 6).frame(height: 26).background(theme.ink.opacity(isOver && canGo ? 0.07 : 0), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!canGo).accessibilityLabel(Text(verbatim: crumb.name)).help(isShort ? Text(verbatim: crumb.name) : Text(verbatim: "")).onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
    }
}

/// Names the window after its page and all that the page belongs to.
struct NamesWindow: ViewModifier {
    var place: Place?
    var name: PageName
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let before = (place.map(app.crumbs) ?? []).map { "\($0.name) / " }.joined()
        content.navigationTitle(Text("\(Text(verbatim: before))\(name.words)"))
    }
}
