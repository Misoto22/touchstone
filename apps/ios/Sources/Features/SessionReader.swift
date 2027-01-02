import Foundation
import SwiftUI

/// What was said in a session, put together for reading.
enum Passage: Identifiable, Hashable {
    /// Something the agent did, and what came of it.
    struct Use: Hashable, Identifiable {
        var id: String
        var tool: String
        var text: String
        /// Nil while it goes on.
        var ok: Bool?
        /// It goes on while the agent does something else, and `ok` is about how that ended.
        var isBehind = false

        /// What its line says.
        var shown: String { text.isEmpty ? tool : text }
    }

    /// The pictures of a message, and how many are only spoken of in it.
    struct Images: Hashable {
        var shown: [SayingPicture] = []
        var hidden = 0
        var isEmpty: Bool { shown.isEmpty && hidden == 0 }
    }

    case asked(id: String, String, Date?, [String], Images)
    case said(id: String, String)
    case did(id: String, [Use])
    /// The agent of another session wrote it, or got it.
    case mail(id: String, Mail, String, Date?)
    /// Nil tokens: nobody said how long it was.
    case note(id: String, String, Int?)

    var id: String {
        switch self {
        case .asked(let id, _, _, _, _), .said(let id, _), .did(let id, _), .note(let id, _, _), .mail(let id, _, _, _): id
        }
    }

    /// What was done one after the other stands together. `first` is the number of the first item, so that what is there already
    /// keeps its name when something older comes before it.
    static func passages(of items: [SayingItem], from first: Int = 0) -> [Passage] {
        let finished = Dictionary(items.compactMap { item in item.kind == .finished ? item.id.map { ($0, item.ok ?? true) } : nil }) { _, last in last }
        let ends = Dictionary(items.compactMap { item in item.kind == .ended ? item.id.map { ($0, item.ok ?? true) } : nil }) { _, last in last }
        var passages: [Passage] = [], uses: [Use] = []
        func close() {
            if let first = uses.first { passages.append(.did(id: first.id, uses)) }
            uses = []
        }
        for (place, item) in items.enumerated() {
            let text = item.text ?? "", id = "\(first + place)-\(item.at?.timeIntervalSince1970 ?? 0)"
            switch item.kind {
            case .tool:
                let id = item.id ?? id
                let isBehind = item.isBehind == true
                uses.append(Use(id: id, tool: item.tool ?? "", text: text, ok: isBehind ? finished[id] ?? (ends[id] == false ? false : nil) : item.ok ?? ends[id], isBehind: isBehind))
            case .user:
                close()
                let (words, images) = told(text, item.pictures)
                passages.append(.asked(id: id, words, item.at, item.files ?? [], images))
            case .text: close(); passages.append(.said(id: id, text))
            case .mail:
                guard let mail = item.mail else { continue }
                close()
                passages.append(.mail(id: item.id ?? id, mail, text, item.at))
            case .note: close(); passages.append(.note(id: id, text, item.tokens))
            case .ended, .finished, .other: break
            }
        }
        close()
        return passages
    }

