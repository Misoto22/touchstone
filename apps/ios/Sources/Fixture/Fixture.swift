#if DEBUG
import CoreGraphics
import Foundation
import MisotoFoundation
import SwiftUI

/// `-fixture` starts the app on made-up data (Fixtures/fixtures.json) with no service (with `-welcome` before it is connected), for looking at screens and for
/// tests. `-server 127.0.0.1:8642` starts it on that one, keeping nothing. `-tab machines -machine mini`, `-task`, `-settings`, `-usage` and
/// `-project name -agent audit` open where a screenshot is wanted (see `places`). Compiled out of Release.
enum Fixture {
    static let server = URL(string: "https://fixture.invalid")!

    @MainActor
    static func launched(_ arguments: [String] = CommandLine.arguments) -> AppModel? {
        func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first } }
        let app: AppModel
        if arguments.contains("-fixture") {
            app = AppModel(client: arguments.contains("-welcome") ? nil : Client(server: server, session: session), store: nil, session: session)
            Dictation.script = spoken
            // Each start with made-up data is the first one.
            for page in ["screen", "terminal"] { UserDefaults.standard.removeObject(forKey: "remote.\(page).side") }
        } else if let server = value("-server").flatMap(ServerAddress.url(from:)) {
            app = AppModel(client: Client(server: server), store: nil)
            Dictation.recording = value("-sound").flatMap { try? Data(contentsOf: URL(filePath: $0)) }
        } else {
            return nil
        }
        app.tab = value("-tab").flatMap(AppTab.init) ?? .projects
        app.paths[app.tab] = places(value, arguments.contains)
        if arguments.contains("-new") { app.draft = Draft(project: value("-project")) }
        if arguments.contains("-task") { app.draft = Draft(kind: .task) }
        if arguments.contains("-send") { app.draft = Draft(kind: .run) }
        if arguments.contains("-begin") { (app.tab, app.beginsSession) = (.sessions, true) }
        if arguments.contains("-found") { app.draft = Draft(kind: .project) }
        if arguments.contains("-build") { app.draft = Draft(kind: .build) }
        if arguments.contains("-automate") { app.draft = Draft(kind: .automation, automation: value("-automation"), start: value("-start").flatMap(StartingPoint.init)) }
        if arguments.contains("-create") { app.draft = Draft(kind: .simulator) }
        // `-side "Why?"` asks that beside the session that is open, and `-second codex` lets its first model answer its last question too. Without words: before it is asked.
        if case .session(let key) = app.paths[app.tab]?.last, arguments.contains("-side") || arguments.contains("-second") { Task { await ask(app, key, side: value("-side"), second: value("-second")) } }
        app.iconFor = value("-icon")
        app.remote = value("-screen").map(Remote.screen) ?? value("-terminal").map(Remote.terminal)
        app.showsSettings = arguments.contains("-settings")
        app.showsUsage = arguments.contains("-glance")
        app.showsSearch = arguments.contains("-find")
        app.showsKeys = arguments.contains("-keys")
        // `-files` and `-file path` of the open session, or of the checkout of `-project`, and `-line 12` in it.
        let of = app.session(in: .part).map { FilesOf.session(talk: $0) } ?? value("-project").map { .checkout(machine: "studio", folder: "/Users/me/code/\($0)") }
        let line = value("-line").flatMap(Int.init)
        if let of {
            if arguments.contains("-files") { app.paths[app.tab, default: []].append(.files(of)) }
            if let path = value("-file") { app.paths[app.tab, default: []].append(.file(of, path, line: line)) }
        }
        #if os(macOS)
            PaneTrial.begin(app, value, arguments.contains, files: of, line: line)
        #endif
        if let session = value("-apart") { app.apart = .init(machine: "studio", provider: "claude", id: session) }
        if let session = value("-muted") { app.seenTalks.mute(.init(machine: value("-on") ?? "studio", provider: "claude", id: session), true) }
        if arguments.contains("-tour") { tour(app) }
        // `-write` puts words where the page is that is open, with what can be put in there.
        if let words = value("-write") {
            let writing = if case .session(let key)? = app.paths[app.tab]?.last { app.drafts.of(key) } else { app.drafts.of(Drafts.new) }
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                writing.put(words)
                if ProcessInfo.processInfo.arguments.contains("-pasted") { writing.add((1...400).map { "12:04:\($0) worker \($0 % 7) finished its part" }.joined(separator: "\n")) }
                writing.hints.look(words, at: words.endIndex)
            }
        }
        if arguments.contains("-frames") { FixtureFrames.watch() }
        #if os(macOS)
            if arguments.contains("-measure") { LongTalk.measure(app) }
        #endif
        return app
    }

    @MainActor
    private static func ask(_ app: AppModel, _ key: TalkKey, side: String?, second: String?) async {
        try? await Task.sleep(for: .seconds(2))
        app.ask(beside: key, side == nil ? .second : .question)
        if let side, !side.hasPrefix("-") { _ = await app.aside?.ask(side, as: nil, app.client) }
        if app.providers.value == nil { await app.readProviders() }
        if let second, let model = app.providers.value?.first(where: { $0.id == second })?.models.first { _ = await app.aside?.ask(Choice(provider: second, name: model.name, effort: ""), again: app.reader(of: key).lastQuestion ?? "", app.client) }
    }

    /// From page to page, a second each and for ever, for films of how they change.
    @MainActor
    private static func tour(_ app: AppModel) {
        let steps: [() -> Void] = [
            { app.tab = .sessions }, { app.tab = .machines }, { app.tab = .projects }, { app.open("lantern") }, { app.paths[app.tab] = [] }, { app.draft = Draft(kind: .task) }, { app.draft = nil },
        ]
        Task {
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled {
                for step in steps {
                    step()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    /// The page a screenshot is wanted of, with those before it.
    private static func places(_ value: (String) -> String?, _ has: (String) -> Bool) -> [Place] {
        let project = value("-project")
        var places: [Place] = project.map { [.project($0, value("-part").flatMap(Place.Part.init) ?? .overview)] } ?? []
        if let project, let agent = value("-agent") { places.append(.agent(agent, project: project)) }
        if let project, let list = value("-list").flatMap(Place.List.init) { places.append(.list(list, project: project)) }
        if let topic = value("-topic").flatMap(Topic.init) { places.append(.topic(topic, project: project)) }
        if let run = value("-run") { places.append(.run(run)) }
        if let flow = value("-workflow").flatMap(Int.init), let repository = value("-of") { places.append(.workflow(flow, in: repository)) }
        if has("-findings") { places.append(.findings(.init(machine: "studio", provider: "claude", id: "s20"), in: "example/lantern")) }
        if let machine = value("-machine") { places.append(.machine(machine, value("-part").flatMap(Place.Side.init) ?? .now)) }
        if let program = value("-program") { places.append(.program(program, on: value("-on") ?? "studio")) }
        if let session = value("-session") { places.append(.session(.init(machine: value("-on") ?? "studio", provider: value("-with") ?? "claude", id: session))) }
        if has("-changed"), case .session(let key) = places.last { places.append(.changes(key)) }
        if has("-mail"), case .session(let key) = places.last {
            places.append(.mail(key))
            if let pair = value("-mail"), !pair.hasPrefix("-") { places.append(.mailThread(key, pair)) }
        }
        if let project = value("-steward") { places.append(.steward(project)) }
        if let id = value("-deployed") { places.append(.deployed(id.replacingOccurrences(of: "+", with: " "))) }
        if let bundle = value("-release") { places.append(.release(bundle)) }
        if let host = value("-website") { places.append(.website(host)) }
        if let host = value("-host") { places.append(.runnerHost(host)) }
        if let simulator = value("-simulator") { places.append(.simulator(simulator)) }
        if let repository = value("-staff") { places.append(.staff(repository)) }
        if let automation = value("-automation") { places.append(.automation(automation)) }
        if let worker = value("-cloudflare-worker") { places.append(.cloudflareWorker(worker)) }
        if let site = value("-cloudflare-site") { places.append(.cloudflareSite(site)) }
        let plain: [(String, Place)] = [
            ("-results", .results), ("-history", .history), ("-shelves", .shelves), ("-simulators", .simulators), ("-apps", .apps), ("-automations", .automations), ("-models", .models), ("-usage", .usage), ("-local", .local(.models)), ("-pictures", .local(.pictures)),
            ("-dependencies", .dependencies), ("-conventions", .conventions(project)), ("-kit", .kit(project)), ("-runners", .runners), ("-worktrees", .worktrees(project ?? "lantern")), ("-search", .search), ("-deployments", .deployments), ("-releases", .releases), ("-websites", .websites), ("-cloudflare", .cloudflare), ("-meter", .cloudflareMeter("Harbour", value("-meter") ?? "workers-cpu")),
        ]
        return places + plain.filter { has($0.0) }.map(\.1)
    }

    /// As the model hears it, look by look: it takes back a word now and then.
    private static let spoken = [
        "", "The cart", "The cart still", "The cart still hangs when", "The cart still hangs when the payment", "The cart still hangs when the payment answers late.",
        "The cart still hangs when the payment answers late. Look at", "The cart still hangs when the payment answers late. Look at the timeout",
        "The cart still hangs when the payment answers late. Look at the timeout, 然后", "The cart still hangs when the payment answers late. Look at the timeout, 然后把测试也",
        "The cart still hangs when the payment answers late. Look at the timeout, 然后把测试也跑一遍。",
    ]

    fileprivate static var isOn: Bool { CommandLine.arguments.contains("-fixture") }

    /// With made-up data, what would leave the app is said on the error stream and not done. True: it was.
    static func says(_ what: String) -> Bool {
        if isOn { FileHandle.standardError.write(Data("outside: \(what)\n".utf8)) }
        return isOn
    }

    /// The screen of a Mac, with `-locked` or `-asks` as it is before it may be seen.
    static var mac: (MacScreen, CGImage)? {
        guard isOn, let picture = FixtureScreen.picture(of: "PAD", width: 2000).flatMap({ Pixels.read($0) }) else { return nil }
        let has = CommandLine.arguments.contains, screens = [MacScreenDisplay(id: 1, name: "Built-in Display", width: 1512, height: 982), .init(id: 2, name: "Studio Display", width: 2560, height: 1440)]
        return (MacScreen(sees: !has("-asks"), touches: !has("-asks"), isLocked: has("-locked"), front: "Safari", screens: screens), picture)
    }

    /// With `-writes` the session that is open writes an answer.
    static var written: String? {
        guard CommandLine.arguments.contains("-writes") else { return nil }
        return """
            ## What was wrong

            The cart was read **before** the storage was ready, so it was empty after every visit. I changed three things:

            1. `restore()` waits for the storage and only then fills the cart.
            2. What is older than a week is thrown away when it is read.
            3. A change is written at once, and not when the page is closed.

            ```ts
            const kept = await read(KEPT)
            return kept && Date.now() - kept.at < WEEK ? kept.items : []
            ```

            The tests pass. One thing is left to decide: whether somebody who signs in on another device should find the same cart there. That needs a place on the server, and I would do it in a change of its own.
            """
    }

    static var terminal: String? {
        guard isOn else { return nil }
        return [
            "\u{1b}[32mme@studio\u{1b}[0m \u{1b}[34m~/code/lantern\u{1b}[0m $ git status -sb", "## \u{1b}[32mfeat/cart\u{1b}[0m...\u{1b}[31morigin/feat/cart\u{1b}[0m", " \u{1b}[31mM\u{1b}[0m src/cart/store.ts", "\u{1b}[31m??\u{1b}[0m src/cart/store.test.ts",
            "\u{1b}[32mme@studio\u{1b}[0m \u{1b}[34m~/code/lantern\u{1b}[0m $ pnpm test cart", " \u{1b}[32m✓\u{1b}[0m keeps the cart for a week \u{1b}[2m12 ms\u{1b}[0m", " \u{1b}[32m✓\u{1b}[0m 购物车过期后会清空 \u{1b}[2m8 ms\u{1b}[0m", "", " \u{1b}[1mTests\u{1b}[0m  \u{1b}[32m2 passed\u{1b}[0m", "\u{1b}[32mme@studio\u{1b}[0m \u{1b}[34m~/code/lantern\u{1b}[0m $ ",
        ].joined(separator: "\r\n")
    }

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureAnswers.self]
        return URLSession(configuration: configuration)
    }
}

extension View {
    /// Links are followed, unless the data is made up.
    @ViewBuilder
    func staysInside() -> some View {
        if Fixture.isOn { environment(\.openURL, OpenURLAction { Fixture.says("open \($0.absoluteString)") ? .handled : .systemAction }) } else { self }
    }
}

/// Answers from the file. Its times are seconds from now: `"@-90"` is a minute and a half ago. Or they are what a clock shows:
/// `"D3"` is the day of three days ago. `"=09:00"` is nine the next time, `"=09:00-2"` two days before that, and `"=:00-1"` the last full hour.
final class FixtureAnswers: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        // `-away` and `-offline`: nothing answers.
        for (argument, code) in [("-away", URLError.cannotConnectToHost), ("-offline", .notConnectedToInternet)] where CommandLine.arguments.contains(argument) {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        if url.path().hasPrefix("/v1/files/"), let (status, body, tag) = FixtureFiles.answer(to: request, url) {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["ETag": tag])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        // What is sent is taken, and changes nothing.
        let isSent = request.httpMethod != "GET"
        if isSent { _ = Fixture.says("\(request.httpMethod ?? "") \(url.path())") }
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Int? { asked.first { $0.name == name }?.value.flatMap(Int.init) }
        // What was before takes its time, as it does on a machine, so that the way there can be seen.
        if number("before") != nil { Thread.sleep(forTimeInterval: 1) }
        let body = isSent ? Data(#"{"id": "made-up"}"#.utf8) : Self.body(url.path() + (number("before") == nil ? "" : "/before"), words: asked.first { $0.name == "words" }?.value ?? "", days: number("days") ?? 30, width: number("width") ?? 400, isLater: number("after") != nil, isSmall: asked.contains { $0.name == "small" })
        let response = HTTPURLResponse(url: url, statusCode: isSent ? 201 : body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data(#"{"problem": "there is nothing made up for this"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(_ path: String, words: String, days: Int, width: Int, isLater: Bool, isSmall: Bool) -> Data? {
        let parts = path.split(separator: "/")
        if parts.last == "icon" {
            return Bundle.main.url(forResource: "icon-\(parts[parts.count - 2])", withExtension: "png").flatMap { try? Data(contentsOf: $0) }
        }
        if parts.last == "picture" { return FixtureScreen.picture(of: String(parts[parts.count - 2]), width: width) }
        if parts.dropLast().last == "pictures", parts.first != "pictures", let id = parts.last { return FixtureScreen.picture(of: String(id), width: width) }
        if path.contains("/control/shells/"), let model = parts.last { return FixtureScreen.shell(of: String(model)) }
        if CommandLine.arguments.contains("-long"), path == "/v1/sessions/studio/claude/s1" { return FixtureTalk.long(isLater: isLater) }
        guard let file = Bundle.main.url(forResource: "fixtures", withExtension: "json"), let data = try? Data(contentsOf: file),
            var all = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let made = FixturePaintings.answer(path, all, isSmall: isSmall) { return made }
        if let gallery = all["/v1/gallery"] as? [String: Any], path == "/v1/gallery", CommandLine.arguments.contains("-many") { all[path] = FixturePaintings.many(gallery) }
        // `-asleep`: nothing makes pictures now.
        if CommandLine.arguments.contains("-asleep"), path == "/v1/pictures", let studios = (all[path] as? [String: Any])?["studios"] as? [[String: Any]] {
            all[path] = ["studios": studios.prefix(1).map { $0.merging(["problem": "ComfyUI does not answer", "works": [Any](), "models": [Any]()]) { $1 } }]
        }
        guard let answer = all[path] ?? (parts.last == "apps" ? all["apps"] : nil)
        else { return nil }
        // `-long 40`: what was said in a session, as many times.
        if parts.count == 5, parts[1] == "sessions", !isLater, let at = CommandLine.arguments.firstIndex(of: "-long"), let times = CommandLine.arguments.dropFirst(at + 1).first.flatMap(Int.init), var saying = answer as? [String: Any] {
            let said = ((all["/v1/sessions/studio/claude/s1"] as? [String: Any])?["items"] as? [[String: Any]] ?? []).filter { $0["pictures"] == nil && $0["kind"] as? String != "mail" }
            let again: [[String: Any]] = (0..<times).flatMap { time in said.map { item in item.merging((item["id"] as? String).map { ["id": "\($0)-\(time)"] } ?? [:]) { $1 } } }
            saying["items"] = again + (saying["items"] as? [[String: Any]] ?? [])
            return try? JSONSerialization.data(withJSONObject: timed(saying))
        }
        if parts.last == "found", var sought = answer as? [String: Any] {
            sought["found"] = (sought["found"] as? [[String: Any]])?.filter { ($0["places"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.match(words) }
            return try? JSONSerialization.data(withJSONObject: timed(sought))
        }
        if parts.last == "files", var told = answer as? [String: Any] {
            told["files"] = (told["files"] as? [String])?.filter { Hints.has($0.lowercased(), words.lowercased()) }
            return try? JSONSerialization.data(withJSONObject: told)
        }
        // `-long`: a session with 300 passages.
        if path.contains("/sessions/"), !isLater, ProcessInfo.processInfo.arguments.contains("-long"), let saying = answer as? [String: Any], let items = saying["items"] as? [[String: Any]] {
            let more = (0..<28).flatMap { round in items.map { item in (item["id"] as? String).map { item.merging(["id": "\(round)-\($0)"]) { $1 } } ?? item } }
            return try? JSONSerialization.data(withJSONObject: timed(saying.merging(["items": more]) { $1 }))
        }
        if parts.last == "jobs", CommandLine.arguments.contains("-plays"), let run = answer as? [String: Any] { return try? JSONSerialization.data(withJSONObject: FixtureRun.playing(run)) }
        if parts.last == "vitals", let machine = answer as? [String: Any] { return try? JSONSerialization.data(withJSONObject: timed(FixtureVitals.moving(machine))) }
        if parts.last == "usage", let usage = answer as? [String: Any] { return try? JSONSerialization.data(withJSONObject: FixtureUsage.lately(usage, days: days)) }
        // `-none`: nobody has written one yet.
        if parts.last == "automations", ProcessInfo.processInfo.arguments.contains("-none"), let all = answer as? [String: Any] {
            return try? JSONSerialization.data(withJSONObject: timed(all.merging(["automations": [Any]()]) { $1 }))
        }
        // `-endless`: however far one reads back, there is more.
        if parts.last == "before", ProcessInfo.processInfo.arguments.contains("-endless"), let saying = answer as? [String: Any] {
            return try? JSONSerialization.data(withJSONObject: timed(saying.merging(["start": 400]) { $1 }))
        }
        // Nothing was said since.
        if isLater, let saying = answer as? [String: Any] { return try? JSONSerialization.data(withJSONObject: timed(saying.merging(["items": [Any]()]) { $1 })) }
        return try? JSONSerialization.data(withJSONObject: timed(answer))
    }

    private static func shown(_ text: String) -> Date? {
        guard let told = text.wholeMatch(of: /=(\d\d)?:(\d\d)(-\d+)?/), let minute = Int(told.2) else { return nil }
        let next = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: told.1.flatMap { Int($0) }, minute: minute), matchingPolicy: .nextTime)
        return next.flatMap { Calendar.current.date(byAdding: told.1 == nil ? .hour : .day, value: told.3.flatMap { Int($0) } ?? 0, to: $0) }
    }

    fileprivate static func timed(_ value: Any) -> Any {
        switch value {
        case let text as String:
            // Some times are seconds since 1970.
            text.hasPrefix("=") ? shown(text)?.formatted(.iso8601) ?? text : text.hasPrefix("#") ? Double(text.dropFirst()).map { Date.now.addingTimeInterval($0).timeIntervalSince1970 } ?? text as Any
                : text.hasPrefix("D") && Int(text.dropFirst()) != nil ? Date.now.addingTimeInterval(-86_400 * Double(text.dropFirst())!).formatted(.iso8601.year().month().day())
                : text.hasPrefix("@") ? Double(text.dropFirst()).map { Date.now.addingTimeInterval($0).formatted(.iso8601) } ?? text : text
        case let list as [Any]: list.map(timed)
        case let object as [String: Any]: object.mapValues(timed)
        default: value
        }
    }
}

/// With `-long`: a session of three hundred passages, the last of them an answer of twenty thousand letters.
private enum FixtureTalk {
    static func long(isLater: Bool) -> Data? {
        let code = "```ts\nexport async function restore(now = Date.now()): Promise<Item[]> {\n  // Older than a week is as good as gone.\n  const kept = await read<Kept>(\"cart\")\n  return kept && now - kept.at < 7 * DAY ? kept.items : []\n}\n```"
        let answer = "The cart is **kept for a week** now, in `src/cart/store.ts`. What that means:\n\n- It is read before the page is shown\n- It is written after each change, and not when the page is closed\n\n\(code)\n\nThe tests pass."
        var items: [[String: Any]] = []
        for round in 0..<100 {
            items.append(["kind": "user", "at": "@-\(90_000 - round * 600)", "text": "Round \(round): keep the cart for a week, and say what it costs to do the same on the server."])
            for step in 0..<3 {
                items.append(["kind": "tool", "at": "@-\(89_990 - round * 600)", "id": "u\(round)-\(step)", "tool": ["Read", "Edit", "Bash"][step], "text": "src/cart/store\(round).ts"])
                items.append(["kind": "ended", "id": "u\(round)-\(step)", "ok": true, "text": ""])
            }
            items.append(["kind": "text", "at": "@-\(89_900 - round * 600)", "text": round < 99 ? answer : Array(repeating: answer, count: 20_000 / answer.count + 1).joined(separator: "\n\n")])
        }
        let whole: [String: Any] = ["at": "@0", "start": 0, "next": 900, "is_running": false, "problem": "", "items": isLater ? [] : items]
        return try? JSONSerialization.data(withJSONObject: FixtureAnswers.timed(whole))
    }
}

/// Gives the days of the file, `D0` being today, their dates, and leaves out those nobody asked for.
private enum FixtureUsage {
    static func lately(_ usage: [String: Any], days: Int) -> [String: Any] {
        let rows = (usage["rows"] as? [[String: Any]] ?? []).compactMap { row -> [String: Any]? in
            guard let back = (row["day"] as? String).flatMap({ Int($0.dropFirst()) }), back < days else { return nil }
            return row.merging(["day": Date.now.addingTimeInterval(Double(back) * -86_400).formatted(Usage.dayStyle)]) { $1 }
        }
        return usage.merging(["rows": rows, "days": days]) { $1 }
    }
}

/// Gives a machine from the file a past, and lets what it says now move a little.
private enum FixtureVitals {
    static func moving(_ machine: [String: Any]) -> [String: Any] {
        guard var now = machine["now"] as? [String: Any] else { return machine }
        func number(_ key: String) -> Double? { (now[key] as? NSNumber)?.doubleValue }
        func wave(_ value: Double, _ at: Double, _ swing: Double) -> Double { value * (1 + swing * (sin(at / 9) * 0.6 + sin(at / 2.3) * 0.3 + sin(at * 1.7) * 0.1)) }
        let minute = (Date.now.timeIntervalSinceReferenceDate / 60).truncatingRemainder(dividingBy: 10_000), total = number("memory_total") ?? 1
        let past = (1...180).reversed().map { back -> [String: Any] in
            var one: [String: Any] = ["at": "@-\(back * 60)"]
            for (key, swing) in [("processor", 0.7), ("graphics", 0.8), ("celsius", 0.12), ("received", 0.9), ("sent", 0.9)] {
                if let value = number(key) { one[key] = wave(value, minute.rounded(.down) - Double(back), swing) }
            }
            if let memory = number("memory") { one["memory"] = wave(memory / total, minute.rounded(.down) - Double(back), 0.06) }
            return one
        }
        for key in ["processor", "graphics", "received", "sent"] { if let value = number(key) { now[key] = wave(value, minute * 20, 0.25) } }
        return machine.merging(["now": now, "past": past]) { $1 }
    }
}

/// `-plays`: a run that begins when the app does and goes by twelve times as fast, for films of it and to measure how it moves.
private enum FixtureRun {
    private static let begun = Date.now, pace = 12.0

    static func playing(_ run: [String: Any]) -> [String: Any] {
        guard var stages = run["stages"] as? [[String: Any]], let jobs = run["jobs"] as? [[String: Any]] else { return run }
        let known = Dictionary(jobs.compactMap { job in (job["id"] as? Int).map { ($0, job) } }) { one, _ in one }, now = Date.now.timeIntervalSince(begun) - 5
        var ends: [String: Double] = [:], told: [[String: Any]] = []
        func at(_ seconds: Double) -> String { begun.addingTimeInterval(5 + seconds).formatted(.iso8601) }
        // Those that others wait for are first in the file.
        for place in stages.indices {
            let stage = stages[place], needs = stage["needs"] as? [String] ?? [], starts = (needs.compactMap { ends[$0] }.max() ?? 0) + 0.4
            let takes = max((stage["usual"] as? Double ?? 60) / pace, 2), own = (stage["jobs"] as? [Int] ?? []).compactMap { known[$0] }
            ends[stage["key"] as? String ?? ""] = starts + takes
            stages[place]["usual"] = takes
            guard now >= starts else {
                if own.count > 1 { stages[place]["legs"] = own.compactMap { $0["name"] } }
                stages[place]["jobs"] = [Int]()
                continue
            }
            let all = own.isEmpty ? [["id": 900_000 + place, "name": stage["name"] ?? "", "url": "https://example.com", "machine": ""]] : own
            stages[place]["legs"] = [String]()
            stages[place]["jobs"] = all.compactMap { $0["id"] }
            for (leg, job) in all.enumerated() {
                let end = starts + takes * (1 - Double(leg % 4) * 0.12), isOver = now >= end
                told.append(job.merging(["state": isOver ? "passed" : "running", "started": at(starts), "finished": isOver ? at(end) : NSNull(), "total": 8, "done": isOver ? 8 : Int(8 * (now - starts) / takes), "step": isOver ? "" : "Run the tests"] as [String: Any]) { $1 })
            }
        }
        return run.merging(["at": Date.now.formatted(.iso8601), "stages": stages, "jobs": told]) { $1 }
    }
}

/// `-frames`: says each five seconds on the error stream how long the main thread was busy at a time, the longest and how many took more than 8 ms.
@MainActor enum FixtureFrames {
    private static var woke = CFAbsoluteTimeGetCurrent(), spans: [Double] = [], since = CFAbsoluteTimeGetCurrent()

    static func watch() {
        let all = CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, all, true, CFIndex.max) { _, activity in
            MainActor.assumeIsolated {
                let now = CFAbsoluteTimeGetCurrent()
                if activity == .afterWaiting { return woke = now }
                spans.append((now - woke) * 1000)
                guard now - since > 5 else { return }
                let order = spans.sorted()
                let words = "frames: \(order.count) spans, half under \(order[order.count / 2].formatted(.number.precision(.fractionLength(2)))) ms, 99% under \(order[order.count * 99 / 100].formatted(.number.precision(.fractionLength(2)))) ms, longest \(order.last!.formatted(.number.precision(.fractionLength(2)))) ms, over 8 ms: \(order.count { $0 > 8 })\n"
                FileHandle.standardError.write(Data(words.utf8))
                (spans, since) = ([], now)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}

/// What a simulator shows that is not there.
enum FixtureScreen {
    /// A device that nobody makes, with its screen where the fixtures say.
    static func shell(of model: String) -> Data? {
        guard let (size, screen, round) = ["iphone": (CGSize(width: 600, height: 1200), CGRect(x: 33, y: 22, width: 534, height: 1157), 70), "ipad": (CGSize(width: 924, height: 1200), CGRect(x: 51, y: 50, width: 822, height: 1100), 25), "watch": (CGSize(width: 1080, height: 1200), CGRect(x: 86, y: 90, width: 859, height: 1020), 190)][model] else { return nil }
        let drawn = Pixels.draw(size) { page in
            page.setFillColor(CGColor(gray: 0.3, alpha: 1))
            page.fill(CGRect(x: size.width - 24, y: size.height * 0.6, width: 24, height: size.height * 0.12))
            page.setFillColor(CGColor(gray: 0.1, alpha: 1))
            let body = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 0)
            page.addPath(CGPath(roundedRect: body, cornerWidth: CGFloat(round) + 20, cornerHeight: CGFloat(round) + 20, transform: nil))
            page.fillPath()
            page.setBlendMode(.clear)
            page.addPath(CGPath(roundedRect: screen, cornerWidth: CGFloat(round), cornerHeight: CGFloat(round), transform: nil))
            page.fillPath()
        }
        return drawn.flatMap { Pixels.png($0) }
    }

    /// As wide as it was asked for, in the shape of the one it is: an iPad lies on its side, and a TV has a shelf of films.
    static func picture(of udid: String, width: Int) -> Data? {
        let size = udid.contains("TV") ? CGSize(width: 960, height: 540) : udid.contains("PAD") ? CGSize(width: 1376, height: 1032) : CGSize(width: 402, height: 874)
        let scale = CGFloat(width) / size.width
        let drawn = Pixels.draw(CGSize(width: size.width * scale, height: size.height * scale)) { page in
            // From the top down.
            page.translateBy(x: 0, y: size.height * scale)
            page.scaleBy(x: scale, y: -scale)
            func grey(_ white: CGFloat) -> CGColor { CGColor(gray: white, alpha: 1) }
            func box(_ frame: CGRect, _ colour: CGColor, _ radius: CGFloat) {
                page.setFillColor(colour)
                page.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
                page.fillPath()
            }
            func tone(_ at: Int) -> CGColor { Color(hue: (Double(at) * 0.13 + 0.05).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.85).resolve(in: EnvironmentValues()).cgColor }
            let isTV = udid.contains("TV")
            box(CGRect(origin: .zero, size: size), isTV ? grey(0.09) : CGColor(srgbRed: 0.97, green: 0.95, blue: 0.91, alpha: 1), 0)
            if isTV {
                box(CGRect(x: 48, y: 44, width: 864, height: 230), tone(4), 18)
                for film in 0..<5 { box(CGRect(x: 48 + CGFloat(film) * 176, y: 316, width: 160, height: 180), tone(film), 12) }
                return
            }
            let columns = size.width > 1000 ? 3 : 1, wide = (size.width - 20 * CGFloat(columns + 1)) / CGFloat(columns)
            box(CGRect(x: 24, y: 84, width: 190, height: 30), grey(0.16), 8)
            for place in 0..<(columns * (columns > 1 ? 8 : 6)) {
                let x = 20 + CGFloat(place % columns) * (wide + 20), y = 146 + CGFloat(place / columns) * 104
                box(CGRect(x: x, y: y, width: wide, height: 90), grey(1), 20)
                box(CGRect(x: x + 16, y: y + 21, width: 48, height: 48), tone(place), 14)
                box(CGRect(x: x + 80, y: y + 24, width: 150 + CGFloat(place * 31 % 70), height: 14), grey(0.25), 7)
                box(CGRect(x: x + 80, y: y + 50, width: 110 + CGFloat(place * 47 % 90), height: 11), grey(0.72), 5.5)
            }
            box(CGRect(x: size.width / 2 - 67, y: size.height - 18, width: 134, height: 5), grey(0.1), 2.5)
        }
        return drawn.flatMap { Pixels.jpeg($0, quality: 0.8) }
    }
}
#endif
