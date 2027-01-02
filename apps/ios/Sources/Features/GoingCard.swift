import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Something that goes on, with a moving picture of it: whose it is, what about, how far, and what it has in hand.
struct GoingCard: View {
    var going: Going
    /// Left out on the page of the project itself.
    var namesPlace = true
    var at: Date
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        switch going.source {
        case .run(let run): NavigationLink(value: Place.run(run.id)) { card }.buttonStyle(Pressable())
        case .workflows(let flows): Link(destination: flows[0].url) { card }.buttonStyle(Pressable())
        case .job(let job): JobCard(job: job, place: going.place, at: at)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            ActivityStage(activity: going.activity, share: going.share(at: at), words: going.files)
            VStack(alignment: .leading, spacing: Space.gap) {
                HStack(spacing: Space.gap) {
                    if namesPlace { ProjectTile(name: going.place, repositories: going.repositories) }
                    VStack(alignment: .leading, spacing: 2) {
                        going.title.font(.app(.headline)).foregroundStyle(theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                        detail.font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).contentTransition(.numericText()).oneLine()
                    }
                    Spacer(minLength: 0)
                    if let share = going.share(at: at) {
                        Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.title3).monospacedDigit()).foregroundStyle(theme.ink)
                            .contentTransition(.numericText(value: share))
                    }
                }
                if case .run(let run) = going.source { StepTrack(run: run, at: at) } else if let share = going.share(at: at) { ShareBar(share: share, hue: .blue) }
                if let hand { hand.font(.code(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1).truncationMode(.head) }
            }
            .padding(Space.margin)
        }
        .frame(maxHeight: .infinity, alignment: .top).card().contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: Text {
        switch going.source {
        case .run(let run):
            let words = run.title.isEmpty ? Text(verbatim: run.time(at: at)) : Text("\(run.agent) · \(run.time(at: at))")
            return namesPlace ? Text("\(going.place) · \(words)") : words
        case .workflows(let flows):
            let end = flows.compactMap { $0.end(at: at) }.max()
            let words = flows.count == 1 ? Text(verbatim: flows[0].name) : Text("\(flows.count) workflows")
            let whole = end.map { Text("\(words) · \(String(localized: "about \(length(max($0.timeIntervalSince(at), 1))) left"))") } ?? words
            return namesPlace ? Text("\(going.place) · \(whole)") : whole
        case .job: return Text(verbatim: going.place)
        }
    }

    /// What it has in hand.
    private var hand: Text? {
        switch going.source {
        case .run(let run): run.doing
        case .workflows(let flows): flows.first { $0.state == .running && !$0.step.isEmpty }.map { Text(verbatim: $0.step) }
        case .job: nil
        }
    }
}

/// The same in one line, for what goes on beside it.
struct GoingRow: View {
    var going: Going
    var at: Date
    @Environment(AppModel.self) private var app

    var body: some View {
        switch going.source {
        case .run(let run): NavigationLink(value: Place.run(run.id)) { row(isOn: true) }.buttonStyle(Pressable())
        case .workflows(let flows): Link(destination: flows[0].url) { row() }.buttonStyle(Pressable())
        case .job(let job):
            let isMachine = app.control.value?.machines.contains { $0.id == job.target } == true
            NavigationLink(value: isMachine ? Place.machine(job.target, .updates) : .simulator(job.target)) { row(isOn: true) }.buttonStyle(Pressable())
        }
    }

    private func row(isOn: Bool = false) -> some View {
        Row(title: going.title, way: isOn ? .on : .still) {
            if going.repositories.isEmpty { WorkIcon(symbol: going.activity.symbol, tint: Hue.blue.tint, size: Space.icon) } else { ProjectTile(name: going.place, repositories: going.repositories) }
        } detail: {
            Text("\(going.place) · \(Text(going.activity.title))").oneLine()
        } end: {
            if let share = going.share(at: at) { EndShare(share: share) }
        } under: {
        }
    }
}

extension Going {
    fileprivate var title: Text {
        switch source {
        case .run(let run): run.title.isEmpty ? run.agent : Text(verbatim: Headline(run.title).words)
        case .workflows(let flows): Text(verbatim: Headline(flows[0].title.isEmpty ? flows[0].name : flows[0].title).words)
        case .job(let job): Text(verbatim: job.title)
        }
    }
}

/// The moving picture, with a word for what it shows.
struct ActivityStage: View {
    var activity: Activity
    var share: Double?
    /// What is being worked on, such as the files of a build. The last of them is named.
    var words: [String] = []
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        SceneView(activity: activity, share: share, margin: EdgeInsets(top: 34, leading: 0, bottom: 14, trailing: 0))
            .frame(maxWidth: .infinity)
            .background(theme.paper.opacity(0.65))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    Label { Text(activity.title) } icon: { Image(systemName: activity.symbol).imageScale(.small) }
                        .font(.app(.footnote, .semibold)).foregroundStyle(activity.category == .development ? Hue.blue.words : Hue.amber.words)
                    if let word = words.last {
                        Text(verbatim: word).font(.code(.caption)).foregroundStyle(theme.secondaryInk).lineLimit(1).truncationMode(.middle)
                            .id(word).transition(.opacity)
                    }
                }
                .animation(Moves.news, value: words.last)
                .padding(.leading, Space.margin).padding(.trailing, 64).padding(.top, 12)
            }
            .overlay(alignment: .topTrailing) {
                Text(verbatim: activity.category == .development ? "Dev" : "Ops").font(.app(.caption)).foregroundStyle(theme.colors.tertiaryInk)
                    .padding(.horizontal, Space.margin).padding(.top, 13)
            }
            .id(activity)
            .transition(.opacity)
    }
}

