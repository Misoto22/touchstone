import Charts
import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension StewardReportMood {
    var hue: Hue { switch self { case .calm: .green; case .busy: .blue; case .waiting: .amber; case .stuck: .red; case .other: .gray } }
    var symbol: String { switch self { case .calm: "checkmark"; case .busy: "sparkles"; case .waiting: "hand.raised"; case .stuck: "exclamationmark"; case .other: "person.crop.rectangle.stack" } }
}

extension StewardReportStreamState {
    var name: LocalizedStringResource {
        switch self { case .working: "Working"; case .waiting: "Waiting"; case .stuck: "Stuck"; case .done: "Done"; case .idle: "Resting"; case .other: "Other" }
    }
    var hue: Hue { switch self { case .working: .blue; case .waiting: .amber; case .stuck: .red; case .done: .green; case .idle, .other: .gray } }
    var symbol: String { switch self { case .working: "sparkles"; case .waiting: "hand.raised"; case .stuck: "exclamationmark.triangle"; case .done: "checkmark"; case .idle, .other: "moon.zzz" } }
}

/// Who looks after all sessions of a project, and what it reports: how it stands, what it asks, and what it would do next.
struct StewardPage: View {
    var project: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var side = Side.report
    @State private var problem: String?

    enum Side: CaseIterable { case report, talk, sessions }

    var body: some View {
        let loaded = app.stewards[project] ?? Loaded()
        SidePages(
            selection: $side,
            choices: [
                .init(value: .report, name: "Report", symbol: "list.bullet.clipboard"), .init(value: .talk, name: "Talk", symbol: "bubble.left"),
                .init(value: .sessions, name: "Sessions", symbol: "square.stack"),
            ], refresh: ask
        ) { side in
            LoadedContent(loaded: loaded) { steward, at in
                switch side {
                case .report: report(steward, at)
                case .talk: StewardTalk(steward: steward)
                case .sessions:
                    SessionDays(talks: steward.sessions, at: at)
                    if steward.sessions.isEmpty { EmptyScene("No sessions here", systemImage: "bubble.left.and.bubble.right") }
                    ShortSection("Sessions", items: steward.sessions.sorted { $0.updated > $1.updated }, most: 5, texts: { [$0.name] }) { TalkLine(talk: $0, at: at) }
                }
            }
        }
        .named(Text("Steward of \(project)"))
        .toolbar {
            BarItem { Act("New report", symbol: "arrow.clockwise") { try await tell("") }.disabled(loaded.value?.isWorking == true) }
        }
        .atFoot { if side != .sessions { Composer(wording: app.drafts.of("steward \(project)"), prompt: "Ask, or say what matters now", send: say) {}.inPageColumn() } }
        .refusal($problem)
        .follows(.steward(project: project))
        .follows(.control, .projects)
    }

    private func ask() async { problem = await whyRefused { try await tell("") } }

    private func say(_ words: String, _: Bool) async -> Bool {
        problem = await whyRefused { try await tell(words) }
        if problem == nil { withAnimation(Moves.choice) { side = .talk } }
        return problem == nil
    }

    private func tell(_ words: String) async throws {
        try await app.client?.perform(.askSteward(project: project, text: words, language: Locale.current.language.minimalIdentifier))
        await app.readSteward(of: project)
    }

