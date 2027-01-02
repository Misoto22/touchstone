import MisotoComponents
import MisotoTheme
import SwiftUI

/// Things that follow each other on one line: the stages of a change, or the way from a machine to an address. Each says what it is,
/// how it stands and a little more, always at the same height.
struct Stations: View {
    enum Mark { case symbol(String), tech(String, symbol: String), machine(Machine), project(String) }

    struct Stop: Identifiable {
        var id: Int
        var mark: Mark
        var name: Text
        /// How it stands.
        var words: Text
        var hue = Hue.gray
        /// A version, and when that was. Each on a line of its own, and nothing for an empty one.
        var notes: [String] = []
        var isThere = true
        /// It moves at this moment.
        var isGoing = false
        var way: Place?
    }

    var stops: [Stop]
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.margin) { ForEach(stops) { stop in linked(stop) { HStack(alignment: .top, spacing: Space.gap) { mark(stop); words(stop) } } } }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(stops) { stop in
                        linked(stop) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    mark(stop)
                                    if let next = stops.first(where: { $0.id > stop.id }) { Stretch(hue: stop.isThere && next.isThere ? next.hue : nil).padding(.trailing, 6) }
                                }
                                words(stop).padding(.trailing, Space.gap)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func linked(_ stop: Stop, @ViewBuilder _ label: () -> some View) -> some View {
        let label = label().frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).accessibilityElement(children: .combine)
        if let way = stop.way { NavigationLink(value: way) { label }.buttonStyle(Pressable()) } else { label }
    }

    private func mark(_ stop: Stop) -> some View {
        Group {
            switch stop.mark {
            case .symbol(let symbol):
                let shape = RoundedRectangle(cornerRadius: Space.icon * 0.31, style: .continuous)
                Image(systemName: symbol).font(.system(size: Space.icon * 0.44, weight: .medium)).foregroundStyle(stop.isThere ? stop.hue.tint.ink : theme.colors.tertiaryInk).frame(width: Space.icon, height: Space.icon)
                    .background(stop.isThere ? stop.hue.tint.soft : .clear, in: shape)
                    .overlay { if !stop.isThere { shape.strokeBorder(theme.colors.tertiaryInk.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) } }
            case .tech(let name, let symbol):
                let tech = Tech(name), ink = tech?.ink ?? theme.ink
                Group { if let tech { TechMark(tech: tech, size: Space.icon * 0.54) } else { Image(systemName: symbol).font(.system(size: Space.icon * 0.44, weight: .medium)) } }
                    .frame(width: Space.icon, height: Space.icon).background(ink.opacity(0.1), in: .rect(cornerRadius: Space.icon * 0.31, style: .continuous))
            case .machine(let machine): MachineIcon(machine: machine)
            case .project(let name): TalkTile(name: name)
            }
        }
        .symbolEffect(.pulse, options: .repeat(.continuous), isActive: stop.isGoing)
        .accessibilityHidden(true)
    }

    private func words(_ stop: Stop) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            stop.name.font(.app(.subheadline, .semibold)).foregroundStyle(stop.isThere ? theme.ink : theme.secondaryInk).truncationMode(.middle)
            stop.words.font(.app(.footnote, .medium)).foregroundStyle(stop.hue == .gray ? theme.secondaryInk : stop.hue.words).contentTransition(.opacity)
            ForEach(stop.notes.filter { !$0.isEmpty }, id: \.self) { Text(verbatim: $0).font(.app(.caption).monospacedDigit()).foregroundStyle(theme.secondaryInk) }
        }
        .lineLimit(size.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.85)
    }
}

/// From one to the next. Broken where the way ends.
private struct Stretch: View {
    /// Nil where the next one is not there, or nobody knows.
    var hue: Hue?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Line().stroke(hue.map { $0 == .gray ? theme.colors.tertiaryInk : $0.tint.ink } ?? theme.colors.tertiaryInk, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: hue == nil || hue == .gray ? [1, 6] : []))
            .opacity(0.6).frame(height: 2).frame(maxWidth: .infinity).accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path { Path { $0.move(to: .init(x: 1, y: rect.midY)); $0.addLine(to: .init(x: rect.maxX - 1, y: rect.midY)) } }
    }
}
