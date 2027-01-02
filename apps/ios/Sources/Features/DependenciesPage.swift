import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// All projects that use each other, as a picture. A tap on one shows its own lines, and under the picture what they are.
struct DependenciesPage: View {
    @Environment(AppModel.self) private var app
    /// Nearly everything uses the shared CI, which would hide the rest.
    @State private var kinds: Set<NeedKind> = [.package, .image, .source, .other]
    @State private var chosen: String?

    var body: some View {
        Page(name: Text("Dependencies"), refresh: app.readProjects) {
            LoadedContent(loaded: app.projects) { projects, _ in
                let needs = projects.flatMap { $0.needs ?? [] }, graph = app.graph(kinds)
                Head(title: Text("Dependencies"), detail: detail(needs)) { WorkIcon(symbol: "point.3.connected.trianglepath.dotted", tint: Hue.blue.tint, size: 56) }
                filter(NeedKind.allCases.filter { kind in needs.contains { $0.kind == kind } })
                if graph.edges.isEmpty {
                    EmptyScene("No project uses another", systemImage: "point.3.connected.trianglepath.dotted")
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        GraphView(graph: graph, chosen: $chosen)
                        Text("What is above is used by what is below. Dashed: not the latest version.").font(.app(.caption)).foregroundStyle(Hue.gray.words)
                    }
                    .padding(Space.margin).card()
                }
                if let chosen, let project = app.project(chosen) {
                    NavigationLink(value: Place.project(chosen)) {
                        Row(title: Text(verbatim: chosen), way: .on) { ProjectTile(project) } detail: { Text("Open the project").oneLine() } end: {} under: {}.rows()
                    }
                    .buttonStyle(Pressable())
                    Dependencies(project: project).id(chosen)
                } else {
                    Behind(projects: projects)
                }
            }
        }
        .named("Dependencies")
        .follows(.projects)
    }

    private func detail(_ needs: [Need]) -> Text {
        let behind = needs.count(where: \.isBehind)
        return behind > 0 ? Text("\(behind) behind the latest version") : Text("All use the latest versions")
    }

    private func filter(_ known: [NeedKind]) -> some View {
        FlowLine(spacing: 8) {
            ForEach(known, id: \.self) { kind in
                let isOn = kinds.contains(kind)
                Button { withAnimation(Moves.room) { if isOn { kinds.remove(kind) } else { kinds.insert(kind) } } } label: {
                    Label { Text(kind.title) } icon: { Image(systemName: isOn ? "checkmark" : kind.symbol).imageScale(.small).foregroundStyle(kind.colour).frame(width: 16) }.font(.app(.footnote, .semibold)).frame(minHeight: 30)
                }
                .buttonStyle(.quiet).buttonBorderShape(.capsule).controlSize(.small).opacity(isOn ? 1 : 0.6).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Who should move to a newer version, until a project is chosen.
private struct Behind: View {
    var projects: [Project]

    private struct Entry: Identifiable {
        var project: String
        var need: Need
        var id: String { need.id }
    }

    var body: some View {
        let entries = projects.flatMap { project in (project.needs ?? []).filter(\.isBehind).map { Entry(project: project.name, need: $0) } }
        ShortSection("Behind", items: entries, most: 5) { each in
            NavigationLink(value: Place.project(each.project)) {
                Row(title: Text(verbatim: each.project), way: .on) {
                    WorkIcon(symbol: each.need.kind.symbol, tint: Hue.amber.tint, size: 40)
                } detail: {
                    Text("uses \(each.need.name) \(each.need.version), latest is \(each.need.latest)").oneLine()
                    Text(verbatim: each.need.file).font(.app(.footnote)).oneLine()
                } end: {
                } under: {
                }
            }
            .buttonStyle(Pressable())
        }
    }
}

private struct GraphView: View {
    var graph: Graph
    @Binding var chosen: String?
    @State private var places: [String: CGRect] = [:]
    @Environment(\.misotoTheme) private var theme
    private nonisolated static let space = "graph"
    /// Side by side at most. A row that is longer goes on below.
    private static let most = 4

    var body: some View {
        VStack(spacing: 44) {
            ForEach(Array(graph.rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 22) {
                    ForEach(lines(row), id: \.self) { line in
                        HStack(alignment: .top, spacing: 0) { ForEach(line, id: \.self) { node($0).frame(maxWidth: .infinity) } }
                    }
                }
            }
        }
        .padding(.vertical, 6).frame(maxWidth: .infinity)
        .background { lines }
        .coordinateSpace(.named(Self.space))
        .contentShape(.rect).onTapGesture { choose(nil) }
    }

    private func lines(_ row: [String]) -> [[String]] { stride(from: 0, to: row.count, by: Self.most).map { Array(row[$0..<min($0 + Self.most, row.count)]) } }

    private var lines: some View {
        // Named here, or a place that changes draws nothing anew.
        Canvas { [places] page, _ in
            for edge in graph.edges {
                guard let from = places[edge.from], let to = places[edge.to] else { continue }
                let isNear = chosen == nil || edge.from == chosen || edge.to == chosen
                var path = Path()
                let start = CGPoint(x: to.midX, y: to.maxY + 3), end = CGPoint(x: from.midX, y: from.minY - 3), bend = max(abs(end.y - start.y) * 0.5, 16)
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: start.x, y: start.y + bend), control2: CGPoint(x: end.x, y: end.y - bend))
                let colour = (edge.kinds.first ?? .other).colour.opacity(isNear ? (chosen == nil ? 0.6 : 1) : 0.12)
                page.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: chosen != nil && isNear ? 2.5 : 1.8, lineCap: .round, dash: edge.isBehind ? [5, 5] : []))
                page.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(colour))
            }
        }
        .accessibilityHidden(true)
    }

    private func node(_ name: String) -> some View {
        let isNear = chosen == nil || name == chosen || graph.edges.contains { ($0.from == chosen && $0.to == name) || ($0.to == chosen && $0.from == name) }
        return Button { choose(chosen == name ? nil : name) } label: {
            VStack(spacing: 5) {
                Tile(name: name).overlay { if chosen == name { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.accent, lineWidth: 2.5).padding(-4) } }
                Text(verbatim: name).font(.app(.caption2, .medium, most: 1.3)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 3).background(theme.colors.surface.opacity(0.85), in: .rect(cornerRadius: 4))
            }
            .frame(maxWidth: 84)
        }
        .buttonStyle(Pressable())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { places[name] = $0 }
        .opacity(isNear ? 1 : 0.3)
        .accessibilityLabel(Text(verbatim: name)).accessibilityAddTraits(chosen == name ? .isSelected : [])
    }

    private func choose(_ name: String?) { withAnimation(Moves.choice) { chosen = name } }

    private struct Tile: View {
        var name: String
        @Environment(AppModel.self) private var app
        var body: some View { ProjectTile(name: name, repositories: app.project(name)?.repositories.map(\.repository) ?? []) }
    }
}
