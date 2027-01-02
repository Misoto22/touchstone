import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A session by its key, with what was read of it before.
struct SessionPlace: View {
    var key: TalkKey
    @Environment(AppModel.self) private var app

    var body: some View { SessionPage(reader: app.reader(of: key)).id(key) }
}

/// One session: what was asked, what was said and done, and where to go on with it.
struct SessionPage: View {
    @State private var reader: SessionReader
    /// Said for afterwards, and on its way there.
    @State private var joining: String?
    @State private var attachments = Attachments()
    @State private var mode = MannerMode.edits
    @State private var usesChrome = false
    @State private var switches: KitSwitches?
    @State private var name = ""
    @State private var effort = ""
    /// Nil: who worked in it until now. Another one takes it over in a new session.
    @State private var provider: String?
    @State private var isSettled = false
    @State private var isOpen = false
    @State private var problem: String?
    /// Counts how often it was asked for the end: a position that is the end already would not lead there.
    @State private var asksForEnd = 0
    /// The same without a way there, which would have to be drawn while somebody writes.
    @State private var staysAtEnd = 0
    /// What stands at the foot became taller or lower. The page is at its end again at once, and goes there from this far off.
    @State private var lag: CGFloat = 0
    @State private var foothold = Foothold()
    @State private var isAtEnd = true
    @State private var isShort = false
    @State private var isFollowing = true
    /// Somebody moved the page. Until then it reads back nothing but what fills it.
    @State private var isBrowsing = false
    @Environment(\.way) private var way
    @State private var finding = Lookup()
    /// Of what stands on it.
    @State private var width: CGFloat = 0
    @State private var height: CGFloat = 900
    @State private var showsPlan = false
    /// The plan is done, and was for long enough to be seen.
    @State private var isPlanOver = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    init(reader: SessionReader) { _reader = State(initialValue: reader) }

    private var talk: Talk? { app.talks.value?.sessions.first { $0.key == reader.key } ?? reader.session }
    private var isBusy: Bool { reader.isRunning || reader.sent != nil || talk?.isBusy == true }

    private var review: Review { app.review(of: reader.key) }

    private static let end = "end"

    var body: some View {
        ScrollViewReader { scroll in
            page
                .onChange(of: asksForEnd) {
                    // From far away it is there at once: what is in between is not drawn.
                    guard let last = reader.sight.all.last, !reader.sight.leap(to: last.id) else { return withAnimation(Moves.news) { scroll.scrollTo(Self.end, anchor: .bottom) } }
                    Task { await land { scroll.scrollTo(Self.end, anchor: .bottom) } }
                }
                .onChange(of: staysAtEnd) { scroll.scrollTo(Self.end, anchor: .bottom) }
                // It opens at its end, as soon as there is one and once more when all of it stands.
                .onChange(of: reader.kept) { if let kept = reader.kept { scroll.scrollTo(kept, anchor: .top) } }
                .onChange(of: [reader.hasRead, reader.isPlaced]) { scroll.scrollTo(Self.end, anchor: .bottom) }
                .onChange(of: finding.leaps) {
                    guard let hit = finding.hit else { return }
                    (isBrowsing, isFollowing) = (true, false)
                    let isNear = reader.sight.leap(to: hit.stretch)
                    Task {
                        if !isNear { await land { scroll.scrollTo(hit.stretch, anchor: .center) } }
                        // The steps that it is among may have to open first.
                        try? await Task.sleep(for: .milliseconds(40))
                        withAnimation(Moves.choice) { scroll.scrollTo(Found.here, anchor: .center) }
                    }
                }
        }
    }