    @ViewBuilder
    private func report(_ steward: Steward, _ at: Date) -> some View {
        if steward.isWorking { Sign(Text("Reads the sessions"), "sparkles", .blue).font(.app(.subheadline, .medium)).breathes() }
        if !steward.problem.isEmpty { Sign(Text(verbatim: steward.problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
        if let report = steward.report {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    TalkTile(name: project, size: 48)
                        .overlay(alignment: .bottomTrailing) { Image(systemName: report.mood.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(report.mood.hue.tint.ink, in: .circle).offset(x: 5, y: 5) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: report.headline).font(.app(.title3)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                        if let reported = steward.reported { Text(steward.isOld ? "\(ago(reported, at: at)) · something happened since" : "\(ago(reported, at: at))").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                    }
                }
                if !report.streams.isEmpty {
                    Split(parts: StewardReportStreamState.allCases.map { state in .init(name: state.name, count: report.streams.count { $0.state == state }, hue: state.hue, isPale: state == .other) })
                }
            }
            if !report.asks.isEmpty { Asks(asks: report.asks, sessions: steward.sessions) }
            ShortSection("Lines of work", items: report.streams.enumerated().map { Numbered(id: $0.offset, value: $0.element) }, most: 3) { StreamRow(stream: $0.value, sessions: steward.sessions) }
            ShortSection("Would do next", items: report.orders.enumerated().map { Numbered(id: $0.offset, value: $0.element) }, most: 2) { each in
                OrderRow(order: each.value, name: app.talks.value?.environments.first { $0.machine == each.value.machine }?.name ?? each.value.machine) {
                    try await app.client?.perform(.carryOut(project: project, order: each.id))
                    await app.readSteward(of: project)
                }
            }
        } else if !steward.isWorking {
            EmptyScene {
                Label("No report yet", systemImage: "list.bullet.clipboard")
            } words: {
                Text("It reads every session of this project and says how things stand.")
            } actions: { Act("Ask for a report", symbol: "sparkles") { try await tell("") }.buttonStyle(.prominent).tint(theme.accent) }
        }
    }
}

/// On the page of a project: what its steward says, in a line.
struct StewardLine: View {
    var project: Project
    @Environment(AppModel.self) private var app

    var body: some View {
        let steward = app.stewards[project.name]?.value, report = steward?.report
        NavigationLink(value: Place.steward(project.name)) {
            Row(title: report.map { Text(verbatim: $0.headline) } ?? Text("Steward"), way: .on, lines: 2) {
                WorkIcon(symbol: report?.mood.symbol ?? "list.bullet.clipboard", tint: (report?.mood.hue ?? .gray).tint, size: Space.icon)
            } detail: {
                if steward?.isWorking == true { Text("Reads the sessions") } else if let report {
                    Text("\(steward?.sessions.count ?? 0) sessions · \(report.asks.count) for you").oneLine()
                } else { Text("Looks after all sessions, and reports").oneLine() }
            } end: {} under: {}
        }
        .buttonStyle(Pressable())
        .follows(.steward(project: project.name))
    }
}

private struct Numbered<Value>: Identifiable {
    var id: Int
    var value: Value
}

/// What only the owner can answer.
private struct Asks: View {
    var asks: [StewardReportAsk]
    var sessions: [Talk]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ShortSection("Waits for you", items: asks.enumerated().map { Numbered(id: $0.offset, value: $0.element) }, most: 2) { each in
            let talk = sessions.first { $0.id == each.value.session }
            let row = Row(title: Text(verbatim: each.value.text), way: talk == nil ? .nowhere : .on, lines: 4) { WorkIcon(symbol: "hand.raised.fill", tint: Hue.amber.tint, size: Space.icon) } detail: {
                if let talk { Text(verbatim: talk.name).oneLine() }
            } end: {} under: {}
            if let talk { NavigationLink(value: Place.session(talk.key)) { row }.buttonStyle(Pressable()) } else { row }
        }
    }
}

/// A line of work with its steps, and behind it the session that is at it.
private struct StreamRow: View {
    var stream: StewardReportStream
    var sessions: [Talk]
    @State private var isOpen = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let done = stream.steps.count(where: \.isDone)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Moves.room) { isOpen.toggle() } } label: {
                Row(title: Text(verbatim: stream.title)) { WorkIcon(symbol: stream.state.symbol, tint: stream.state.hue.tint, size: Space.icon) } detail: {
                    Text(verbatim: stream.line).lineLimit(isOpen ? nil : 2)
                } end: {
                    if !stream.steps.isEmpty { Text(verbatim: "\(done)/\(stream.steps.count)") }
                } under: {
                    if !stream.steps.isEmpty {
                        HStack(spacing: 3) { ForEach(Array(stream.steps.enumerated()), id: \.offset) { _, step in Capsule().fill(step.isDone ? stream.state.hue.tint.ink : stream.state.hue.tint.soft).frame(height: 6) } }
                    }
                }
            }
            .buttonStyle(Pressable()).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stream.steps.enumerated()), id: \.offset) { _, step in
                        Label { Text(verbatim: step.title).foregroundStyle(theme.ink) } icon: { Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle((step.isDone ? stream.state.hue : .gray).words) }.font(.app(.subheadline))
                    }
                    ForEach(sessions.filter { stream.sessions.contains($0.id) }) { talk in
                        NavigationLink(value: Place.session(talk.key)) {
                            HStack(spacing: 6) { if let tech = Tech(talk.provider) { TechMark(tech: tech) }; Text(verbatim: talk.name).lineLimit(1); Spacer(minLength: 0); Chevron() }.font(.app(.subheadline, .medium)).foregroundStyle(theme.accent).frame(minHeight: 44)
                        }
                    }
                }
                .padding(.leading, Space.margin + Space.words).padding(.trailing, Space.margin).padding(.bottom, Space.gap)
            }
        }
    }
}

