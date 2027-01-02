import MisotoComponents
import MisotoTheme
import SwiftUI

/// The picture of a kind of work, drawn with a thin line and without a ground. Here it stands in place of the one of AppleKit, so that
/// only what is wrong or waits has a colour.
struct WorkIcon: View {
    var symbol: String
    var tint: WorkTint
    var size: CGFloat = 28
    @Environment(\.misotoTheme) private var theme

    private var speaks: Bool { [Hue.red, .amber].contains { $0.tint == tint } }

    var body: some View {
        let side = min(size, Space.icon)
        Image(systemName: symbol).font(.system(size: side * 0.56, weight: .light)).foregroundStyle(speaks ? tint.ink : theme.ink.opacity(0.78))
            .atStart(of: side).accessibilityHidden(true)
    }
}

extension View {
    /// A sign without a ground, in the place of an icon. It begins where the title over its list begins, and not in the middle of a plate that
    /// nobody sees. All are in the middle of one narrow column, since none is as wide as another. Smaller ones stand in something, such as a ring,
    /// and are in its middle.
    func atStart(of side: CGFloat) -> some View {
        let isInRow = side >= Space.icon
        return frame(width: isInRow ? side * 0.7 : side, height: side).frame(width: side, alignment: isInRow ? .leading : .center)
    }
}

/// The rows of a list, one below the other, so that the eye goes down one line.
struct Lines<Rows: View>: View {
    var count: Int
    var inset: CGFloat
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: rows) { all in
                ForEach(Array(all.enumerated()), id: \.element.id) { place, row in
                    row.frame(maxWidth: .infinity, alignment: .top).overlay(alignment: .top) { if place > 0 { Between(inset: inset) } }.transition(.blurReplace)
                }
            }
        }
    }
}

/// Where else one can go from a page: in a list like any other.
struct Elsewhere<Rows: View>: View {
    var title: LocalizedStringResource
    @ViewBuilder var rows: Rows
    @Environment(\.misotoTheme) private var theme

    init(_ title: LocalizedStringResource, @ViewBuilder rows: () -> Rows) { (self.title, self.rows) = (title, rows()) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text(title))
            VStack(spacing: 0) { rows }.rows()
        }
    }
}