/// Something a machine does for its owner. It can be given up, and says what it printed.
struct JobCard: View {
    var job: Job
    var place: String
    var at: Date
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var showsLines = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if job.isGoing { ActivityStage(activity: job.activity, share: job.share, words: job.files) }
            VStack(alignment: .leading, spacing: Space.gap) {
                HStack(spacing: Space.gap) {
                    WorkIcon(symbol: job.activity.symbol, tint: hue.tint, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: job.title).font(.app(.headline)).foregroundStyle(theme.ink).lineLimit(2)
                        HStack(spacing: 5) {
                            if let machine = app.control.value?.machines.first(where: { $0.id == job.target }) { SystemMark(kind: machine.kind) } else if let simulator = app.control.value?.simulators.first(where: { $0.udid == job.target }) {
                                Image(systemName: simulator.kind.symbol).imageScale(.small).accessibilityHidden(true)
                            }
                            Text("\(place) · \(state)").lineLimit(1)
                        }
                        .font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                    }
                    Spacer(minLength: 0)
                    if job.isGoing {
                        if let share = job.share { Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.title3).monospacedDigit()).contentTransition(.numericText(value: share)) }
                        Act("Stop", symbol: "stop.fill") { try await app.command(.stop(job: job.id)) }
                            .labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small)
                    }
                }
                if job.isGoing { if let share = job.share { ShareBar(share: share, hue: .blue) } }
                if job.ok == false, !job.detail.isEmpty {
                    Text(verbatim: job.detail).font(.app(.footnote)).foregroundStyle(Hue.red.words).textSelection(.enabled)
                }
                if !job.lines.isEmpty {
                    Button { withAnimation(Moves.room) { showsLines.toggle() } } label: {
                        Group {
                            if showsLines { Text(verbatim: job.lines.joined(separator: "\n")) } else { Text(verbatim: job.isGoing && job.kind != .build ? job.lines.last ?? "" : String(localized: "Show the output")).lineLimit(1) }
                        }
                        .font(.code(.caption2)).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Space.margin)
        }
        .card()
    }

    private var hue: Hue { job.ok == nil ? .blue : job.ok == true ? .green : .red }

    private var state: Text {
        switch job.ok {
        case nil: job.detail.isEmpty ? Text("for \(length(at.timeIntervalSince(job.started)))") : job.step.map { Text($0) } ?? Text(verbatim: job.detail)
        case true?: Text("Done \(ago(job.finished ?? job.started, at: at))")
        case false?: Text("Failed \(ago(job.finished ?? job.started, at: at))")
        }
    }
}

extension Job {
    /// The files it names in what it printed last, each once.
    var files: [String] {
        lines.suffix(40).flatMap { $0.matches(of: /([\w+\-]+\.(?:swift|metal|mm?|cpp|c|xcassets|xcstrings|storyboard|xib))\b/).map { String($0.1) } }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

extension Job {
    /// What Xcode calls the step it is at, in words.
    var step: LocalizedStringResource? {
        guard kind == .build else { return nil }
        return switch detail {
        case "generating the project": "Making the project"
        case "compiling", "SwiftCompile", "CompileC", "SwiftDriver", "SwiftEmitModule": "Compiling"
        case "CompileAssetCatalog", "CompileXCStrings", "ProcessInfoPlistFile", "CopySwiftLibs": "Resources"
        case "Ld": "Linking"
        case "CodeSign": "Signing"
        case "PhaseScriptExecution": "Running a script"
        case "installing": "Installing on the simulator"
        default: nil
        }
    }
}

extension Going {
    fileprivate var files: [String] { if case .job(let job) = source { job.files } else { [] } }
}

extension Activity {
    var title: LocalizedStringResource {
        switch self {
        case .reading: "Reading code"
        case .writing: "Writing code"
        case .testing: "Running tests"
        case .reviewing: "Review"
        case .talking: "Answering"
        case .proposing: "Opening a PR"
        case .checking: "CI"
        case .deploying: "Deployment"
        case .upgrading: "Upgrading packages"
        case .building: "Building"
        case .starting: "Starting"
        case .installing: "Installing packages"
        case .linting: "Checking style and types"
        case .scanning: "Looking for holes"
        case .packing: "Building"
        case .browsing: "Testing in a browser"
        case .releasing: "Releasing a version"
        }
    }

    var symbol: String {
        switch self {
        case .reading: "magnifyingglass"
        case .writing: "pencil.line"
        case .testing: "testtube.2"
        case .reviewing: "checkmark.seal"
        case .talking: "bubble.left.and.bubble.right"
        case .proposing: "arrow.triangle.pull"
        case .checking: "checklist"
        case .deploying: "shippingbox"
        case .upgrading: "arrow.up.circle"
        case .building: "hammer"
        case .starting: "power"
        case .installing: "square.and.arrow.down.on.square"
        case .linting: "ruler"
        case .scanning: "shield.lefthalf.filled"
        case .packing: "square.stack.3d.up"
        case .browsing: "macwindow.and.cursorarrow"
        case .releasing: "tag"
        }
    }
}