/// Something the steward would do, with a button that lets it.
private struct OrderRow: View {
    var order: StewardReportOrder
    var name: String
    var carryOut: () async throws -> Void
    @State private var isOpen = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Row(title: Text(verbatim: order.why), lines: 3) {
            WorkIcon(symbol: symbol, tint: (order.kind == .stop ? Hue.red : .blue).tint, size: Space.icon)
        } detail: {
            HStack(spacing: 5) { Text(what); if !name.isEmpty { Text(verbatim: "· \(name)") } }.lineLimit(1)
        } end: {
        } under: {
            VStack(alignment: .leading, spacing: 10) {
                if isOpen { Text(verbatim: order.text).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).textSelection(.enabled).transition(.opacity) }
                HStack(spacing: 10) {
                    if order.done == true { Sign(Text("Done"), "checkmark", .green).font(.app(.subheadline, .medium)) } else {
                        Act("Do it", symbol: "play.fill") { try await carryOut() }.font(.app(.subheadline, .semibold)).buttonStyle(.prominent).buttonBorderShape(.capsule).tint(theme.accent).foregroundStyle(theme.colors.onAccent)
                    }
                    if !order.text.isEmpty { Button(isOpen ? "Less" : "What it says") { withAnimation(Moves.room) { isOpen.toggle() } }.font(.app(.subheadline, .medium)).buttonStyle(.quiet).buttonBorderShape(.capsule) }
                }
            }
        }
    }

    private var what: LocalizedStringResource { switch order.kind { case .begin: "Begin a session"; case .say: "Write to a session"; case .stop: "Stop a session"; case .other: "Something else" } }
    private var symbol: String { switch order.kind { case .begin: "plus.bubble"; case .say: "text.bubble"; case .stop: "stop.circle"; case .other: "sparkles" } }
}

/// What was said with the steward.
private struct StewardTalk: View {
    var steward: Steward
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if steward.said.isEmpty { EmptyScene("Ask it anything about this project", systemImage: "bubble.left") }
        ForEach(Array(steward.said.suffix(12).enumerated()), id: \.offset) { _, said in
            if said.who == "owner" {
                HStack { Spacer(minLength: 48); Text(verbatim: said.text).font(.app(.body)).foregroundStyle(theme.ink).padding(.horizontal, 14).padding(.vertical, 10).background(theme.accent.opacity(0.12), in: .rect(cornerRadius: 20, style: .continuous)) }
            } else { Prose(said.text) }
        }
        if steward.isWorking { Sign(Text("Thinks"), "sparkles", .blue).font(.app(.subheadline, .medium)).breathes() }
    }
}

/// How many sessions were last at work on each of the last two weeks' days, by machine.
private struct SessionDays: View {
    var talks: [Talk]
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let start = Calendar.current.startOfDay(for: at).addingTimeInterval(-13 * 86400), late = talks.filter { $0.at >= start }
        let machines = Set(late.map(\.machine)).sorted()
        if !late.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Last two weeks"), note: Text(late.count, format: .number))
                VStack(alignment: .leading, spacing: 12) {
                    Chart(late) { talk in
                        BarMark(x: .value("Day", talk.at, unit: .day), y: .value("Sessions", 1), width: .ratio(0.62)).foregroundStyle(by: .value("Machine", name(talk.machine))).cornerRadius(3)
                    }
                    .chartForegroundStyleScale(domain: machines.map(name), range: machines.indices.map { Series.colours[$0 % Series.colours.count] })
                    .chartXScale(domain: start...Calendar.current.startOfDay(for: at).addingTimeInterval(86400))
                    .chartXAxis { AxisMarks(values: .stride(by: .day, count: 4)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(theme.hairline); AxisValueLabel() } }
                    .chartLegend(machines.count > 1 ? .visible : .hidden)
                    .frame(height: 150)
                }
                .padding(Space.margin).card()
            }
        }
    }

    private func name(_ id: String) -> String { app.control.value?.machines.first { $0.id == id }?.name ?? id }
}
