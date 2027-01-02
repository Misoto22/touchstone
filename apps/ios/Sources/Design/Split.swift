import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// How a whole divides: one bar in parts, and what each part is and how many it has.
struct Split: View {
    struct Part: Identifiable {
        var name: LocalizedStringResource
        var count: Int
        var hue: Hue
        /// A weaker shade, where two parts of one colour stand side by side.
        var isPale = false
        var id: String { name.key }
    }

    var parts: [Part]
    @Environment(\.misotoTheme) private var theme
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let shown = parts.filter { $0.count > 0 }
        VStack(alignment: .leading, spacing: 12) {
            SplitBar(parts: shown)
            // In one line, each number right behind its name, and in columns only where that line has no room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { ForEach(shown) { entry($0, isSpread: false).fixedSize() } }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .leading), count: size.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 8) {
                    ForEach(shown) { entry($0, isSpread: true) }
                }
            }
        }
    }

    private func entry(_ part: Part, isSpread: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(part.hue.tint.ink.opacity(part.isPale ? 0.5 : 1)).frame(width: 8, height: 8)
            Text(part.name).foregroundStyle(theme.secondaryInk)
            if isSpread { Spacer(minLength: 4) }
            Text(part.count, format: .number).font(.app(.subheadline, .semibold).monospacedDigit()).foregroundStyle(theme.ink).contentTransition(.numericText())
        }
        .font(.app(.subheadline)).lineLimit(1).minimumScaleFactor(0.8).accessibilityElement(children: .combine)
    }
}

/// The bar alone.
struct SplitBar: View {
    var parts: [Split.Part]
    var height: CGFloat = 10

    var body: some View {
        let shown = parts.filter { $0.count > 0 }, whole = Double(max(shown.reduce(0) { $0 + $1.count }, 1))
        GeometryReader { space in
            let room = space.size.width - 2 * Double(max(shown.count - 1, 0))
            HStack(spacing: 2) {
                ForEach(shown) { part in
                    Rectangle().fill(part.hue.tint.ink.opacity(part.isPale ? 0.5 : 1)).frame(width: max(3, room * Double(part.count) / whole))
                }
            }
        }
        .frame(height: height).clipShape(.capsule)
        .uncovers(from: .leading, after: 0.1)
        .accessibilityHidden(true)
    }
}

/// A sentence that says how things stand, and the facts under it.
struct Lead: View {
    var sentence: Text
    var facts: Text?
    @Environment(\.isNamed) private var isNamed
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if isNamed { Text("\(sentence) \(facts ?? Text(verbatim: ""))").font(.app(.subheadline)).foregroundStyle(Ground.facts) } else { large }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 6) {
            sentence.font(Ground.lead).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
            facts?.font(.app(.subheadline)).foregroundStyle(Ground.facts)
        }
    }
}

extension EnvironmentValues {
    /// Whether the name of the page stands right above, so that the sentence under it is a note to it.
    @Entry var isNamed = false
}