    /// What is not in the record yet, and how it stands.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 20) {
            if reader.flowing.isOn { FlowingProse(flowing: reader.flowing) }
            if let sent = reader.sent { Bubble(text: sent.text, files: sent.files).opacity(0.6) }
            if reader.isRunning, !reader.asks.isEmpty { Sign(Text("Waits for your answer"), "hand.raised", .amber).font(.app(.subheadline)) } else if reader.isRunning { Working(use: reader.flowing.isOn ? nil : reader.use, isWriting: reader.flowing.isOn, since: reader.asked) } else if case .said(_, let text) = reader.passages.last { AnswerButtons(text: text, quote: quote) }
            if !reader.problem.isEmpty { Sign(Text(verbatim: reader.problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
        }
        .padding(.top, 20)
    }

    /// Goes where the page was not drawn until now.
    private func land(_ go: () -> Void) async {
        try? await Task.sleep(for: .milliseconds(16))
        go()
        // Once more, when everything there has its height.
        try? await Task.sleep(for: .milliseconds(50))
        go()
        reader.sight.landed()
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if reader.hasMore { Earlier(hasMissed: reader.hasMissed, isWanted: reader.isPlaced && (isBrowsing || isShort)) { await reader.readBack(app.client) } }
                StretchList(reader: reader, isBusy: isBusy, finding: finding)
                foot
            }
            .padding(Space.margin).frame(maxWidth: 760).frame(maxWidth: .infinity).offset(y: lag).id(Self.end)
            // Who asks what is at a place, or which part moves the window, gets one answer and not one from each word.
            .contentShape(.rect)
            .animation(Moves.news, value: reader.passages.last?.id).animation(Moves.news, value: reader.isRunning)
        }
        .fillsItsPlace()
        .environment(\.proseWidth, width)
        .overlay {
            // Not over what is there already: an answer can be heard before the record was read.
            if !reader.hasRead, reader.passages.isEmpty, reader.sent == nil, !reader.flowing.isOn { Pending(trouble: reader.trouble) }
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .modifier(KeepsPlace(reader: reader))
        .onScrollGeometryChange(for: [CGFloat].self) { [(($0.visibleRect.minY) / 64).rounded(.down) * 64, $0.visibleRect.height] } action: { _, now in reader.sight.look(at: now[0] - Space.margin - (reader.hasMore ? 104 : 0), now[1]) }
        .onGeometryChange(for: CGFloat.self) { min($0.size.width, 760) - Space.margin * 2 } action: { width = $0 }
        .onScrollGeometryChange(for: EndInSight.self) { EndInSight(isThere: $0.contentSize.height - $0.visibleRect.maxY < 60, width: $0.containerSize.width) } action: { before, now in
            // Its lines broke anew, and the last of them went out of sight without anybody moving the page.
            if before.width != now.width, before.width > 0, isAtEnd { staysAtEnd += 1 } else { isAtEnd = now.isThere }
        }
        // The foot grows with the words in it and with the plan, and what was the last line to be seen stays so. Only the page itself
        // knows when it has made room for that.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.bottom } action: { before, now in
            // Until somebody moves the page it is at its end, also where the end went out of sight by this.
            guard before > 0, before != now, isAtEnd || (isFollowing && !isBrowsing) else { return }
            foothold.settles()
            staysAtEnd += 1
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { before, now in
            guard foothold.isSettling else { return }
            lag += now - before
            Task { withAnimation(Moves.room) { lag = 0 } }
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height < $0.visibleRect.height } action: { _, isNow in isShort = isNow }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { (isBrowsing, isFollowing) = (true, false) }
            if phase == .idle, isAtEnd { isFollowing = true }
        }
        // An answer grows by lines, and the page goes with it unless somebody reads further up.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { before, now in if now > before, isFollowing, reader.flowing.isOn { asksForEnd += 1 } }
        .onChange(of: reader.passages.last) { if isAtEnd { asksForEnd += 1 } }
        .scrollDismissesKeyboard(.interactively)
        .clearsBar()
        .background { Backdrop() }
        .onAppear {
            app.seenTalks.see(reader.key)
            reader.enter()
        }
        .onChange(of: reader.passages.last) { app.seenTalks.see(reader.key) }
        .onDisappear {
            app.seenTalks.leave(reader.key)
            reader.leave()
        }
        .quotes(quote)
        .overlay(alignment: .topTrailing) { if finding.isOn { FindBar(finding: finding).padding(.horizontal, Space.margin).padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity)) } }
        .background { Button("Find in this session") { find() }.keyboardShortcut("f").opacity(0).accessibilityHidden(true) }
        .task(id: [finding.words, finding.isOn.description]) {
            guard finding.isOn, (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
            await finding.look(in: reader.sight.all, isWhole: !reader.hasMore)
        }
        .onChange(of: reader.sight.all) { if finding.isOn { Task { await finding.look(in: reader.sight.all, isWhole: !reader.hasMore) } } }
        .task(id: finding.isOn) { if finding.isOn { await reader.readAll(app.client) } }
        // On the page, not on the bar: what stands outside of a bar is seen, and no finger reaches it.
        .overlay(alignment: .bottom) {
            if !isAtEnd, reader.hasRead, !(isFollowing && reader.flowing.isOn) {
                Button("To the end", systemImage: "arrow.down") { (isBrowsing, isFollowing, asksForEnd) = (false, true, asksForEnd + 1) }
                    .labelStyle(.iconOnly).font(.body.weight(.medium)).foregroundStyle(theme.ink).frame(width: 44, height: 44).contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle).buttonStyle(.plain).padding(.bottom, 10)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .atFoot {
            VStack(alignment: .leading, spacing: 0) {
                if let ask = reader.asks.first {
                    SessionAsk(ask: ask, others: reader.asks.count - 1, page: height) { verdict in
                        try await app.client?.perform(.decide(talk: reader.key, verdict: verdict))
                        reader.answered(ask)
                    }
                    .id(ask.id).padding(.horizontal, Space.field).padding(.bottom, 8).transition(.move(edge: .bottom).combined(with: .opacity))
                } else { marks }
                if !waiting.isEmpty || joining != nil {
                    WaitingList(waiting: waiting, joining: joining, canJoin: canWait, problem: $problem) { words in wording.put([words, wording.text].filter { !$0.isEmpty }.joined(separator: "\n")) }
                        .padding(.horizontal, Space.field).padding(.bottom, 8).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                composer.takesMentions(of: reader.key, into: wording)
            }
            .animation(Moves.room, value: waiting.isEmpty && joining == nil)
            .frame(maxWidth: 760)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(Moves.choice, value: isAtEnd)
        .headed(Text(verbatim: talk?.name ?? "")) { if let talk { SessionTitle(talk: talk) } }
        .toolbar {
            BarItem { if let talk { SessionMenu(talk: talk, reader: reader, problem: $problem, find: find) } }
        }
        .refusal($problem)
        .environment(\.talkKey, reader.key)
        .opensFiles(of: .session(talk: reader.key))
        .asksBeside(reader)
        .keepsReading(every: { 1 }) {
            if !reader.hasRead || !isOpen { await reader.open(app.client) }
            isOpen = true
            settle()
            await reader.follow(app.client, isBusy: { isBusy }, then: settle)
        }
        .follows(.pull(talk: reader.key))
        // What waited has gone in with this, or goes in now.
        .onChange(of: "\(reader.passages.last?.id ?? "") \(reader.isRunning)") { if !waiting.isEmpty { Task { await app.readTalks() } } }
        .task(id: reader.plan) {
            guard let plan = reader.plan, plan.tasks.allSatisfy({ $0.state == .done }) else { return isPlanOver = false }
            // What was done long ago is not news.
            let left = 30 - (plan.at.map { Date.now.timeIntervalSince($0) } ?? 30)
            if left > 0, (try? await Task.sleep(for: .seconds(left))) == nil { return }
            withAnimation(Moves.news) { (isPlanOver, showsPlan) = (true, false) }
        }
        // As it was when the agent stopped is what there is to look at.
        .task(id: isBusy) { await review.read(app.client) }
        .keepsReading(every: { 15 }) {
            await app.readTalks()
            if app.providers.value == nil { await app.readProviders() }
        }
    }

    private var wording: Wording { app.drafts.of(reader.key) }
    /// Claude hears what is said while it works. Another one hears everything afterwards.
    private var canWait: Bool { reader.isRunning && reader.key.provider == "claude" && !isHandedOver }
    private func find() {
        withAnimation(Moves.room) { finding.isOn = true }
    }

    /// Words of the session go into the field, as what is answered to.
    private func quote(_ words: String) {
        let lines = words.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
        withAnimation(Moves.room) { wording.put(lines + "\n\n" + wording.text) }
        app.writesIn = way
    }

    /// Over the field: what it changed, and what it wants to do.
    @ViewBuilder private var marks: some View {
        let hasChanges = review.changes?.files.isEmpty == false, plan = reader.plan.flatMap { $0.tasks.isEmpty || isPlanOver ? nil : $0 }
        if let plan, showsPlan { PlanCard(plan: plan, isRunning: isBusy).padding(.horizontal, Space.field).padding(.bottom, 4).transition(.opacity.combined(with: .offset(y: 12))) }
        // On a phone they go on past the edge, and never make the page wider than it is.
        AsideRow {
            FilesLink(key: reader.key)
            if hasChanges { ChangesLink(review: review).fixedSize().transition(.opacity.combined(with: .offset(y: 8))) }
            PullLink(key: reader.key, known: talk?.pull, commits: isBusy ? 0 : review.changes?.commits ?? 0, manner: .init(mode: mode, name: name, effort: effort, chrome: usesChrome))
            if let plan { PlanLine(plan: plan, isRunning: isBusy, isOpen: $showsPlan).transition(.opacity.combined(with: .offset(y: 8))) }
        }
        .modifier(AsideForHints(hints: wording.hints))
    }

    private var waiting: [TalksWaiting] { app.talks.value?.waiting.filter { $0.session == reader.key.id } ?? [] }

    private var place: TalksPlace? { app.talks.value?.environments.first { $0.machine == reader.key.machine } }
    private var isHandedOver: Bool { provider != nil && provider != reader.key.provider }

    private var composer: some View {
        Composer(wording: wording, place: hintPlace, attachments: attachments, chrome: (provider ?? reader.key.provider) == "claude" ? $usesChrome : nil, kit: kit, prompt: isHandedOver ? "\(ProviderLook.name(provider ?? "")) takes over, and knows what was said" : talk?.isElsewhere == true ? "Goes in when the other window is done" : "Reply", stop: reader.isRunning ? { await halt() } : nil, canWait: canWait, earlier: { reader.saidBefore }, begins: Binding { app.writesIn == way } set: { if !$0, app.writesIn == way { app.writesIn = nil } }, ready: isHandedOver || isBusy || !isSettled ? nil : Opening(text: "", mode: mode, name: name, effort: effort, chrome: usesChrome, switches: switches), getReady: { try? await app.client?.perform(.ready(machine: reader.key.machine, to: reader.key, opening: $0)) }, send: send) {
            ModeChip(mode: $mode)
            ModelChip(providers: app.providers.value ?? [], place: place, provider: Binding { provider ?? reader.key.provider } set: { provider = $0 }, name: $name, effort: $effort)
        }
    }

    private var kit: KitChoice? {
        let provider = provider ?? reader.key.provider
        return KitChoice.isFor(provider) ? KitChoice(project: talk.flatMap { app.project(called: $0.project)?.name } ?? "", machine: reader.key.machine, provider: provider, own: $switches) : nil
    }

    private var hintPlace: HintPlace? { talk.map { HintPlace(machine: reader.key.machine, folder: $0.folder, session: reader.key.id, hasCommands: (provider ?? reader.key.provider) == "claude") } }

    /// As it was until now.
    private func settle() {
        guard !isSettled, let session = reader.session else { return }
        (mode, name, effort, isSettled) = (MannerMode(known: session.mode), session.model ?? "", session.effort ?? "", true)
        usesChrome = session.usesChrome == true
        switches = session.switches
    }

    private func send(_ words: String, later: Bool) async -> Bool {
        guard let client = app.client else { return false }
        if isHandedOver { return await handOver(words, client) }
        // It stands there at once, and goes again where it was not taken.
        if later { joining = words } else {
            (isFollowing, isBrowsing) = (true, false)
            withAnimation(Moves.choice) { reader.sent = .init(text: words, files: attachments.items.map(\.name)) }
            asksForEnd += 1
        }
        defer { joining = nil }
        var done: Done?
        problem = await whyRefused { done = try await client.perform(.say(to: reader.key, opening: Opening(text: words, files: attachments.given, mode: mode, name: name, effort: effort, chrome: usesChrome, switches: switches, later: later))) }
        if problem != nil { withAnimation(Moves.choice) { reader.sent = nil } }
        guard problem == nil else { return false }
        // Where it waits for its turn, it stands among those that wait.
        if done?.waiting != nil {
            await app.readTalks()
            withAnimation(Moves.choice) { reader.sent = nil }
        } else { Task { await app.readTalks() } }
        return true
    }

    private func handOver(_ words: String, _ client: Client) async -> Bool {
        let next = provider ?? ""
        var opening = Opening(text: words, files: attachments.given, mode: mode, name: name, effort: effort, switches: switches, provider: next), opened: Done?
        opening.after = .init(provider: reader.key.provider, id: reader.key.id)
        problem = await whyRefused { opened = try await client.perform(.begin(machine: reader.key.machine, opening: opening)) }
        guard problem == nil else { return false }
        await app.readTalks()
        provider = nil
        if let id = opened?.id { app[way].append(.session(.init(machine: reader.key.machine, provider: next, id: id))) }
        return true
    }

    private func halt() async {
        problem = await whyRefused { try await app.client?.perform(.halt(talk: reader.key)) }
        await reader.read(app.client)
    }
}

extension Talk {
    var name: String { [subject, label].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? givenName }

    /// Some begin with a tag of the program that opened them, which says nothing to a reader.
    var givenName: String {
        let plain = title.replacing(/<[^>]*(?:>|$)/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? String(localized: "Session in \(project)") : plain
    }
}

/// In the bar: what it is about, and where it goes on.
private struct SessionTitle: View {
    var talk: Talk
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(spacing: 1) {
            Text(verbatim: talk.name).font(.app(.subheadline, .semibold, most: 1.3)).foregroundStyle(theme.ink)
            HStack(spacing: 4) {
                if let kind = talk.kind {
                    Label { Text(verbatim: kind) } icon: { Image(systemName: SessionKindLook(kind).symbol) }.labelIconToTitleSpacing(3).fontWeight(.semibold).foregroundStyle(SessionKindLook(kind).hue.words).fixedSize()
                }
                if let machine = app.control.value?.machines.first(where: { $0.id == talk.machine }) { SystemMark(kind: machine.kind, size: 11) }
                Text(verbatim: "\(app.talks.value?.environments.first { $0.machine == talk.machine }?.name ?? talk.machine) · \(talk.project)")
            }
            .font(.app(.caption, most: 1.3)).foregroundStyle(theme.secondaryInk)
        }
        .lineLimit(1)
    }
}

/// Whether the last line can be seen, in a page of this width.
private struct EndInSight: Equatable { var isThere: Bool, width: CGFloat }

/// At the top of what was read: reads what was before as soon as it is scrolled to, and shows lines on their way until then.
private struct Earlier: View {
    var hasMissed: Bool
    var isWanted: Bool
    var read: () async -> Void
    @State private var isInSight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasMissed {
                Act("Show what was before", symbol: "arrow.clockwise") { await read() }
                    .font(.app(.subheadline, .medium)).buttonStyle(.quiet).buttonBorderShape(.capsule).frame(maxWidth: .infinity)
            } else {
                Awaited(width: 260)
                Awaited(width: 300)
                Awaited(width: 180)
            }
        }
        .font(.app(.body)).frame(minHeight: 84)
        .inSight($isInSight)
        .task(id: isInSight && isWanted) {
            while isInSight, isWanted, !hasMissed, (try? await Task.sleep(for: .milliseconds(300))) != nil { await read() }
        }
    }
}

