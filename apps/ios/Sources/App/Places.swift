import SwiftUI

/// One tab: its first page, and every page that can be reached from it.
struct Tabbed<First: View>: View {
    var tab: AppTab
    /// Where the icon of a project grows into its page.
    var tiles: Namespace.ID?
    @ViewBuilder var first: First
    @Environment(AppModel.self) private var app

    var body: some View {
        // Known here, so that the bar comes back together with the page before.
        let isTalking = if case .session = app.paths[tab]?.last { true } else { false }
        NavigationStack(path: Binding { app.paths[tab] ?? [] } set: { app.paths[tab] = $0 }) {
            first.arrivesAsPage(isInFront: app.paths[tab]?.isEmpty ?? true).tabWords().navigationDestination(for: Place.self) { PlacePage(place: $0, tiles: tiles).opensAsPage($0, isInFront: app.paths[tab]?.last == $0).scenery(of: tab) }
        }
        .barAtFoot(isShown: !isTalking).scenery(of: tab)
    }
}

/// The page of a place, wherever it stands.
struct PlacePage: View {
    var place: Place
    /// Where the icon of a project grows into its page.
    var tiles: Namespace.ID?

    var body: some View {
        switch place {
        case .project(let name, let part):
            if let tiles {
                ProjectPage(name: name, part: part).grows(from: name, in: tiles)
            } else {
                ProjectPage(name: name, part: part)
            }
        case .agent(let name, let project): AgentPage(name: name, project: project)
        case .run(let id): RunPage(id: id)
        case .workflow(let id, let repository): WorkflowPage(repository: repository, id: id)
        case .findings(let key, let repository): FindingsPage(key: key, repository: repository)
        case .topic(let topic, let project): TopicPage(topic: topic, project: project)
        case .list(let list, let project): ListPage(list: list, project: project)
        case .results: ResultsPage()
        case .history: HistoryPage()
        case .shelves: ShelvesPage()
        case .machine(let id, let side): MachinePage(id: id, side: side)
        case .worktrees(let project): WorktreesPage(project: project)
        case .program(let id, let machine): ProgramPage(machineID: machine, id: id)
        case .simulators: SimulatorsPage()
        case .simulator(let udid): SimulatorPage(udid: udid)
        case .apps: AppsPage()
        case .automations: AutomationsPage()
        case .automation(let id): AutomationPage(id: id)
        case .models: ModelsPage()
        case .staff(let repository): StaffPage(repository: repository)
        case .local(let making): LocalPage(making: making)
        case .usage: UsagePage()
        case .dependencies: DependenciesPage()
        case .search: SearchPage()
        case .session(let key): SessionPlace(key: key)
        case .changes(let key): ChangesPage(key: key)
        case .files(let of): FilesPage(of: of)
        case .file(let of, let path, let line): FilePlace(key: FileKey(of: of, path: path), line: line)
        case .mail(let key): MailPage(key: key)
        case .mailThread(let key, let pair): MailThreadPage(key: key, pair: pair)
        case .steward(let project): StewardPage(project: project)
        case .conventions(let project): ConventionsPage(project: project)
        case .kit(let project): KitPage(project: project)
        case .runners: RunnersPage()
        case .runnerHost(let host): RunnerHostPage(host: host)
        case .deployments: DeploymentsPage()
        case .deployed(let id): DeployedPage(id: id)
        case .releases: ReleasesPage()
        case .release(let bundle): ReleasePage(bundle: bundle)
        case .websites: WebsitesPage()
        case .cloudflare: CloudflarePage()
        case .cloudflareMeter(let account, let id): CloudflareMeterPage(account: account, id: id)
        case .cloudflareWorker(let id): CloudflareWorkerPage(id: id)
        case .cloudflareSite(let id): CloudflareSitePage(id: id)
        case .website(let host): WebsitePage(host: host)
        }
    }
}

extension View {
    /// What every page needs that is opened from another one.
    /// - Parameter place: Nil where it is a part of the page before, and is only reached from there.
    func opensAsPage(_ place: Place? = nil, isInFront: Bool = true) -> some View { arrivesAsPage(isInFront: isInFront).returnsPlainly(place) }
}
