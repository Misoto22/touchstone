import SwiftUI

extension SheetPage {
    init(_ title: Text, leaves: Leaves? = nil, spacing: CGFloat = Space.section, @ViewBuilder content: () -> Content, @ViewBuilder choice: () -> Choice = { EmptyView() }, @ViewBuilder action: () -> Action = { EmptyView() }, @ViewBuilder foot: () -> Foot = { EmptyView() }) {
        (self.title, self.leaves, self.spacing, self.content, self.choice, self.action, self.foot) = (title, leaves, spacing, content(), choice(), action(), foot())
    }
}

extension EnvironmentValues {
    /// Inside a sheet that draws its own head.
    @Entry var isSheet = false
    /// It stands in a page with other things, as wide as they are.
    @Entry var isOnPage = false
    /// How wide what one writes in may be at the foot of a page.
    @Entry var fieldRoom: CGFloat = 760
    /// The titles of sections are as strong as those of the settings around them.
    @Entry var hasStrongTitles = false
    /// Inside a small panel at the button that opened it: it needs no name, is left with a click beside it, and holds as little as it can.
    @Entry var isPanel = false
    /// How that panel is left from inside.
    @Entry var leavesPanel: (@MainActor () -> Void)?
}

/// Leaves the sheet or the small panel that this is in.
struct Leave: DynamicProperty {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.leavesPanel) private var leavesPanel
    @MainActor func callAsFunction() { if let leavesPanel { leavesPanel() } else { dismiss() } }
}