/// What comes before the first line, or after the last, leaves the lines in sight where they are. What is opened grows downwards.
/// This changes while somebody scrolls, and is a view of its own so that the page is not made again for it.
private struct KeepsPlace: ViewModifier {
    var reader: SessionReader

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(reader.isReadingBack || !reader.isPlaced || reader.sight.isHeld ? .bottom : .top, for: .sizeChanges)
    }
}

/// A passage by itself, outside the session it is of.
struct PassageView: View {
    var passage: Passage
    var isLatest: Bool
    var reader: SessionReader

    var body: some View {
        if case .said(_, let text) = passage { Prose(text) } else { StretchView(stretch: TalkPart(id: passage.id, passage: passage.id, content: .passage(passage), gap: 0, guess: 0), isLatest: isLatest, reader: reader) }
    }
}

/// One part of it. It is made anew only when it is another.
struct StretchView: View, Equatable {
    var stretch: TalkPart
    var isLatest: Bool
    var reader: SessionReader
    var found: Found?
    @Environment(\.misotoTheme) private var theme

    nonisolated static func == (one: Self, other: Self) -> Bool { one.isLatest == other.isLatest && one.found == other.found && one.stretch == other.stretch }

    var body: some View {
        switch stretch.content {
        case .prose(let pieces): Prose(pieces: pieces, found: found)
        case .passage(.asked(_, let text, _, let files, let images)): Bubble(text: text, files: files, images: images, found: found, isOpen: Binding { reader.unfolded.contains(stretch.id) } set: { _ in reader.unfolded.formSymmetricDifference([stretch.id]) })
        case .passage(.did(let id, let uses)): Steps(id: id, uses: uses, isLatest: isLatest, reader: reader, found: found)
        case .passage(.mail(_, let mail, let text, let at)): MailCard(mail: mail, text: text, at: at)
        case .passage(.note(_, let text, let tokens)):
            HStack(spacing: 10) {
                theme.hairline.frame(height: 1)
                (text != "compacted" ? Text(verbatim: text) : tokens.map { Text("Summed up from \(short($0)) tokens") } ?? Text("What was before is summed up")).font(.app(.caption)).foregroundStyle(theme.secondaryInk).fixedSize()
                theme.hairline.frame(height: 1)
            }
        case .passage(.said): EmptyView()
        }
    }
}

