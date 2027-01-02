import MisotoComponents
import MisotoTheme
import SwiftUI

/// Small cards beside each other, each a way to a page with how it stands there.
struct SmallTiles<Tiles: View>: View {
    @ViewBuilder var tiles: Tiles
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group(subviews: tiles) { all in
            // As many beside each other as fill the line.
            let across = size.isAccessibilitySize ? 1 : Ground.across > 2 ? (all.count == 4 || all.count < 3 ? max(all.count, 2) : 3) : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.gap, alignment: .top), count: across), spacing: Space.gap) { all }
        }
    }
}

struct SmallTile<Mark: View>: View {
    var title: Text
    /// Nil while it is on its way.
    var detail: Text?
    var hue = Hue.gray
    var way: Place
    @ViewBuilder var mark: Mark
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        NavigationLink(value: way) {
            HStack(spacing: 10) {
                mark
                VStack(alignment: .leading, spacing: 1) {
                    title.font(.app(.subheadline, .semibold)).foregroundStyle(theme.ink)
                    Awaited(detail, width: 72).font(.app(.footnote)).foregroundStyle(hue == .gray ? theme.secondaryInk : hue.words).contentTransition(.opacity)
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(Space.gap).card().contentShape(.rect).accessibilityElement(children: .combine)
        }
        .buttonStyle(Pressable())
    }
}
