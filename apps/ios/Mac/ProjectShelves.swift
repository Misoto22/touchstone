import MisotoMotion
import MisotoTheme
import SwiftUI

/// The projects one under the other, so that how they stand can be read down a line: what needs its owner or is at work, then the main ones and those on the side.
struct ProjectShelves: View {
    var needing: [Project], working: [Project], main: [Project], side: [Project]
    var at: Date
    var tiles: Namespace.ID

    var body: some View {
        Shelf(title: "Needs you", projects: needing, most: 8, at: at)
        Shelf(title: "At work", projects: working, most: 4, at: at)
        Shelf(title: "Main projects", projects: main, most: 12, at: at)
        Shelf(title: "Side projects", projects: side, most: 6, at: at)
    }
}

private struct Shelf: View {
    var title: LocalizedStringResource
    var projects: [Project]
    var most: Int
    var at: Date
    @State private var showsAll = false

    var body: some View {
        if !projects.isEmpty {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text(title), note: projects.count > most ? Text(projects.count, format: .number) : nil)
                VStack(spacing: 0) {
                    ForEach(showsAll ? projects : Array(projects.prefix(most))) { project in
                        NavigationLink(value: Place.project(project.name)) { ProjectRow(project: project, at: at) }.buttonStyle(Pressable())
                            .menuAtPointer {
                                ShelfPicker(project: project).pickerStyle(.inline)
                                IconButton(name: project.name)
                            }
                    }
                }
                .rows()
                if projects.count > most, !showsAll {
                    Button { withAnimation(Moves.room) { showsAll = true } } label: { Text("Show all \(projects.count)") }.buttonStyle(.quiet)
                }
            }
        }
    }
}

/// Cards beside each other, as many as there is room for, and none of them alone in a line that two could share.
struct Cards<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Group(subviews: content) { all in LazyVGrid(columns: [GridItem(.adaptive(minimum: all.count % 3 == 0 ? 264 : 320), spacing: Space.gap)], spacing: Space.gap) { all } } }
}
