import MisotoFoundation
import MisotoMotion
import SwiftUI

/// How the projects are, who works on them, what keeps them running, and what it all runs on.
enum AppTab: String, CaseIterable { case projects, sessions, agents, ops, machines }

/// A page below the first of any tab. The same thing is the same page, wherever one comes from.
enum Place: Hashable, Codable {
    /// The parts of a project's page.
    enum Part: String, CaseIterable, Codable { case overview, sessions, dev, ops }
    /// Lists about the work on a project.
    enum List: String, Codable { case pulls, issues, changes, releases, parts, dependencies }
    /// The parts of a machine's page.
    enum Side: String, CaseIterable, Codable { case now, processes, trees, updates, tools, programs }
    /// What the owner's own machines make: the language models on them, and pictures.
    enum Making: String, CaseIterable, Codable { case models, pictures }

    case project(String, Part = .overview)
    case agent(String, project: String)
    case run(String)
    /// A run of a workflow on GitHub.
    case workflow(Int, in: String)
    /// What an audit of the CI found, by its session.
    case findings(TalkKey, in: String)
    /// Without a project, over all of them.
    case topic(Topic, project: String? = nil)
    case list(List, project: String)
    case results
    /// Every run that is over.
    case history
    case shelves
    case machine(String, Side = .now)
    /// Those of a project, on every machine.
    case worktrees(String)
    case simulators
    case simulator(String)
    case apps
    /// What begins by itself, and one of them by its id.
    case automations
    case automation(String)
    /// What is left of each subscription, and who works where.
    case models
    case staff(String)
    /// The provider that is the owner's own machines.
    case local(Making = .models)
    case usage
    case dependencies
    case search
    case session(TalkKey)
    /// What it changed.
    case changes(TalkKey)
    /// The files of the folder that somebody works in, and one of them, at a line.
    case files(FilesOf)
    case file(FilesOf, String, line: Int? = nil)
    /// What its agent and those of other sessions wrote to each other, and all of it with one of them.
    case mail(TalkKey)
    case mailThread(TalkKey, String)
    case steward(String)
    /// How work is named and what is enforced. Without a project, for all of them.
    case conventions(String? = nil)
    /// The MCP servers and skills, of one project or of all.
    case kit(String? = nil)
    /// Where the CI runs.
    case runners
    case runnerHost(String)
    /// Where everything runs.
    case deployments
    /// One of them, by its `id`.
    case deployed(String)
    /// The apps in Apple's stores, and one of them by its bundle identifier.
    case releases
    /// The program of a provider, on a machine.
    case program(String, on: String)
    case release(String)
    /// How the websites are found, and one of them by its host.
    case websites
    case website(String)
    /// What is at Cloudflare, one of its meters in an account, and a Worker and a site by their ids.
    case cloudflare
    case cloudflareMeter(String, String)
    case cloudflareWorker(String)
    case cloudflareSite(String)
}

/// Something new before it is set about.
struct Draft: Identifiable, Hashable {
    var id = UUID()
    /// What is to be made. Nil where that is still to be chosen.
    var kind: Kind?
    /// Nil where the writer has to choose.
    var project: String?
    /// What to build, and on which simulator.
    var app: String?
    var simulator: String?
    /// The automation that is changed, or what a new one starts from.
    var automation: String?
    var start: StartingPoint?

    enum Kind: Hashable { case project, task, run, build, simulator, automation }
}

