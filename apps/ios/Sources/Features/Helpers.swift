import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension CiHelper: Identifiable {
    public var id: String { "\(at.timeIntervalSince1970) \(machine) \(session) \(run)" }
    var key: TalkKey { .init(machine: machine, provider: provider, id: session) }
}

extension AppModel {
    /// Who is on a run that failed, the latest.
    func helper(on run: Int, in repository: String) -> CiHelper? { helpers.value?.first { $0.repository == repository && $0.run == run && $0.task == .mend } }
}

/// What an agent is asked to do for the CI or the CD.
struct Help: Identifiable, Hashable {
    var repository: String
    var task: CiTask
    var run = 0
    var job = 0
    var gap: String?
    var finding: CiFinding?
    var id: Self { self }

    var title: LocalizedStringResource {
        switch task {
        case .mend: "Let an agent fix it"
        case .audit: "Audit the CI/CD"
        case .setUp: "Set it up"
        case .finding, .other: "Hand it on"
        }
    }

    /// What will come of it.
    fileprivate var promise: LocalizedStringResource {
        switch task {
        case .mend: "It gets the failed step and its log, works on a branch of its own and opens a pull request. You merge."
        case .audit: "It reads the workflows and their last runs, changes nothing, and gives you a list."
        case .setUp, .finding, .other: "It works on a branch of its own and opens a pull request. You merge."
        }
    }
}

/// A button that asks for an agent, and who and where that is.
struct HelpButton: View {
    var help: Help
    var title: LocalizedStringResource?
    var isProminent = true
    @State private var isOpen = false

    var body: some View {
        let button = Button { isOpen = true } label: { Label { Text(title ?? help.title) } icon: { Image(systemName: help.task == .audit ? "doc.text.magnifyingglass" : "sparkles") } }
        Group { if isProminent { button.buttonStyle(.prominent) } else { button.buttonStyle(.quiet) } }
            .sheet(isPresented: $isOpen) { HelpSheet(help: help).asSheet() }
    }
}

private struct HelpSheet: View {
    var help: Help
    @State private var machine: String?
    @State private var manner: Manner?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    private var places: [TalksPlace] { app.talks.value?.environments ?? [] }
    private var place: TalksPlace? { places.first { $0.machine == machine } ?? places.first(where: \.isHere) ?? places.first }

    var body: some View {
        NavigationStack {
            SheetPage(Text(help.title), leaves: .close, spacing: 20) {
                if let title = help.finding?.title { Text(verbatim: title).font(.app(.callout, .medium)).foregroundStyle(theme.ink) }
                Text(help.promise).font(.app(.callout)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                if let place {
                    if places.count > 1 {
                        Pills(selection: Binding { place.machine } set: { (machine, manner) = ($0, nil) }, choices: places.map { .init(value: $0.machine, name: Text(verbatim: $0.name)) }) { id in
                            if let machine = app.control.value?.machines.first(where: { $0.id == id }) { SystemMark(kind: machine.kind, size: 14) } else { Image(systemName: "desktopcomputer") }
                        }
                    }
                    if !place.problem.isEmpty { Sign(Text("This machine is away. It begins when it is back."), "wifi.slash", .amber).font(.app(.footnote)) }
                } else { Pending(trouble: app.talks.trouble, minHeight: 80) }
            } choice: {
                if let place { ModelChip(providers: app.providers.value ?? [], place: place, provider: part(place, \.provider), name: part(place, \.name), effort: part(place, \.effort)) }
            } action: {
                if let place { Act("Start", symbol: "arrow.up") { try await begin(place) } }
            }
        }
        .task {
            if app.talks.value == nil { await app.readTalks() }
            if app.providers.value == nil { await app.readProviders() }
            if app.control.value == nil { await app.readControl() }
        }
    }

    private func part<Value>(_ place: TalksPlace, _ path: WritableKeyPath<Manner, Value>) -> Binding<Value> {
        Binding { (manner ?? place.usual)[keyPath: path] } set: {
            var next = manner ?? place.usual
            next[keyPath: path] = $0
            manner = next
        }
    }

    private func begin(_ place: TalksPlace) async throws {
        let manner = manner ?? place.usual
        // Nobody sits beside it to say yes to each step.
        try await app.client?.perform(.askHelper(repository: help.repository, asked: .init(task: help.task, machine: place.machine, run: help.run, job: help.job, gap: help.gap, finding: help.finding, provider: manner.provider, mode: "auto", name: manner.name, effort: manner.effort)))
        await app.renew(.helpers, .talks)
        dismiss()
    }
}

/// Under a run that failed: why, as far as that is known, and who can help. Once an agent is on it, that one and how far it is.
struct WhatHelps: View {
    var flow: Workflow
    var repository: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let helper = app.helper(on: flow.id, in: repository), fault = flow.faults.first
        VStack(alignment: .leading, spacing: Space.gap) {
            if let fault {
                VStack(alignment: .leading, spacing: 3) {
                    Text(fault.title).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                    if !fault.said.isEmpty { Text(verbatim: fault.said).font(.code(.footnote)).foregroundStyle(theme.secondaryInk).lineLimit(2).textSelection(.enabled) }
                    if helper == nil { Text(fault.advice).font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                }
            }
            if let helper { HelperRow(helper: helper).rows() } else {
                HStack(spacing: 8) {
                    if fault?.who == .again { RunAgain(repository: repository, run: flow.id).buttonStyle(.prominent) }
                    if fault?.who != .owner { HelpButton(help: Help(repository: repository, task: .mend, run: flow.id), isProminent: fault?.who != .again) } else if fault?.kind == .billing {
                        Link(destination: URL(string: "https://github.com/settings/billing")!) { Label("Open billing", systemImage: "creditcard") }.buttonStyle(.prominent)
                    } else { Link(destination: flow.url) { Label("Open on GitHub", systemImage: "arrow.up.right") }.buttonStyle(.prominent) }
                }
                .font(.app(.callout, .medium))
            }
        }
        .padding(Space.margin).card()
    }
}

/// An agent that is on something of the CI, how far it is, and the way to its session.
struct HelperRow: View {
    var helper: CiHelper
    @Environment(AppModel.self) private var app

