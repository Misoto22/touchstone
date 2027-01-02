import SwiftUI

extension View {
    /// Takes the room that there is, and is never asked how much it wants. A page that scrolls would have to lay out all that is on it
    /// for the answer, once for each width that somebody above thinks of.
    func fillsItsPlace() -> some View { Fills { self } }
}

private struct Fills: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }

    func spacing(subviews _: Subviews, cache _: inout ()) -> ViewSpacing { .zero }

    // As in `Column`: nobody is to be asked for a line that nothing stands on.
    func explicitAlignment(of _: HorizontalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of _: VerticalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGFloat? { nil }
}