@MainActor @Observable
final class AppModel {
    private(set) var client: Client?
    /// The address that a scanned code brought, until somebody connects to it.
    var offered: String?
    private(set) var projects = Loaded<[Project]>()
    /// What follows from all of them together.
    private(set) var outlook = Outlook.none
    /// How a change gets to people in each project.
    private(set) var chains: [Chain] = []
    private(set) var runs = Loaded<[ListedRun]>()
    private(set) var results = Loaded<[LoopResult]>()
    private(set) var control = Loaded<Control>()
    private(set) var lasting = Loaded<Lasting>()
    private(set) var providers = Loaded<[Provider]>()
    /// By how many days it is over.
    private(set) var usages: [Int: Loaded<Usage>] = [:]
    private(set) var talks = Loaded<Talks>()
    private(set) var automations = Loaded<Automations>()
    private(set) var helpers = Loaded<[CiHelper]>()
    private(set) var conventions = Loaded<Conventions>()
    private(set) var kit = Loaded<Kit>()
    private(set) var runners = Loaded<Runners>()
    private(set) var deployed = Loaded<[Deployed]>()
    private(set) var releases = Loaded<Releases>()
    private(set) var websites = Loaded<Websites>()
    private(set) var cloudflare = Loaded<Cloudflare>()
    /// By id: what only the page of one of them shows.
    private(set) var cloudflareWorkers: [String: Loaded<CloudflareWorkerMore>] = [:]
    private(set) var cloudflareSites: [String: Loaded<CloudflareSiteMore>] = [:]
    private(set) var studios = Loaded<[Studio]>()
    /// Every picture that was made, the last one first.
    private(set) var gallery = Loaded<[StudioWork]>()
    private(set) var locals = Loaded<[LocalMachine]>()
    private(set) var setups = Loaded<[Setup]>()
    /// By machine.
    private(set) var uses: [String: Loaded<Uses>] = [:]
    private(set) var trees: [String: Loaded<Trees>] = [:]
    /// By project.
    private(set) var stewards: [String: Loaded<Steward>] = [:]
    /// The pull requests of the sessions that were looked at.
    private(set) var pulls: [TalkKey: Loaded<SessionPull>] = [:]
    /// By session: what its agent and those of others wrote to each other.
    private(set) var mails: [TalkKey: Loaded<Mails>] = [:]
    /// By machine.
    private(set) var vitals: [String: Loaded<Vitals>] = [:]
    /// Projects their owner has put out of sight. They are in no list and no count.
    private(set) var hidden: [Project] = []
    /// What is asked beside a session.
    var aside: Aside?
    var tab = AppTab.projects
    /// Where each tab is.
    var paths: [AppTab: [Place]] = [:]
    /// The panes that stand beside the open part, each with its pages.
    let desk: Panes
    /// The pages in windows of their own, by the session that each began with.
    var own: [TalkKey: [Place]] = [:]
    /// The pane that the keys go to, and the window of its own that is in front of it.
    var side = Way.part
    var window: TalkKey?
    /// A session whose window is wanted in front.
    var apart: TalkKey?
    /// Where somebody wants to write now.
    var writesIn: Way?
    /// The task somebody is writing.
    var draft: Draft?
    /// The project or folder whose icon is being chosen.
    var iconFor: String?
    /// A machine that is used from here, over everything else.
    var remote: Remote?
    var showsSettings = false
    /// Sessions whose name is being found.
    var naming: Set<TalkKey> = []
    /// Looking for something, over whatever is open. On a phone that is a page.
    var showsSearch = false
    /// All that a key does, over whatever is open.
    var showsKeys = false
    /// Why something was not done that was asked for with a key.
    var refused: String?
    /// What is left of the subscriptions, at a glance.
    var showsUsage = false
    /// The page for a new session is open.
    var beginsSession = false
    /// The repository that the next session is for, until the page where one begins has taken it.
    var beginsIn: String?
    /// A picture that the next session begins with, until its form has it.
    var along: Data?
    let watch = ServerWatch()
    private(set) var icons = ProjectIcons()
    private(set) var files: FileShelf
    private(set) var shells = Shells()

    let notices = Notices()
    let seenTalks: SeenTalks
    let lock = Lock()
    /// What was written and not sent.
    let drafts: Drafts

    @ObservationIgnored private let store: UserDefaults?
    /// Nil keeps no answers.
    @ObservationIgnored private let keeper: Keeper?
    @ObservationIgnored private var followers: [Feed: Follower] = [:]
    /// The sessions that were looked at last, the latest at the end. They open as they were left.
    var sayings = Sayings()
    /// What was noted on the changes of sessions, until it is sent.
    @ObservationIgnored private var reviews: [TalkKey: Review] = [:]
    @ObservationIgnored private var readers: [SessionReader] = []
    /// The places where something can be put in, the latest at the end.
    @ObservationIgnored private var hintSources: [HintSource] = []
    private static let mostReaders = 12, prepared = 6
    @ObservationIgnored private var preparing: Task<Void, Never>?
    private static let key = "server"
    /// Asks the services that are connected to later.
    @ObservationIgnored private let session: URLSession

