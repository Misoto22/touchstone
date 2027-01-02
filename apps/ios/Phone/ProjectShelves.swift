import MisotoTheme
import SwiftUI

/// The projects in rows: what needs its owner, what is at work, and the quiet ones folded up.
struct ProjectShelves: View {
    var needing: [Project], working: [Project], main: [Project], side: [Project]
    var at: Date
    var tiles: Namespace.ID

    var body: some View {
        group("Needs you", needing, most: 4, at)
        group("At work", working, most: 2, at)
        VStack(spacing: Space.gap) {
            shelf("Main projects", main, isOpen: needing.count + working.count < 2, at)
            shelf("Side projects", side, isOpen: false, at)
        }
    }

    private func group(_ title: LocalizedStringResource, _ projects: [Project], most: Int, _ at: Date) -> some View {
        ShortSection(title, items: projects, most: most, texts: { [$0.name, $0.about] }) { row($0, at) }
    }

    /// The quiet ones, folded up, with their icons to tell what is in it.
    private func shelf(_ title: LocalizedStringResource, _ projects: [Project], isOpen: Bool, _ at: Date) -> some View {
        Fold(title: title, items: projects, most: 40, isOpen: isOpen) {
            HStack(spacing: -6) { ForEach(projects.prefix(5)) { ProjectTile($0, size: 26) } }
        } line: {
            row($0, at)
        }
    }

    private func row(_ project: Project, _ at: Date) -> some View {
        NavigationLink(value: Place.project(project.name)) { ProjectRow(project: project, at: at, tiles: tiles) }.buttonStyle(Pressable())
            .contextMenu {
                ShelfPicker(project: project).pickerStyle(.inline)
                IconButton(name: project.name)
            }
    }
}
