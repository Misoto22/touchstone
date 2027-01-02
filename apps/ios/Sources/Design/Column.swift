import SwiftUI

/// Things below each other that are as wide as there is room. Unlike a stack it never tries how tall they would like to be, which for a
/// page full of words costs more than to draw it.
struct Column: Layout {
    /// What is left free above and below them, for others that are not drawn.
    var above: CGFloat = 0, below: CGFloat = 0
    /// Where the last one ends, whatever is above. They stand on it then, and take what they need from the room above.
    var end: CGFloat?

    struct Heights { var width: CGFloat?, sizes: [CGSize] = [], all: CGFloat = 0 }

    func makeCache(subviews _: Subviews) -> Heights { Heights() }
    func updateCache(_ cache: inout Heights, subviews _: Subviews) { cache = Heights() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Heights) -> CGSize {
        measure(proposal.width, subviews, &cache)
        return CGSize(width: cache.sizes.lazy.map(\.width).max() ?? 0, height: (end ?? above + cache.all) + below)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Heights) {
        measure(proposal.width, subviews, &cache)
        var y = bounds.minY + (end.map { $0 - cache.all } ?? above)
        for (view, size) in zip(subviews, cache.sizes) {
            y += view[ColumnGap.self]
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: proposal.width, height: nil))
            y += size.height
        }
    }

    func spacing(subviews _: Subviews, cache _: inout Heights) -> ViewSpacing { .zero }

    // Nothing is lined up with what is in it. Unless that is said, each of them is asked, and lays itself out to answer.
    func explicitAlignment(of _: HorizontalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout Heights) -> CGFloat? { nil }
    func explicitAlignment(of _: VerticalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout Heights) -> CGFloat? { nil }

    private func measure(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout Heights) {
        guard cache.width != width || cache.sizes.count != subviews.count else { return }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        cache = Heights(width: width, sizes: sizes, all: zip(subviews, sizes).reduce(0) { $0 + $1.0[ColumnGap.self] + $1.1.height })
    }
}

private struct ColumnGap: LayoutValueKey { static let defaultValue: CGFloat = 0 }

extension View {
    /// What is between this and what stands above it in a `Column`.
    func below(_ gap: CGFloat) -> some View { layoutValue(key: ColumnGap.self, value: gap) }
}
