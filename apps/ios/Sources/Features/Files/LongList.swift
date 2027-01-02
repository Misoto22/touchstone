import SwiftUI

/// Lines that are all as tall, of which only those in sight exist. Fifty thousand of them scroll like fifty.
struct LongList<Head: View, Line: View>: View {
    var count: Int
    var height: CGFloat
    /// Nil: as wide as there is room.
    var width: CGFloat?
    /// Stays over the lines, and goes sideways with them.
    @ViewBuilder var head: Head
    @ViewBuilder var line: (Int) -> Line
    @State private var sight = LongSight()

    var body: some View {
        GeometryReader { room in
            ScrollView(width == nil ? .vertical : [.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section { LinesInSight(sight: sight, count: count, height: height, line: line).frame(height: CGFloat(count) * height, alignment: .top) } header: { head }
                }
                .frame(width: width.map { max($0, room.size.width) }, alignment: .leading).frame(minWidth: width == nil ? 0 : room.size.width, minHeight: room.size.height, alignment: .topLeading)
            }
            .onScrollGeometryChange(for: Range<Int>.self) { place in
                let first = Int(max(place.visibleRect.minY, 0) / height) / LongSight.step - 2
                return max(first, 0)..<max(first, 0) + Int(place.containerSize.height / height) / LongSight.step + 6
            } action: { _, seen in sight.steps = seen }
        }
    }
}

/// Which lines are in sight, by steps of some. Only what shows them asks, so that the list itself stays as it is while it scrolls.
@MainActor @Observable
private final class LongSight {
    var steps = 0..<12
    nonisolated static let step = 4
}

private struct LinesInSight<Line: View>: View {
    var sight: LongSight
    var count: Int
    var height: CGFloat
    @ViewBuilder var line: (Int) -> Line

    var body: some View {
        let last = (count + LongSight.step - 1) / LongSight.step, steps = sight.steps.clamped(to: 0..<last)
        ZStack(alignment: .topLeading) {
            ForEach(steps, id: \.self) { step in
                let first = step * LongSight.step
                VStack(alignment: .leading, spacing: 0) { ForEach(first..<min(first + LongSight.step, count), id: \.self) { line($0).frame(height: height) } }
                    .offset(y: CGFloat(first) * height)
            }
        }
    }
}
