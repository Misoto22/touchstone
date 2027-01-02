import Foundation

/// Speaks with `touchstone serve`. What is asked for, and what an answer means, is up to the core; this only carries it.
struct Client: Sendable {
    let server: URL
    let session: URLSession
    let core: Core
    /// Nil keeps none.
    private let ends: SessionEnds?

    /// - Parameter folder: Where the last answers are kept. Nil keeps none.
    init(server: URL, session: URLSession = .service, folder: URL? = nil) {
        (self.server, self.session) = (server, session)
        ends = folder.map { SessionEnds(folder: $0.appending(path: "sessions", directoryHint: .isDirectory)) }
        core = Core(server: server.absoluteString, folder: folder?.path(percentEncoded: false))
    }

    /// - Parameter wait: Seconds that it may take until there is something new.
    @concurrent func news(of feed: Feed, wait: Int? = nil) async throws -> FeedNews {
        try core.take(feed: feed, reply: await send(core.ask(feed: feed, wait: wait.map(UInt32.init))), now: .now)
    }

    /// What this device still knows of it.
    @concurrent func remembered(_ feed: Feed) async -> FeedNews? { core.remembered(feed: feed) }

    /// Has something done, or says why not.
    @discardableResult
    func perform(_ deed: Deed) async throws -> Done { try deedDone(reply: await send(deedRequest(deed: deed))) }

    func picture(_ question: Question) async throws -> Data? { try readPicture(reply: await ask(question)) }
    func ownIcons() async throws -> [String: String] { try readOwnIcons(reply: await ask(.ownIcons)) }
    func systems() async throws -> [SimulatorSystem] { try readSystems(reply: await ask(.systems)) }
    func apps(on simulator: String) async throws -> [SimulatorInstalled] { try readApps(reply: await ask(.apps(simulator: simulator))) }
    func jobs(of run: Int, in repository: String) async throws -> CiJobs { try readJobs(reply: await ask(.jobs(repository: repository, run: run))) }
    func steps(of job: Int, of run: Int, in repository: String) async throws -> CiSteps { try readSteps(reply: await ask(.steps(repository: repository, run: run, job: job))) }
    /// - Parameter before: What came before this line. Nil: the part that matters.
    @concurrent func log(of job: Int, of run: Int, in repository: String, before: Int? = nil) async throws -> CiLog { try readJobLog(reply: await ask(.jobLog(repository: repository, run: run, job: job, before: before, after: nil))) }
    func offer(of repository: String) async throws -> CiOffer { try readOffer(reply: await ask(.offer(repository: repository))) }
    func between(_ base: String, and head: String, in repository: String) async throws -> CiBetween { try readBetween(reply: await ask(.between(repository: repository, base: base, head: head))) }
    /// The environments that a run waits for a yes to.
    func waiting(_ run: Int, in repository: String) async throws -> [CiWaiting] { try readWaiting(reply: await ask(.waiting(repository: repository, run: run))) }
    /// How a change gets to people in each project, as far as it is known.
    @concurrent func chains() async -> [Chain] { core.chains() }
    func findings(of talk: TalkKey) async throws -> [CiFinding] { try readFindings(reply: await ask(.findings(talk: talk))) }
    /// - Parameter isLast: Only since the last commit.
    @concurrent func changes(of talk: TalkKey, isLast: Bool) async throws -> Changes { try readChanges(reply: await ask(.changes(talk: talk, isLast: isLast))) }
    /// Nil: they are as they were.
    @concurrent func names(of files: FilesOf, tag: String?) async throws -> FileTree? {
        let reply = try await send(namesRequest(of: files, tag: tag))
        return reply.status == 304 ? nil : try FileTree.read(reply: reply)
    }
    /// - Parameter isMeant: Also where it often holds a secret.
    @concurrent func file(_ path: String, of files: FilesOf, start: Int = 0, tag: String? = nil, isMeant: Bool = false) async throws -> FileAnswer {
        try readFile(reply: await send(fileRequest(of: files, path: path, start: start, tag: tag, isMeant: isMeant)))
    }
    /// In the place of the version with that tag, and of no other.
    @concurrent func save(_ data: Data, to path: String, of files: FilesOf, tag: String, isMeant: Bool) async throws -> FileSaved {
        try readSaved(reply: await send(saveRequest(of: files, path: path, tag: tag, data: data, isMeant: isMeant)))
    }
    @concurrent func seek(_ words: String) async throws -> Sought { try readSought(reply: await ask(.seek(words: words))) }
    @concurrent func commands(in place: HintPlace) async throws -> [TalkCommand] { try readCommands(reply: await ask(.commands(machine: place.machine, folder: place.folder, session: place.session))) }
    @concurrent func files(in place: HintPlace, like words: String) async throws -> [String] { try readFiles(reply: await ask(.files(machine: place.machine, folder: place.folder, words: words))) }
    /// - Parameter wait: Seconds that what comes `after` may take until there is some.
    @concurrent func saying(_ talk: TalkKey, after: Int? = nil, before: Int? = nil, wait: Int? = nil, isFar: Bool = false) async throws -> Saying {
        let reply = try await ask(.saying(talk: talk, after: after, before: before, wait: wait.map(UInt32.init), isFar: isFar)), piece = try readSaying(reply: reply)
        // The latest piece is what the page opens with the next time.
        if after == nil, before == nil { ends?.keep(reply.body, of: talk) }
        return piece
    }

    @concurrent func told(of use: String, in talk: TalkKey) async throws -> SayingUse { try readUse(reply: await ask(.use(talk: talk, use: use))) }
    @concurrent func plan(of talk: TalkKey) async throws -> TalkPlan { try readTasks(reply: await ask(.tasks(talk: talk))) }

    /// The end of a session as it was read last, from this device.
    @concurrent func rememberedSaying(_ talk: TalkKey) async -> Saying? {
        guard let body = ends?.read(talk) else { return nil }
        return try? readSaying(reply: Reply(status: 200, body: body, tag: nil, at: nil, waited: false))
    }

    private func ask(_ question: Question) async throws -> Reply { try await send(questionRequest(question: question)) }

    /// Takes away what was kept of this computer.
    func forget() {
        core.forget()
        ends?.forget()
    }

    /// The address of a line that stays open.
    func url(of line: Line) -> URL {
        var parts = URLComponents(url: url(linePath(line: line)), resolvingAgainstBaseURL: false)
        parts?.scheme = server.scheme == "https" ? "wss" : "ws"
        return parts?.url ?? server
    }

    private func url(_ path: String) -> URL {
        let base = server.absoluteString
        return URL(string: base + (base.hasSuffix("/") ? "" : "/") + path) ?? server
    }

    @concurrent private func send(_ request: Request) async throws -> Reply {
        var asked = URLRequest(url: url(request.path), timeoutInterval: request.timeout)
        (asked.httpMethod, asked.httpBody) = (request.method, request.body)
        for header in request.headers { asked.setValue(header.value, forHTTPHeaderField: header.name) }
        let (data, response) = try await session.data(for: asked)
        guard let response = response as? HTTPURLResponse else { throw Trouble.Stranger }
        func header(_ name: String) -> String? { response.value(forHTTPHeaderField: name) }
        return Reply(
            status: UInt16(response.statusCode), body: data, tag: header("ETag"), at: header("Touchstone-At"), waited: header("Preference-Applied") != nil)
    }
}

extension URLSession {
    /// Nothing is kept: every answer is about this moment.
    static let service: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Each page that is followed keeps a line open until there is news. With the usual six a new question stood in line behind them.
        configuration.httpMaximumConnectionsPerHost = 64
        return URLSession(configuration: configuration)
    }()
}
