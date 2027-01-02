import MisotoComponents
import MisotoTheme
import SwiftUI

/// Every app that lies on the machine as source, and can be built and put on a simulator.
struct AppsPage: View {
    @Environment(AppModel.self) private var app
    @State private var words = ""

    var body: some View {
        Page(name: Text("Apps to build"), refresh: app.readControl) {
            LoadedContent(loaded: app.control) { control, at in
                let names = control.apps.grouped(words)
                Head(title: Text("Apps to build"), detail: Text("\(control.apps.count) checkouts")) { WorkIcon(symbol: "hammer", tint: Hue.blue.tint, size: 56) }
                GoingOn(going: control.going.filter { if case .job(let job) = $0.source { job.kind == .build } else { false } }, namesPlace: true, at: at)
                if names.isEmpty { ContentUnavailableView.search(text: words) }
                ForEach(names, id: \.name) { each in
                    ShortSection("\(each.name)", items: each.apps, most: 3) { one in
                        Button { app.draft = Draft(kind: .build, app: one.id) } label: { BuildableRow(app: one) }.buttonStyle(Pressable())
                    }
                }
            }
        }
        .named("Apps to build")
        .looksFor($words, prompt: "Apps, folders, branches")
        .toolbar { BarItem { Act("Look for apps again", symbol: "arrow.clockwise") { try await app.command(.findApps) } } }
        .follows(.control)
    }
}

extension [Buildable] {
    /// By name, for one app lies in many checkouts. Those with the words in them only.
    func grouped(_ words: String) -> [(name: String, apps: [Buildable])] {
        let terms = words.split(separator: " ")
        let found = filter { one in terms.allSatisfy { term in [one.name, one.place, one.branch].contains { $0.localizedStandardContains(term) } } }
        return Dictionary(grouping: found, by: \.name).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value.sorted { $0.place.count < $1.place.count }) }
    }
}

struct BuildableRow: View {
    var app: Buildable

    var body: some View {
        Row(title: Text(verbatim: app.place), way: .on) {
            TechIcon(name: "swift", symbol: "app")
        } detail: {
            // A worktree that stands on a commit has no branch.
            if !app.branch.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").imageScale(.small).accessibilityHidden(true)
                    Text(verbatim: app.branch)
                }
                .oneLine()
            }
        } end: {
            HStack(spacing: 6) {
                ForEach(app.platforms, id: \.self) { Image(systemName: SimulatorKind(platform: $0).symbol).accessibilityLabel(Text(verbatim: $0)) }
            }
            .font(.subheadline).foregroundStyle(Hue.gray.words)
        } under: {
        }
    }
}