    var body: some View {
        let talk = app.talks.value?.sessions.first { $0.key == helper.key }
        if helper.session.isEmpty { row(talk) } else { NavigationLink(value: way) { row(talk) }.buttonStyle(Pressable()) }
    }

    /// What an audit found is a list of its own.
    private var way: Place { helper.task == .audit ? .findings(helper.key, in: helper.repository) : .session(helper.key) }

    private func row(_ talk: Talk?) -> some View {
        Row(title: title, way: helper.session.isEmpty ? .nowhere : .on) {
            TechIcon(name: helper.provider, symbol: "sparkles", size: Space.icon)
        } detail: {
            HStack(spacing: 4) {
                if helper.isAutomatic { Image(systemName: "bolt.fill").imageScale(.small).accessibilityLabel(Text("By itself")) }
                state(talk).oneLine()
            }
        } end: {
            if talk?.isRunning == true { Spinner(size: 16) } else if let pull = talk?.pull { PullMark(state: pull.state, checks: pull.checks); Text(verbatim: "#\(pull.number)") }
        } under: {
        }
    }

    private var title: Text {
        switch helper.task {
        case .mend: Text("An agent is on it")
        case .audit: Text("Audit of the CI/CD")
        case .setUp: Text("Sets up \(helper.about)")
        case .finding, .other: Text(verbatim: helper.about)
        }
    }

    private func state(_ talk: Talk?) -> Text {
        if helper.session.isEmpty { return Text("Waits for its machine") }
        guard let talk else { return Text(verbatim: ago(helper.at, at: .now)) }
        if talk.isRunning { return Text("Works for \(length(max(Date.now.timeIntervalSince(helper.at), 0)))") }
        if let title = talk.pull?.state.title { return Text(title) }
        return talk.pull == nil ? Text("Done \(ago(Date(timeIntervalSince1970: talk.updated), at: .now))") : Text("Ready for you to merge")
    }
}

/// What an audit found, the most important first. Each can be handed to an agent by itself.
struct FindingsPage: View {
    var key: TalkKey
    var repository: String
    @State private var found: [CiFinding]?
    @State private var trouble: Trouble?
    @State private var open: CiFinding?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var isRunning: Bool { app.talks.value?.sessions.first { $0.key == key }?.isRunning == true }

    var body: some View {
        Page(name: Text("Findings"), refresh: read) {
            if let found, !found.isEmpty {
                RowSection("Findings", note: Text(found.count, format: .number), inset: Dot.inset) { ForEach(found, id: \.self) { row($0) } }
            } else if isRunning {
                EmptyScene("It still looks", systemImage: "doc.text.magnifyingglass", description: Text("What it finds shows here when it is done"))
            } else if found != nil {
                EmptyScene("No list came of it", systemImage: "checklist", description: Text("The session says what it saw"))
            } else { Pending(trouble: trouble) }
            NavigationLink(value: Place.session(key)) { Label("Open the session", systemImage: "bubble.left") }.buttonStyle(.quiet).font(.app(.callout, .medium))
        }
        .named(Text("Findings"))
        .keepsReading(every: { isRunning ? 15 : 120 }, read)
        .follows(.talks, .helpers)
    }

    private func row(_ finding: CiFinding) -> some View {
        let isOpen = open == finding, given = app.helpers.value?.first { $0.repository == repository && $0.task == .finding && $0.about == finding.title }
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Moves.room) { open = isOpen ? nil : finding } } label: {
                Row(title: Text(verbatim: finding.title), lines: isOpen ? 4 : 2, minHeight: 0) { Dot(hue: finding.weight == .high ? .red : finding.weight == .medium ? .amber : .gray) } detail: {
                    if !finding.file.isEmpty { Text(verbatim: finding.file.split(separator: "/").last.map(String.init) ?? finding.file).oneLine() }
                } end: {
                    if given != nil { Image(systemName: "sparkles").foregroundStyle(Hue.blue.words).accessibilityLabel(Text("An agent is on it")) } else { Image(systemName: "chevron.down").font(.app(.caption, .semibold)).foregroundStyle(theme.colors.tertiaryInk).rotationEffect(.degrees(isOpen ? 180 : 0)) }
                } under: {
                }
            }
            .buttonStyle(Pressable())
            if isOpen {
                VStack(alignment: .leading, spacing: Space.gap) {
                    if !finding.detail.isEmpty { Prose(finding.detail).font(.app(.callout)) }
                    if let given { HelperRow(helper: given).rows() } else { HelpButton(help: Help(repository: repository, task: .finding, finding: finding), title: "Let an agent fix it").font(.app(.callout, .medium)) }
                }
                .padding(.leading, Space.margin + Dot.inset).padding(.trailing, Space.margin).padding(.bottom, Space.gap).transition(.opacity)
            }
        }
    }

    private func read() async {
        do { if let news = try await app.client?.findings(of: key) { withAnimation(Moves.news) { found = news } } } catch { if !Task.isCancelled { trouble = Trouble(error) } }
    }
}