    /// What was written, without the marks that a program puts where a picture was: `[Image #1]`, or a line that says `[image]`.
    private static func told(_ text: String, _ shown: [SayingPicture]) -> (String, Images) {
        // Most have none, and to look for them letter by letter takes its time.
        guard text.contains("[Image #") || text.contains("[image]") else { return (text, Images(shown: shown)) }
        let numbered = /\[Image #\d+\][ \t]*/, alone = /(?m)^\[image\][ \t]*(?:\n|$)/
        let named = Set(text.matches(of: numbered).map { $0.output.trimmingCharacters(in: .whitespaces) }).count, gone = text.matches(of: alone).count
        guard named + gone > 0 else { return (text, Images(shown: shown)) }
        let words = text.replacing(numbered, with: "").replacing(alone, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        // One that is gone may have a number too.
        return (words, Images(shown: shown, hidden: max(gone, named - shown.count)))
    }
}

/// Reads one session, piece by piece.
@MainActor @Observable
final class SessionReader {
    let key: TalkKey
    private(set) var items: [SayingItem] = []
    private(set) var passages: [Passage] = []
    /// The parts of them that are drawn now.
    let sight = Sight()
    private(set) var session: Talk?
    private(set) var isRunning = false
    private(set) var problem = ""
    /// What it wants to know before it goes on.
    private(set) var asks: [TalkAsk] = []
    private(set) var hasRead = false
    /// What it writes now, before it stands in the record.
    let flowing = Flowing()
    private(set) var trouble: Trouble?
    /// Just sent, and not in the record yet.
    var sent: Sent?

    struct Sent { var text: String, files: [String] }

    /// What is on the page comes from this device, and nobody was asked yet.
    @ObservationIgnored private var isRemembered = false
    /// The number of items in each piece that was read back, the oldest first, and where the piece after it begins.
    @ObservationIgnored private var older: [(count: Int, end: Int)] = []
    /// Seconds that an answer waits for something new, pieces read at once, and seconds between two looks where nothing waits.
    private static let held = 20, pieces = 4, soon = 1.5, later = 6.0
    @ObservationIgnored private var start = 0
    @ObservationIgnored private var next: Int?
    /// Below zero by as many as were read back.
    @ObservationIgnored private var first = 0
    private(set) var isReadingBack = false
    /// What was read first stands on the page.
    private(set) var isPlaced = false
    /// The first line that stood there before more came over it.
    private(set) var kept: String?
    /// What was before did not come.
    private(set) var hasMissed = false
    /// The last answer of the record is the one that is still on its way to the page.
    private var isFlowing = false
    /// How many pages show it: one, unless it has a window of its own as well.
    @ObservationIgnored private var pages = 0
    /// What was opened stays so, also where it is not in sight for a while: the steps, one of them, or a long message.
    var unfolded: Set<String> = [] { didSet { sight.opens() } }
    /// What came of a step, from when somebody asked for it.
    private(set) var told: [String: SayingUse] = [:]
    private(set) var untold: [String: Trouble] = [:]
    /// What the agent wants to do, as it wrote it down.
    private(set) var plan: TalkPlan?
    @ObservationIgnored private var hasAskedForPlan = false
    /// What `isFlowing` becomes together with the passages that it is about.
    @ObservationIgnored private var flows: Bool?
    @ObservationIgnored private var made = TalkPart.Made()
    /// Counts what was made, since an older one may be ready later.
    @ObservationIgnored private var edition = 0
    /// What came while the page was there.
    @ObservationIgnored private var newcomers: Set<String> = []

    init(key: TalkKey) {
        self.key = key
        (flowing.sight, sight.flowing) = (sight, flowing)
    }

    /// When the owner spoke last, from which the work of now began.
    var asked: Date? { passages.lazy.reversed().compactMap { if case .asked(_, _, let at, _, _) = $0 { at } else { nil } }.first }
    /// What its owner said in it, the latest first.
    var saidBefore: [String] { passages.lazy.reversed().compactMap { if case .asked(_, let text, _, _, _) = $0, !text.isEmpty { text } else { nil } } }
    /// The answer that is on its way to the page, and stands there letter by letter instead.
    var hiddenAnswer: String? {
        guard isFlowing, flowing.isOn else { return nil }
        return passages.last { if case .said = $0 { true } else { false } }?.id
    }

    /// It comes out of the paper. One that came letter by letter did so already.
    func isNew(_ id: String) -> Bool { newcomers.contains(id) }

    /// What it does now. Nil: it thinks.
    var use: Passage.Use? { if case .did(_, let uses) = passages.last, let last = uses.last, last.ok == nil, !last.isBehind { last } else { nil } }

    /// What went on behind ends with the turn it was begun in.
    func isGoing(_ use: Passage.Use) -> Bool { use.isBehind && use.ok == nil && isRunning }

    var hasMore: Bool { hasRead && start > 0 }

    /// A page of it is there, until it leaves.
    func enter() {
        pages += 1
        sight.isWhole = pages > 1
    }

    /// The page opens: with what was there when it was left, or with what this device knows.
    func open(_ client: Client?) async {
        // The lines stand where another page of it has them.
        if pages < 2 {
            isPlaced = false
            sight.rewind()
        }
        if !hasRead, let piece = await client?.rememberedSaying(key), !hasRead {
            (start, next, isRemembered) = (piece.start, piece.next, true)
            await take(piece, piece.items)
            // Whether it works is not known from then.
            (isRunning, problem, asks) = (false, "", [])
        }
    }

    /// The page is left. What was read back goes, so that it opens as fast the next time.
    func leave() {
        pages = max(pages - 1, 0)
        sight.isWhole = pages > 1
        guard pages == 0 else { return }
        sight.rewind()
        guard let newest = older.last else { return }
        let count = older.reduce(0) { $0 + $1.count }
        items.removeFirst(min(count, items.count))
        (start, first, older, kept) = (newest.end, first + count, [], nil)
        Task { await make() }
    }

    /// Puts together what is there now, which for a long session takes longer than one picture may.
    private func make() async {
        edition += 1
        let mine = edition, new = await TalkPart.made(of: items, from: first, like: made)
        guard mine == edition else { return }
        let wasLast = passages.last?.id
        made = new
        if new.passages != passages { passages = new.passages }
        if let flows { (isFlowing, self.flows) = (flows, nil) }
        if isPlaced, let wasLast, let place = new.passages.lastIndex(where: { $0.id == wasLast }) {
            newcomers.formUnion(new.passages[(place + 1)...].filter { !flowing.hasShown($0) }.map(\.id))
        }
        sight.put(new.stretches)
    }

    // MARK: steps

    /// What came of it. It is asked for once, and again when it has ended.
    func ask(_ use: Passage.Use, _ client: Client?) async {
        guard let client, told[use.id] == nil || told[use.id]?.isGoing == true else { return }
        do {
            let answer = try await client.told(of: use.id, in: key)
            guard !Task.isCancelled else { return }
            if told[use.id] != answer { withAnimation(Moves.room) { (told[use.id], untold[use.id]) = (answer, nil) } }
        } catch { if !Task.isCancelled, told[use.id] == nil { withAnimation(Moves.room) { untold[use.id] = Trouble(error) } } }
    }

    private func readPlan(_ client: Client?) async {
        guard let client, let new = try? await client.plan(of: key), new != plan else { return }
        withAnimation(Moves.news) { plan = new }
    }

    /// All of it, for who looks for something in it or takes it along.
    func readAll(_ client: Client?) async {
        while hasMore, !Task.isCancelled {
            guard !isReadingBack else { try? await Task.sleep(for: .milliseconds(100)); continue }
            await readBack(client, isFar: true)
            if hasMissed { return }
        }
    }

    /// Reads for as long as the page is there: each answer comes as soon as there is something new.
    func follow(_ client: Client?, isBusy: @MainActor () -> Bool, then: @MainActor () -> Void) async {
        #if DEBUG
            if let text = Fixture.written {
                await read(client)
                return await flowing.play(text)
            }
        #endif
        while !Task.isCancelled {
            if hasRead, isPlaced, !isRemembered, trouble == nil, await listen(client, then: then) {
                // It was there and broke off, as after a sleep.
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            let began = ContinuousClock.now, before = next
            await read(client, wait: hasRead && isPlaced ? Self.held : nil)
            then()
            // One that did not wait is older, or could not be reached.
            let isQuick = next == before && began.duration(to: .now) < .seconds(1)
            try? await Task.sleep(for: .seconds(!isQuick ? 0.1 : isBusy() ? Self.soon : Self.later))
        }
    }

    /// Hears everything at once on a line that stays open. Gives whether there was one.
    private func listen(_ client: Client?, then: @MainActor () -> Void) async -> Bool {
        guard let client, let next else { return false }
        let line = client.session.webSocketTask(with: client.url(of: .flow(talk: key, after: next)))
        // A whole answer may come in one piece.
        line.maximumMessageSize = 1 << 24
        line.resume()
        var hasHeard = false
        await withTaskCancellationHandler {
            while let message = try? await line.receive() {
                guard case .string(let words) = message, let told = await Self.told(words) else { continue }
                hasHeard = true
                switch told {
                case .flown(let flown): flowing.take(flown)
                case .saying(let piece):
                    self.next = piece.next
                    await take(piece, piece.items.isEmpty ? items : items + piece.items, client)
                    then()
                }
            }
        } onCancel: { line.cancel(with: .goingAway, reason: nil) }
        return hasHeard
    }

    @concurrent private static func told(_ words: String) async -> FlowTold? { flowTold(told: words) }

    func read(_ client: Client?, wait: Int? = nil) async {
        guard let client, !isReadingBack else { return }
        do {
            // Several pieces may have come since.
            for round in 0..<Self.pieces {
                let asked = next, piece = try await client.saying(key, after: next, wait: next == nil || round > 0 ? nil : wait)
                // Another window has the same session open, and took this piece already.
                guard next == asked else { break }
                let isFirst = next == nil
                if isFirst { start = piece.start }
                let moved = piece.next != next
                next = piece.next
                await take(piece, isFirst ? piece.items : items + piece.items, client)
                if isFirst || !moved { break }
                if isRemembered, round == Self.pieces - 1 {
                    // Too much came since this device looked: begin anew at the end.
                    let piece = try await client.saying(key)
                    (start, next, first, older) = (piece.start, piece.next, 0, [])
                    await take(piece, piece.items, client)
                }
            }
            isRemembered = false
            trouble = nil
            if !isPlaced {
                await Self.layout()
                isPlaced = true
            }
        } catch {
            if !Task.isCancelled { trouble = Trouble(error) }
        }
    }

    func readBack(_ client: Client?, isFar: Bool = false) async {
        guard let client, start > 0, !isReadingBack else { return }
        (isReadingBack, hasMissed) = (true, false)
        defer { isReadingBack = false }
        guard let piece = try? await client.saying(key, before: start, isFar: isFar) else {
            hasMissed = !Task.isCancelled
            return
        }
        older.insert((piece.items.count, start), at: 0)
        start = piece.start
        first -= piece.items.count
        items = piece.items + items
        let before = passages
        await make()
        let names = Set(passages.map(\.id))
        // What was done may have begun in the older piece, and goes by another name then.
        if !isFar { kept = before.first { names.contains($0.id) }?.id }
        await Self.layout()
    }

    /// The page looks at how it is to hold its lines when it lays them out, which is after they came.
    private static func layout() async { try? await Task.sleep(for: .milliseconds(150)) }

    /// It goes on at once, without waiting for the computer to say so.
    func answered(_ ask: TalkAsk) { withAnimation(Moves.room) { asks.removeAll { $0.id == ask.id } } }

    private func take(_ piece: Saying, _ all: [SayingItem], _ client: Client? = nil) async {
        if let last = piece.items.last(where: { $0.kind == .text })?.text { flows = flowing.isSame(as: last) }
        if all != items || !hasRead {
            items = all
            await make()
        } else if let flows { (isFlowing, self.flows) = (flows, nil) }
        if sent != nil, piece.items.contains(where: { $0.kind == .user }) { sent = nil }
        if !piece.isRunning, !isFlowing { flowing.clear() }
        (session, isRunning, problem, hasRead) = (piece.session ?? session, piece.isRunning, piece.problem, true)
        if asks != piece.asks { withAnimation(Moves.room) { asks = piece.asks } }
        // It is read when there is news of it, and not for its own sake.
        if client != nil, !hasAskedForPlan || piece.items.contains(where: { $0.kind == .tool && ToolKind.keepsPlan($0.tool ?? "") }) {
            hasAskedForPlan = true
            Task { await readPlan(client) }
        }
    }
}