/// What the owner wrote, on the right. A long one is folded.
struct Bubble: View {
    var text: String
    var files: [String] = []
    var images = Passage.Images()
    var found: Found?
    /// Nil where it is not there for long.
    var isOpen: Binding<Bool>?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let isLong = text.utf8.count > 700 && isOpen != nil
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 6) {
                if !images.isEmpty { SaidPictures(images: images) }
                ForEach(files, id: \.self) { AttachmentTile(name: $0, picture: Attachments.sent[$0]) }
                if !text.isEmpty { bubble(isLong) }
            }
        }
    }

    private func bubble(_ isLong: Bool) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                let words = AttributedString(text)
                Text(found?.marked(words, at: 0) ?? words).font(.app(.body)).foregroundStyle(theme.ink).lineLimit(isLong && isOpen?.wrappedValue != true ? 8 : nil).textSelection(.enabled)
                    .marks(found?.spot != nil)
                    .onChange(of: found?.spot, initial: true) { if isLong, found?.spot != nil, isOpen?.wrappedValue == false { isOpen?.wrappedValue = true } }
                if isLong, let isOpen { Button(isOpen.wrappedValue ? "Less" : "More") { withAnimation(Moves.room) { isOpen.wrappedValue.toggle() } }.font(.app(.footnote, .semibold)).tint(theme.accent) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(theme.accent.opacity(0.12), in: .rect(cornerRadius: 20, style: .continuous))
    }
}

