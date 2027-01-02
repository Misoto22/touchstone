import SwiftUI

/// Begins anything new.
struct NewButton: View {
    /// Nil: the writer chooses.
    var project: String?
    @Environment(AppModel.self) private var app

    var body: some View { Button("New", systemImage: "plus") { app.draft = Draft(project: project) } }
}
