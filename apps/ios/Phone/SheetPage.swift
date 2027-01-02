import MisotoTheme
import SwiftUI

/// How a sheet is left: as it was, or because all is done. Nil on a page that another one of the sheet led to.
enum Leaves { case cancel, close, done }

/// A page of a sheet: its name and its buttons are in the bar.
struct SheetPage<Choice: View, Action: View, Foot: View, Content: View>: View {
    var title: Text
    var leaves: Leaves?
    var spacing: CGFloat = Space.section
    @ViewBuilder var content: Content
    /// What it is about, where that is chosen here.
    @ViewBuilder var choice: Choice
    /// The button that does it.
    @ViewBuilder var action: Action
    /// Stays at the foot while the rest scrolls.
    @ViewBuilder var foot: Foot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: spacing) { choice; content }.padding(Space.margin) }
            .scrollDismissesKeyboard(.interactively).background(Ground.paper)
            .safeAreaBar(edge: .bottom) { foot }
            .navigationTitle(title).toolbarTitleDisplayMode(.inline)
            .toolbar {
                if let leaves {
                    switch leaves {
                    case .cancel: ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                    case .close: ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                    case .done: ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
                    }
                }
                if Action.self != EmptyView.self { ToolbarItem(placement: .confirmationAction) { action } }
            }
    }
}

extension View {
    /// What is chosen from a button, in a sheet of its own.
    func choosing(_ isOpen: Binding<Bool>, @ViewBuilder from content: @escaping () -> some View) -> some View {
        sheet(isPresented: isOpen) { content().asSheet().presentationDetents([.large]).presentationDragIndicator(.visible) }
    }

    /// Rows below each other lie on a card.
    func rows() -> some View { card() }
    /// Where something is looked for.
    func seeking() -> some View {
        HStack(spacing: 10) { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); self }.padding(.horizontal, Space.margin).frame(minHeight: 50).card()
    }
    /// Where something longer is written.
    func writing() -> some View { padding(Space.margin).card() }
}

/// What a form is for, on a line of its own.
struct Chooser<Label: View>: View {
    /// Whether there is anything to choose.
    var isOpen: Bool
    @ViewBuilder var label: Label
    @Environment(\.misotoTheme) private var theme
    static var mark: CGFloat { 28 }

    var body: some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 0)
            if isOpen { Image(systemName: "chevron.up.chevron.down").font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
        }
        .padding(.horizontal, Space.margin).frame(minHeight: 52).card()
    }
}