extension TalksWaiting {
    var sign: Sign {
        switch state {
        case .failed: Sign(problem.isEmpty ? Text("Did not go in") : Text(verbatim: problem), "exclamationmark.triangle", .red)
        case .unsure: Sign(Text("It may have gone in"), "questionmark.circle", .amber)
        case .going: Sign(Text("Going in"), "arrow.up.circle", .blue)
        case .waiting, .other: Sign(problem.isEmpty ? Text("Waits for its turn") : Text(verbatim: problem), "clock", .amber)
        }
    }
}

/// What it does at this moment, and for how long it has been at work.
struct Working: View {
    /// Nil: it thinks.
    var use: Passage.Use?
    var isWriting: Bool
    var since: Date?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Spinner(size: 22)
            Text(use.map { ToolKind($0.tool).now } ?? (isWriting ? "Writing" : "Thinking")).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).contentTransition(.numericText()).id(use?.tool).transition(.push(from: .bottom).combined(with: .opacity))
            if let since { Running(since: since) }
        }
        .frame(minHeight: 28).clipped()
        .animation(Moves.news, value: use?.tool)
        .accessibilityElement(children: .combine)
    }
}

/// Whether the page moves only because its foot did. It is asked while the page is laid out, and nothing is drawn for it.
@MainActor private final class Foothold {
    private var until = ContinuousClock.now
    var isSettling: Bool { .now < until }
    func settles() { until = .now + .milliseconds(80) }
}

private struct AsideRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let row = HStack(spacing: 8) { content }.padding(.horizontal, Space.field).padding(.bottom, Ground.isTable ? 8 : 0)
        if Ground.isTable { row } else { ScrollView(.horizontal) { row }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal).scrollClipDisabled() }
    }
}
