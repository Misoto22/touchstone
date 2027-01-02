import MisotoComponents
import MisotoTheme
import SwiftUI

/// What a project uses of the owner's other ones, and who uses it.
struct Dependencies: View {
    var project: Project
    @Environment(AppModel.self) private var app

    private struct Entry: Identifiable {
        var project: String
        var needs: [Need]
        var id: String { project }
    }

    var body: some View {
        let own = Dictionary(grouping: (project.needs ?? []).filter { $0.on != project.name }, by: \.on).map { Entry(project: $0, needs: $1) }
        section("Depends on", own, showsVersion: true)
        section("Used by", (app.projects.value ?? []).using(project.name).map { Entry(project: $0.project.name, needs: $0.needs) }, showsVersion: false)
    }

    private func section(_ title: LocalizedStringResource, _ entries: [Entry], showsVersion: Bool) -> some View {
        ShortSection(title, items: entries.sorted { (rank($0), $0.project) < (rank($1), $1.project) }, most: 3) { entry in
            NavigationLink(value: Place.project(entry.project)) { DependencyRow(name: entry.project, needs: entry.needs, latest: showsVersion) }.buttonStyle(Pressable())
        }
    }

    /// What is behind first, and the shared CI last.
    private func rank(_ entry: Entry) -> Int { entry.needs.contains { $0.isBehind } ? 0 : entry.needs.allSatisfy { $0.kind == .ci } ? 2 : 1 }
}

/// The other project, in which way it is used, and whether in its latest version.
struct DependencyRow: View {
    var name: String
    var needs: [Need]
    /// The newest version is of the project that is named, and not of this one.
    var latest: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        let behind = needs.first(where: \.isBehind), first = behind ?? needs.first { !$0.version.isEmpty }
        Row(title: Text(verbatim: name), way: .on) {
            ProjectTile(name: name, repositories: app.project(name)?.repositories.map(\.repository) ?? [])
        } detail: {
            HStack(spacing: 10) {
                ForEach(kinds, id: \.self) { kind in Label { Text(kind.title) } icon: { Image(systemName: kind.symbol).imageScale(.small) }.labelIconToTitleSpacing(4) }
            }
            .oneLine()
        } end: {
            if let behind {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: "\(behind.version) → \(behind.latest)").font(.app(.footnote, .semibold)).foregroundStyle(Hue.amber.words)
                    Text("Behind").font(.app(.caption)).foregroundStyle(Hue.amber.words)
                }
                .lineLimit(1)
            } else if let first { Text(verbatim: first.version).font(.app(.footnote)).foregroundStyle(Hue.gray.words).lineLimit(1) }
        } under: {
        }
    }

    private var kinds: [NeedKind] { NeedKind.allCases.filter { kind in needs.contains { $0.kind == kind } } }
}

extension NeedKind {
    var title: LocalizedStringResource {
        switch self {
        case .package: "Package"
        case .image: "Image"
        case .source: "Source"
        case .ci: "CI"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .package: "shippingbox"
        case .image: "cube"
        case .source: "chevron.left.forwardslash.chevron.right"
        case .ci: "checklist"
        case .other: "link"
        }
    }

    var colour: Color {
        switch self {
        case .package: Series.colours[2]
        case .image: Series.colours[1]
        case .source: Series.colours[3]
        case .ci: Series.colours[4]
        case .other: Series.rest
        }
    }
}
