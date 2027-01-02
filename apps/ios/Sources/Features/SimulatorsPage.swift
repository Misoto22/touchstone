import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Every simulator of the machine that runs the service, those that are on first.
struct SimulatorsPage: View {
    @Environment(AppModel.self) private var app
    /// Nil: all.
    @State private var kind: SimulatorKind?
    @State private var words = ""

    var body: some View {
        let kinds = SimulatorKind.allCases.filter { kind in app.control.value?.simulators.contains { $0.kind == kind } == true }
        SidePages(
            selection: $kind, choices: [.init(value: nil, name: "All", symbol: "square.grid.2x2")] + (kinds.count > 1 ? kinds.map { .init(value: Optional($0), name: "\($0.title)", symbol: $0.symbol) } : []),
            refresh: app.readControl
        ) { kind in
            LoadedContent(loaded: app.control) { control, at in
                let all = control.simulators.filter { (kind == nil || $0.kind == kind) && [$0.name, $0.platform, $0.version, $0.kind.title].match(words) }, off = all.filter { !$0.isOn }
                let jobs = control.going.filter { going in if case .job(let job) = going.source { all.contains { $0.udid == job.target } } else { false } }
                SimulatorStrip(title: "On", simulators: all.filter(\.isOn), jobs: control.jobs)
                GoingOn(going: jobs, namesPlace: true, at: at)
                if !off.isEmpty {
                    VStack(alignment: .leading, spacing: Space.title) {
                        SectionTitle(title: Text("Off"), note: Text(off.count, format: .number))
                        VStack(spacing: Space.gap) {
                            ForEach(platforms(off), id: \.name) { group in
                                Fold(title: "\(group.name)", items: group.simulators, texts: { [$0.name] }, isOpen: kind != nil || !words.isEmpty) {
                                    HStack(spacing: 8) { ForEach(Set(group.simulators.map(\.kind)).sorted { $0.place < $1.place }, id: \.self) { Image(systemName: $0.symbol).foregroundStyle(Hue.gray.words) } }
                                } line: { simulator in
                                    NavigationLink(value: Place.simulator(simulator.udid)) { SimulatorRow(simulator: simulator, job: control.jobs.last { $0.target == simulator.udid && $0.isGoing }) }.buttonStyle(Pressable())
                                }
                            }
                        }
                    }
                }
                if all.isEmpty, !words.isEmpty { ContentUnavailableView.search(text: words) } else if all.isEmpty { EmptyScene("No simulators yet", systemImage: "iphone.slash", description: Text("Create one with the plus button.")) }
            }
        }
        .named(Text(verbatim: "Simulators"))
        .modifier(LooksFor(words: $words, isOn: (app.control.value?.simulators.count ?? 0) > 12))
        .toolbar { BarItem { Button("New simulator", systemImage: "plus") { app.draft = Draft(kind: .simulator) } } }
        .follows(.control)
    }

    /// By system, the newest first.
    private func platforms(_ simulators: [Simulator]) -> [(name: String, simulators: [Simulator])] {
        let groups = Dictionary(grouping: simulators) { "\($0.platform) \($0.version)" }
        let names = groups.keys.sorted { one, other in
            guard let mine = groups[one]?.first, let yours = groups[other]?.first else { return false }
            if mine.platform != yours.platform { return mine.kind.place < yours.kind.place }
            return one.compare(other, options: .numeric) == .orderedDescending
        }
        return names.map { name in (name, (groups[name] ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
    }
}

/// A field to look for one, where there are many.
private struct LooksFor: ViewModifier {
    @Binding var words: String
    var isOn: Bool

    func body(content: Content) -> some View { if isOn { content.looksFor($words, always: false) } else { content } }
}

struct SimulatorRow: View {
    var simulator: Simulator
    /// What is done with it now.
    var job: Job?

    var body: some View {
        Row(title: Text(verbatim: simulator.name), way: .on) {
            WorkIcon(symbol: simulator.kind.symbol, tint: (simulator.isOn ? Hue.green : .gray).tint, size: 40)
        } detail: {
            if let job { Text(job.activity.title).foregroundStyle(Hue.blue.words).breathes().oneLine() } else { Text(verbatim: "\(simulator.platform) \(simulator.version)").oneLine() }
        } end: {
            if let share = job?.share { EndShare(share: share) } else if simulator.isOn { Text("On").font(.app(.footnote, .semibold)).foregroundStyle(Hue.green.words) }
        } under: {
        }
    }
}

extension SimulatorKind {
    /// The first that runs it.
    init(platform: String) {
        self = switch platform {
        case "iOS": .iphone
        case "tvOS": .tv
        case "watchOS": .watch
        case "visionOS": .vision
        default: .other
        }
    }

    /// The names Apple gives them, in any language.
    var title: String {
        switch self {
        case .iphone: "iPhone"
        case .ipad: "iPad"
        case .tv: "TV"
        case .watch: "Watch"
        case .vision: "Vision"
        case .other: "…"
        }
    }

    var symbol: String {
        switch self {
        case .iphone: "iphone.gen3"
        case .ipad: "ipad"
        case .tv: "appletv"
        case .watch: "applewatch"
        case .vision: "visionpro"
        case .other: "rectangle.dashed"
        }
    }

    fileprivate var place: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}