    /// - Parameter store: Nil keeps nothing, for made-up data.
    init(client: Client? = nil, store: UserDefaults? = .standard, keeper: Keeper? = Keeper(), session: URLSession = .service) {
        self.session = session
        self.store = store
        seenTalks = SeenTalks(store: store)
        files = FileShelf(drafts: store == nil ? nil : FileDrafts(folder: SharedFolder.inner("file drafts")))
        desk = Panes(store: store)
        self.keeper = store == nil ? nil : keeper
        drafts = Drafts(folder: self.keeper?.drafts)
        self.client = client ?? store?.url(forKey: Self.key).map { [keeper = self.keeper] in Client(server: $0, folder: keeper?.answers) }
        // The first page is there before anything was asked.
        if let kept = self.client?.core.remembered(feed: .projects) { slot(.projects).take(kept) }
        notices.onOpen = { [weak self] in self?.open($0) }
        notices.onOpenTalk = { [weak self] in self?.open($0) }
        watch.asks = { [weak self] in await self?.isBack() ?? true }
    }

    /// Takes the address once the service has answered there.
    func connect(to server: URL, session: URLSession? = nil) async throws {
        // What is kept of another computer goes when this one is left.
        let client = Client(server: server, session: session ?? self.session, folder: keeper?.answers)
        let news = try await client.news(of: .projects)
        if self.client != nil, self.client?.server != server { disconnect() }
        (self.client, offered) = (client, nil)
        store?.set(server, forKey: Self.key)
        slot(.projects).take(news)
        keep()
    }

    /// Writes down the latest answers, for the next start and for the widget.
    func keep() {
        drafts.keep()
        guard let keeper, let client else { return }
        client.core.keep()
        if let all = projects.value { keeper.keep(Glance(outlook, of: all, at: projects.at)) }
    }

    /// Asks once while the app is closed, and tells what is new.
    func lookFromBackground() async {
        guard client != nil else { return }
        let before = projects.at
        await read(.projects, isSeen: false)
        // The service tells at once what it knew, and asks GitHub only then.
        let end = Date.now.addingTimeInterval(12)
        while !Task.isCancelled, end.timeIntervalSinceNow > 1 {
            // One that does not wait is older, and answers at once.
            guard await read(.projects, wait: Int(end.timeIntervalSinceNow), isSeen: false) < 1 else { break }
        }
        if notices.isOn, notices.tells(.sessions) { await read(.talks, isSeen: false) }
        if projects.at != before { keep() }
    }

    func open(_ talk: TalkKey) {
        draft = nil
        // One that is open somewhere comes to the front there.
        if own[talk] != nil { return apart = talk }
        if takes(talk) { return }
        (tab, side) = (.sessions, .part)
        paths[.sessions] = [.session(talk)]
    }

    func open(_ project: String) {
        draft = nil
        (tab, side) = (.projects, .part)
        paths[.projects] = [.project(project)]
    }

    /// All projects, with those that changed in place of what they were.
    private func take(_ changed: [Project], in order: [String], _ outlook: Outlook) -> [Project] {
        let known = Dictionary(((projects.value ?? []) + hidden + changed).map { ($0.name, $0) }) { $1 }, all = order.compactMap { known[$0] }
        (self.outlook, hidden) = (outlook, all.filter { $0.shelf == .hidden })
        return all.filter { $0.shelf != .hidden }
    }

    func disconnect() {
        watch.stop()
        store?.removeObject(forKey: Self.key)
        client?.forget()
        (readers, hintSources) = ([], [])
        drafts.forget()
        client = nil
        for follower in followers.values { follower.loop?.cancel() }
        followers = [:]
        keeper?.forget()
        if store != nil { notices.forget() }
        icons = ProjectIcons()
        files.forget()
        shells = Shells()
        (projects, runs, results, control) = (Loaded(), Loaded(), Loaded(), Loaded())
        (providers, usages, vitals, outlook) = (Loaded(), [:], [:], .none)
        (talks, conventions, kit, runners, stewards, pulls, mails) = (Loaded(), Loaded(), Loaded(), Loaded(), [:], [:], [:])
        (deployed, studios, uses, trees, aside) = (Loaded(), Loaded(), [:], [:], nil)
        (releases, websites, cloudflare, lasting) = (Loaded(), Loaded(), Loaded(), Loaded())
        (cloudflareWorkers, cloudflareSites) = ([:], [:])
        (gallery, locals, setups, along) = (Loaded(), Loaded(), Loaded(), nil)
        helpers = Loaded()
        (automations, hidden, paths, tab) = (Loaded(), [], [:], .projects)
        (own, side, window) = ([:], .part, nil)
        desk.clear()
    }

