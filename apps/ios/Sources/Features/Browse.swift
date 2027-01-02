import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Before anything is looked for: every project at hand, and what was done last in any of them.
struct Browse: View {
    var projects: [Project]
    var at: Date
    @State private var showsAll = false
    @Environment(\.dynamicTypeSize) private var size
    private static let most = 8

    private struct News: Identifiable {
        var place: Repository
        var commit: DevelopmentCommit
        var id: URL { commit.url }
    }

    var body: some View {
        let recent = projects.sorted { ($0.lastCommit ?? .distantPast) > ($1.lastCommit ?? .distantPast) }
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Jump to"), note: Text("\(projects.count) projects"))
            VStack(spacing: 0) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: size.isAccessibilitySize ? 2 : 4), spacing: 18) {
                    ForEach(showsAll ? recent : Array(recent.prefix(Self.most))) { project in
                        NavigationLink(value: Place.project(project.name)) { JumpTile(project: project) }.buttonStyle(Pressable())
                    }
                }
                .padding(.horizontal, Space.gap).padding(.vertical, Space.margin)
                if recent.count > Self.most, !showsAll { ToAll(count: recent.count) { withAnimation(Moves.room) { showsAll = true } } }
            }
            .card()
        }
        ShortSection("Latest changes", items: news, most: 4) { each in
            Link(destination: each.commit.url) {
                Row(title: Text(verbatim: Headline(each.commit.title).words), lines: 2) {
                    ProjectTile(each.place)
                } detail: {
                    let kind = Headline(each.commit.title).kind
                    HStack(spacing: 5) {
                        Image(systemName: kind.symbol).imageScale(.small).accessibilityHidden(true)
                        Text("\(each.place.name) · \(ago(each.commit.at, at: at))")
                    }
                    .oneLine()
                } end: {
                } under: {
                }
            }
            .buttonStyle(Pressable())
        }
    }

    /// The latest of each repository first, so that a busy one does not hide the others.
    private var news: [News] {
        projects.flatMap(\.repositories).flatMap { place in
            (place.development?.commits ?? []).filter { $0.isNews }.prefix(3).map { News(place: place, commit: $0) }
        }
        .sorted { $0.commit.at > $1.commit.at }.prefix(20).map(\.self)
    }
}

private struct JumpTile: View {
    var project: Project
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let matter = project.matters.first
        VStack(spacing: 7) {
            ProjectTile(project, size: 52)
                .overlay(alignment: .topTrailing) {
                    if let matter {
                        Circle().fill(matter.hue.tint.ink).frame(width: 12, height: 12).overlay { Circle().strokeBorder(theme.colors.surface, lineWidth: 2) }.offset(x: 4, y: -4)
                    }
                }
            Text(verbatim: project.name).font(.app(.caption, .medium)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity).contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(matter.map { Text("\(project.name), \($0.words)") } ?? Text(verbatim: project.name))
        .accessibilityAddTraits(.isButton)
    }
}
