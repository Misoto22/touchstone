import SwiftUI

/// Begins anything new, from a menu: a window that only asks what it is to be would be one too many.
struct NewButton: View {
    /// Nil: the writer chooses.
    var project: String?
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            Section {
                Button("New session", systemImage: "square.and.pencil") { app.beginSession() }
                Button("New project", systemImage: "square.stack.3d.up") { app.draft = Draft(kind: .project) }
                Button("New automation", systemImage: "clock.arrow.2.circlepath") { app.draft = Draft(kind: .automation) }
                Button("New picture", systemImage: "paintbrush") { app[way].append(.local(.pictures)) }
            }
            Section {
                Button("New task", systemImage: "text.badge.plus") { app.draft = Draft(kind: .task, project: project) }
                Button("Run an agent", systemImage: "play") { app.draft = Draft(kind: .run, project: project) }
                Button("Upgrade packages", systemImage: "shippingbox") { app[way].append(.topic(.packages, project: project)) }
            }
            Section {
                Button("Build an app", systemImage: "hammer") { app.draft = Draft(kind: .build, project: project) }
                Button("New simulator", systemImage: "iphone.gen3.badge.play") { app.draft = Draft(kind: .simulator) }
            }
        } label: { Label { Text(LocalizedStringResource("side.new", defaultValue: "New")) } icon: { Image(systemName: "plus") } }
    }
}