    var isBusy: Bool { projects.value?.contains(where: \.isBusy) == true }

    func project(_ name: String) -> Project? { projects.value?.first { $0.name == name } ?? hidden.first { $0.name == name } }

    /// The project's repositories, or what a list says of it while the projects are not read yet.
    func repositories(of project: String, or repository: String) -> [String] {
        self.project(project)?.repositories.map(\.repository) ?? [repository]
    }

    func run(_ id: String) -> (project: String, repository: String, run: Run)? {
        for project in projects.value ?? [] {
            for place in project.repositories {
                if let run = place.runs.first(where: { $0.id == id }) { return (project.name, place.repository, run) }
            }
        }
        return runs.value?.first { $0.id == id }.map { ($0.project, $0.repository, $0.run) }
    }

    func readProjects() async { await read(.projects) }
    func readRuns() async { await read(.runs) }
    func readResults() async { await read(.results) }
    func readControl() async { await read(.control) }
    func readVitals(_ machine: String) async { await read(.vitals(machine: machine)) }
    func readProviders() async { await read(.providers) }
    func readUsage(days: Int) async { await read(.usage(days: days)) }
    func readTalks() async { await read(.talks) }
    func readAutomations() async { await read(.automations) }

    func review(of key: TalkKey) -> Review {
        if let review = reviews[key] { return review }
        let review = Review(key: key)
        reviews[key] = review
        return review
    }

    func hintSource(of place: HintPlace) -> HintSource {
        let source = hintSources.first { $0.place == place } ?? HintSource(place)
        hintSources.removeAll { $0.place == place }
        hintSources.append(source)
        if hintSources.count > Self.mostReaders { hintSources.removeFirst() }
        return source
    }

    func reader(of key: TalkKey) -> SessionReader {
        let reader = readers.first { $0.key == key } ?? SessionReader(key: key)
        readers.removeAll { $0.key == key }
        readers.append(reader)
        if readers.count > Self.mostReaders { readers.removeFirst() }
        return reader
    }

    /// Reads the ends of the latest sessions, one after the other, before anybody opens them.
    private func prepareLatest() {
        guard let client, preparing == nil else { return }
        let latest = (talks.value?.sessions ?? []).filter { $0.isArchived != true }.sorted { $0.updated > $1.updated }.prefix(Self.prepared)
        let unread = latest.filter { talk in !readers.contains { $0.key == talk.key && $0.hasRead } }
        guard !unread.isEmpty else { return }
        preparing = Task {
            for talk in unread where self.client?.core === client.core {
                let reader = reader(of: talk.key)
                // A page that is open reads for itself.
                if !reader.hasRead { await reader.read(client) }
            }
            preparing = nil
        }
    }
    func readHelpers() async { await read(.helpers) }
    func readConventions() async { await read(.conventions) }
    func readKit() async { await read(.kit) }
    func readRunners() async { await read(.runners) }
    func readCloudflare() async { await read(.cloudflare) }
    func readCloudflareWorker(_ id: String) async { await read(.cloudflareWorker(id: id)) }
    func readCloudflareSite(_ id: String) async { await read(.cloudflareSite(id: id)) }
    func readLasting() async { await read(.lasting) }
    func readDeployed() async { await read(.deployed) }
    func readReleases() async { await read(.releases) }
    func readWebsites() async { await read(.websites) }
    func readStudios() async { await read(.studios) }
    func readUses(of machine: String) async { await read(.uses(machine: machine)) }
    func readTrees(of machine: String) async { await read(.trees(machine: machine)) }
    func readSteward(of project: String) async { await read(.steward(project: project)) }
    func readMail(of talk: TalkKey) async { await read(.mail(talk: talk)) }

