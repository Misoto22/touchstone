import MisotoMotion
import MisotoTheme
import SwiftUI

struct MapTile: Identifiable {
    var id: String
    var title: Text
    var detail: Text
    var amount: Double
    /// What nobody has: only its edge is drawn.
    var isFree = false
}

/// A whole in tiles, each as large as its part: who takes most is seen before a figure is read.
struct TileMap<Mark: View>: View {
    /// The largest first, and what is left at the end.
    var tiles: [MapTile]
    var height: CGFloat = 196
    @ViewBuilder var mark: (MapTile) -> Mark
    @ReduceMotion private var reduceMotion

    var body: some View {
        let most = tiles.filter { !$0.isFree }.map(\.amount).max() ?? 1
        GeometryReader { room in
            let places = Tiling.places(for: tiles.map(\.amount), in: room.size)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                    let place = places[index]
                    Face(tile: tile, size: place.size, strength: most > 0 ? tile.amount / most : 0) { mark(tile) }
                        .frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
                }
            }
            .animation(reduceMotion ? nil : Moves.news, value: tiles.map(\.amount))
        }
        .frame(height: height)
    }

    private struct Face<Sign: View>: View {
        var tile: MapTile
        var size: CGSize
        var strength: Double
        @ViewBuilder var sign: Sign
        @Environment(\.misotoTheme) private var theme

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            ZStack(alignment: .topLeading) {
                if tile.isFree { shape.strokeBorder(theme.hairline, lineWidth: 1) } else { shape.fill(Series.colours[2].opacity(0.14 + 0.3 * strength)) }
                // All of it or less of it, and never cut in the middle: what has no room is said when it is pointed at.
                if size.height >= 30 {
                    ViewThatFits(in: .horizontal) {
                        words(hasSign: true, hasTitle: true)
                        words(hasSign: false, hasTitle: true)
                        words(hasSign: true, hasTitle: false)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .clipShape(shape).help(Text("\(tile.title), \(tile.detail)"))
            .accessibilityElement(children: .ignore).accessibilityLabel(tile.title).accessibilityValue(tile.detail)
        }

        private func words(hasSign: Bool, hasTitle: Bool) -> some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if hasSign { sign }
                    if hasTitle { tile.title.font(.app(.footnote, .semibold)).foregroundStyle(tile.isFree ? theme.secondaryInk : theme.ink) }
                }
                if hasTitle, size.height >= 48 { tile.detail.font(.app(.caption).monospacedDigit()).foregroundStyle(tile.isFree ? theme.secondaryInk : theme.ink.opacity(0.75)).contentTransition(.numericText()) }
            }
            .lineLimit(1).fixedSize()
        }
    }
}

/// Where tiles lie so that each is as near to a square as the others let it.
enum Tiling {
    static func places(for amounts: [Double], in size: CGSize, gap: CGFloat = 2) -> [CGRect] {
        let whole = amounts.reduce(0) { $0 + max($1, 0) }
        guard whole > 0, size.width > 0, size.height > 0 else { return amounts.map { _ in .zero } }
        let areas = amounts.map { max($0, 0) / whole * size.width * size.height }
        var rest = CGRect(origin: .zero, size: size), found: [CGRect] = [], first = 0
        while first < areas.count {
            let side = min(rest.width, rest.height)
            var last = first + 1
            while last < areas.count, worst(areas[first...last], side: side) <= worst(areas[first..<last], side: side) { last += 1 }
            let row = areas[first..<last], sum = row.reduce(0, +), depth = side > 0 ? sum / side : 0
            let liesDown = rest.width < rest.height
            var along: CGFloat = 0
            for area in row {
                let length = sum > 0 ? area / sum * side : 0
                found.append(liesDown ? CGRect(x: rest.minX + along, y: rest.minY, width: length, height: depth) : CGRect(x: rest.minX, y: rest.minY + along, width: depth, height: length))
                along += length
            }
            rest = liesDown ? CGRect(x: rest.minX, y: rest.minY + depth, width: rest.width, height: max(rest.height - depth, 0)) : CGRect(x: rest.minX + depth, y: rest.minY, width: max(rest.width - depth, 0), height: rest.height)
            first = last
        }
        // The gap lies between tiles, and never at the edge of the whole.
        return found.map { place in
            CGRect(
                x: place.minX, y: place.minY, width: max(place.width - (place.maxX < size.width - 0.5 ? gap : 0), 0), height: max(place.height - (place.maxY < size.height - 0.5 ? gap : 0), 0))
        }
    }

    /// How far the longest of them is from a square.
    private static func worst(_ row: ArraySlice<Double>, side: CGFloat) -> Double {
        let sum = row.reduce(0, +), least = row.min() ?? 0, most = row.max() ?? 0
        guard sum > 0, least > 0 else { return .infinity }
        return max(side * side * most / (sum * sum), sum * sum / (side * side * least))
    }
}