    /// Gives why not, or nothing.
    func label(_ talk: Talk, name: String? = nil, isPinned: Bool? = nil, category: String? = nil) async -> String? {
        let name = (name ?? talk.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = await whyRefused { try await client?.perform(.label(talk: talk.key, name: name, isPinned: isPinned ?? talk.isPinned ?? false, category: category ?? talk.ownCategory ?? "")) }
        await readTalks()
        return problem
    }

    /// A name by the rules, from what was written there. Gives why not, or nothing.
    func nameAgain(_ talk: Talk) async -> String? {
        naming.insert(talk.key)
        defer { naming.remove(talk.key) }
        let problem = await whyRefused { try await client?.perform(.nameAgain(talk: talk.key)) }
        await readTalks()
        return problem
    }

    /// The project that a session belongs to, where it is one of those shown.
    func project(of talk: Talk) -> Project? { project(called: talk.project) }

    /// By its own name or that of one of its repositories, however it is written.
    func project(called name: String) -> Project? {
        let name = name.lowercased(), all = (projects.value ?? []) + hidden
        return all.first { $0.name.lowercased() == name } ?? all.first { $0.repositories.contains { $0.name.lowercased() == name } }
    }

    /// Whose work is done in a folder by that name: the project, one of its worktrees, or the folder around its repositories.
    /// Nil for a folder that belongs to none.
    func home(of folder: String) -> Project? {
        if let project = project(called: folder) { return project }
        let folder = folder.lowercased(), all = (projects.value ?? []) + hidden
        let trees = all.flatMap { project in project.repositories.map { (name: $0.name.lowercased(), project) } }.filter { folder.hasPrefix($0.name + "-") }
        if let tree = trees.max(by: { $0.name.count < $1.name.count }) { return tree.1 }
        let around = all.filter { $0.repositories.contains { $0.repository.lowercased().hasPrefix(folder + "/") } }
        return around.count == 1 ? around[0] : nil
    }

    private func readOwnIcons() async { if let client { await icons.readOwn(from: client) } }

    /// Does something on the machines, and then looks how they are.
    func command(_ deed: Deed) async throws {
        guard let client else { return }
        defer { Task { await readControl() } }
        try await client.perform(deed)
    }

    /// Each machine removes its own, one after the other, and tells how far it is.
    func putAway(_ entries: [WorktreeEntry]) async throws {
        for (machine, own) in Dictionary(grouping: entries, by: \.machine.id) {
            try await client?.perform(.putTreesAway(machine: machine, folders: own.map(\.tree.folder)))
            await readTrees(of: machine)
        }
    }

    /// Changes something about the projects, and then reads them again.
    func change(_ deed: Deed) async throws {
        guard let client else { return }
        try await client.perform(deed)
        await readProjects()
    }

    /// Changes what begins by itself, and then reads it again.
    func automate(_ deed: Deed) async throws {
        guard let client else { return }
        try await client.perform(deed)
        await readAutomations()
    }

    /// Asks for pictures or sets up what makes them, and then looks what came of it.
    func make(_ deed: Deed) async throws {
        guard let client else { return }
        try await client.perform(deed)
        await read(.studios)
        switch deed {
        case .setUp, .takeSetupAway: await read(.setups)
        case .holdModel: await read(.locals)
        default: break
        }
    }

    /// Changes what agents have at hand, and then reads it again.
    func changeKit(_ deed: Deed) async throws {
        guard let client else { return }
        try await client.perform(deed)
        await readKit()
    }

    func automation(_ id: String) -> Automation? { automations.value?.automations.first { $0.id == id } }

    /// Which projects use which, by these kinds of use.
    func graph(_ kinds: Set<NeedKind>) -> Graph { client?.core.graph(kinds: Array(kinds)) ?? Graph(rows: [], edges: []) }

    /// Every repository where a task can be set, with its project.
    var workplaces: [(project: String, repository: Repository)] {
        (projects.value ?? []).flatMap { project in project.repositories.filter(\.takesTasks).map { (project.name, $0) } }
    }

    /// Goes where a session begins, with a repository that no machine has yet.
    func begins(in repository: String) {
        (tab, paths[.sessions], beginsIn, beginsSession) = (.sessions, [], repository, true)
    }

    func setTask(_ text: String, agent: String = Run.request, in repository: String) async throws {
        try await change(.setTask(repository: repository, text: text, agent: agent))
    }

    func withdraw(_ task: String, in repository: String) async throws {
        // Read again also when it came too late, for then a run has it.
        defer { Task { await readProjects() } }
        try await client?.perform(.withdrawTask(repository: repository, task: task))
    }

    /// Reads one thing for as long as a page shows it. Several pages share the reading.
    func follow(_ feed: Feed) async {
        let follower = followers[feed] ?? Follower()
        followers[feed] = follower
        follower.count += 1
        if follower.loop == nil || follower.returns != watch.returns {
            follower.loop?.cancel()
            follower.returns = watch.returns
            follower.loop = Task { await keepReading(feed) }
        }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        follower.count -= 1
        // The next page mostly shows the same.
        if case .usage = feed {} else { await Task { try? await Task.sleep(for: .seconds(1)) }.value }
        guard follower.count == 0, followers[feed] === follower else { return }
        follower.loop?.cancel()
        followers[feed] = nil
    }

    private func keepReading(_ feed: Feed) async {
        // The first time it is asked how it is now, and from then on what is new.
        await read(feed)
        while !Task.isCancelled {
            let pause = await read(feed, wait: Self.wait)
            try? await Task.sleep(for: .seconds(pause))
        }
    }

    /// Seconds that the service may wait for something new before it answers.
    private static let wait = 25

    /// Reads all of these now, each by itself.
    func renew(_ feeds: Feed...) async {
        await withDiscardingTaskGroup { group in
            for feed in feeds { group.addTask { await self.read(feed) } }
        }
    }

    /// Shows what is on this device where nothing is shown yet, and then what the service says. Nothing is drawn again while it
    /// says the same.
    /// - Returns: Seconds until it is worth asking again.
    @discardableResult
    private func read(_ feed: Feed, wait: Int? = nil, isSeen: Bool = true) async -> Double {
        let pause = feedPause(feed: feed)
        guard let client else { return pause }
        let slot = slot(feed)
        func isOurs() -> Bool { client.core === self.client?.core }
        if slot.isEmpty, let kept = await client.remembered(feed), slot.isEmpty, isOurs() {
            slot.take(kept)
            await settleChains(feed)
        }
        do {
            let news = try await client.news(of: feed, wait: wait)
            guard isOurs() else { return pause }
            if news.told == nil { slot.take(news) } else { withAnimation(Moves.news) { slot.take(news) } }
            await settle(feed, isNew: news.told != nil, isSeen: isSeen)
            return news.pause
        } catch {
            // Given up because the page went away.
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled, isOurs() else { return pause }
            let trouble = Trouble(error)
            slot.fail(trouble)
            if trouble.isConnection { watch.lost() }
            return pause
        }
    }

    /// A chain is made of several answers, so it is made again when one of them is new.
    private func settleChains(_ feed: Feed) async {
        guard [.projects, .deployed, .releases, .runners].contains(feed), let client else { return }
        let news = await client.chains().filter { one in !hidden.contains { $0.name == one.project } }
        if client.core === self.client?.core, news != chains { withAnimation(Moves.news) { chains = news } }
    }

    func chain(of project: String) -> Chain? { chains.first { $0.project == project } }

    /// What else is to be done once there was an answer.
    private func settle(_ feed: Feed, isNew: Bool, isSeen: Bool) async {
        if isNew { await settleChains(feed) }
        guard feed == .projects || feed == .talks else { return }
        if let client { await icons.readOwn(from: client) }
        if feed == .talks, isSeen, tab == .sessions { prepareLatest() }
        guard client != nil, store != nil else { return }
        if feed == .projects, isNew { await notices.take(outlook, isSeen: isSeen) }
        // One that is open elsewhere ends without a word, so that time alone can change it.
        if feed == .talks, let all = talks.value?.sessions { await notices.take(all, isSeen: isSeen, isMuted: seenTalks.isMuted) }
    }

    private subscript<Key: Hashable, Value>(_ path: ReferenceWritableKeyPath<AppModel, [Key: Loaded<Value>]>, _ key: Key) -> Loaded<Value> {
        get { self[keyPath: path][key] ?? Loaded() }
        set { self[keyPath: path][key] = newValue }
    }

    /// Where each feed is shown from.
    private func slot(_ feed: Feed) -> any Slot {
        switch feed {
        case .projects:
            Shown(self, \.projects) { [self] in if case .projects(let changed, let order, let outlook) = $0 { take(changed, in: order, outlook) } else { nil } }
        case .runs: Shown(self, \.runs) { if case .runs(let it) = $0 { it } else { nil } }
        case .results: Shown(self, \.results) { if case .results(let it) = $0 { it } else { nil } }
        case .control: Shown(self, \.control) { if case .control(let it) = $0 { it } else { nil } }
        case .lasting: Shown(self, \.lasting) { if case .lasting(let it) = $0 { it } else { nil } }
        case .providers: Shown(self, \.providers) { if case .providers(let it) = $0 { it } else { nil } }
        case .talks: Shown(self, \.talks) { if case .talks(let it) = $0 { it } else { nil } }
        case .automations: Shown(self, \.automations) { if case .automations(let it) = $0 { it } else { nil } }
        case .helpers: Shown(self, \.helpers) { if case .helpers(let it) = $0 { it.helpers } else { nil } }
        case .conventions: Shown(self, \.conventions) { if case .conventions(let it) = $0 { it } else { nil } }
        case .kit: Shown(self, \.kit) { if case .kit(let it) = $0 { it } else { nil } }
        case .runners: Shown(self, \.runners) { if case .runners(let it) = $0 { it } else { nil } }
        case .deployed: Shown(self, \.deployed) { if case .deployed(let it) = $0 { it } else { nil } }
        case .releases: Shown(self, \.releases) { if case .releases(let it) = $0 { it } else { nil } }
        case .websites: Shown(self, \.websites) { if case .websites(let it) = $0 { it } else { nil } }
        case .cloudflare: Shown(self, \.cloudflare) { if case .cloudflare(let it) = $0 { it } else { nil } }
        case .cloudflareWorker(let id): Shown(self, \.[\.cloudflareWorkers, id]) { if case .cloudflareWorker(let it) = $0 { it } else { nil } }
        case .cloudflareSite(let id): Shown(self, \.[\.cloudflareSites, id]) { if case .cloudflareSite(let it) = $0 { it } else { nil } }
        case .studios: Shown(self, \.studios) { if case .studios(let it) = $0 { it } else { nil } }
        case .gallery: Shown(self, \.gallery) { if case .gallery(let it) = $0 { it } else { nil } }
        case .locals: Shown(self, \.locals) { if case .locals(let it) = $0 { it } else { nil } }
        case .setups: Shown(self, \.setups) { if case .setups(let it) = $0 { it } else { nil } }
        case .usage(let days): Shown(self, \.[\.usages, days]) { if case .usage(let it) = $0 { it } else { nil } }
        case .vitals(let machine): Shown(self, \.[\.vitals, machine]) { if case .vitals(let it) = $0 { it } else { nil } }
        case .uses(let machine): Shown(self, \.[\.uses, machine]) { if case .uses(let it) = $0 { it } else { nil } }
        case .trees(let machine): Shown(self, \.[\.trees, machine]) { if case .trees(let it) = $0 { it } else { nil } }
        case .steward(let project): Shown(self, \.[\.stewards, project]) { if case .steward(let it) = $0 { it } else { nil } }
        case .pull(let talk): Shown(self, \.[\.pulls, talk]) { if case .pull(let it) = $0 { it } else { nil } }
        case .mail(let talk): Shown(self, \.[\.mails, talk]) { if case .mail(let it) = $0 { it } else { nil } }
        }
    }

    // Something small, which says nothing that a page would miss.
    /// Without waiting for the next look. Once the computer answers, all pages read again.
    func lookAgain() async {
        guard await isBack() else { return }
        watch.stop()
        watch.lost()
    }

    private func isBack() async -> Bool {
        guard let client else { return true }
        return (try? await client.ownIcons()) != nil
    }
}

/// A place where answers of one kind are shown from.
@MainActor
private protocol Slot {
    var isEmpty: Bool { get }
    func take(_ news: FeedNews)
    func fail(_ trouble: Trouble)
}

private struct Shown<Value: Sendable>: Slot {
    let app: AppModel
    let path: ReferenceWritableKeyPath<AppModel, Loaded<Value>>
    let read: (FeedAnswer) -> Value?

    init(_ app: AppModel, _ path: ReferenceWritableKeyPath<AppModel, Loaded<Value>>, _ read: @escaping (FeedAnswer) -> Value?) {
        (self.app, self.path, self.read) = (app, path, read)
    }

    var isEmpty: Bool { app[keyPath: path].value == nil }
    func fail(_ trouble: Trouble) { app[keyPath: path].trouble = trouble }

    func take(_ news: FeedNews) {
        if let value = news.told.flatMap(read) { app[keyPath: path] = Loaded(value: value, at: news.at) } else {
            app[keyPath: path].at = news.at
            if app[keyPath: path].trouble != nil { app[keyPath: path].trouble = nil }
        }
    }
}
