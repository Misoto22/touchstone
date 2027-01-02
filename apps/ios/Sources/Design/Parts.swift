import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension View {
    /// The sheet that content lies on.
    func card() -> some View { modifier(Card()) }

    /// Rises into place when it first shows, one after another.
    func arrivesInTurn(_ order: Int = 0) -> some View { modifier(Arrival(order: order)) }
}

/// A button that is a card answers in the shape of one.
struct IsCard: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct Card: ViewModifier {
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
        content.frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.colors.surface, in: shape).background(Ground.veil, in: shape).clipShape(shape).rim(shape).preference(key: IsCard.self, value: true)
    }
}

private struct Arrival: ViewModifier {
    var order: Int
    @ReduceMotion private var reduceMotion
    @State private var isThere = false

    func body(content: Content) -> some View {
        content.arrives(order, visible: isThere || reduceMotion).onAppear { isThere = true }
    }
}

/// Between two rows of a card: from where their words begin to where their figures end.
struct Between: View {
    /// From the start of a row to its words.
    var inset: CGFloat = 0
    @Environment(\.hasLines) private var hasLines
    @Environment(\.misotoTheme) private var theme

    var body: some View { if hasLines { Rectangle().fill(theme.hairline).frame(height: 1).padding(.leading, Space.margin + inset).padding(.trailing, Space.margin) } }
}

extension EnvironmentValues {
    /// Whether rows are told apart by a line. Without one they are by the room between them, and by the ground of the one that is pointed at.
    @Entry var hasLines = true
}

/// A heading and the card of rows under it, with a line between them that starts where their words do.
struct RowSection<Rows: View>: View {
    var title: Text
    var note: Text?
    /// How far in the lines start.
    var inset: CGFloat = Space.words
    @ViewBuilder var rows: Rows
    @Environment(\.isSheet) private var isSheet

    init(_ title: LocalizedStringResource, note: Text? = nil, inset: CGFloat = Space.words, @ViewBuilder rows: () -> Rows) {
        (self.title, self.note, self.inset, self.rows) = (Text(title), note, inset, rows())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isSheet ? 8 : Space.title) {
            SectionTitle(title: title, note: note)
            Group(subviews: rows) { all in Lines(count: all.count, inset: inset) { ForEach(all) { $0 } } }.rows()
        }
    }
}

struct SectionTitle: View {
    var title: Text
    var note: Text?
    /// A sheet has a title of its own, and those in it are less.
    @Environment(\.isSheet) private var isSheet
    @Environment(\.hasStrongTitles) private var isStrong
    @Environment(\.misotoTheme) private var theme

    private var isQuiet: Bool { isSheet || Ground.hasQuietTitles }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            title.font(isStrong ? .system(size: 14, weight: .semibold) : isQuiet ? .app(.footnote, .medium) : .app(.section)).foregroundStyle(isQuiet && !isStrong ? theme.secondaryInk : theme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            note?.font(.app(.footnote).monospacedDigit()).foregroundStyle(theme.secondaryInk).contentTransition(.numericText())
        }
    }
}

/// A row: its mark, what it is, how it stands, and a figure at the end, on one line with the title.
struct Row<Mark: View, Detail: View, End: View, Under: View>: View {
    /// Where a tap on it goes.
    enum Way {
        case nowhere, on
        /// Nowhere, though others of its list lead on: what it says at the end stands under theirs.
        case still
    }

    var title: Text
    var way = Way.nowhere
    /// Of its title, at most.
    var lines = 1
    /// As tall as an icon, or as a line that has none.
    var minHeight: CGFloat = Ground.row
    /// What stands at the end is to be touched, and so at the middle.
    var endsInControl = false
    @ViewBuilder var mark: Mark
    @ViewBuilder var detail: Detail
    @ViewBuilder var end: End
    @ViewBuilder var under: Under
    @Environment(\.misotoTheme) private var theme
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(alignment: .top, spacing: Space.gap) {
            mark.frame(minHeight: minHeight)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: endsInControl || Ground.endsAtMiddle ? .center : .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        title.font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(size.isAccessibilitySize ? nil : lines).multilineTextAlignment(.leading)
                        detail.font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    end.font(.app(.callout, .semibold).monospacedDigit()).foregroundStyle(theme.ink)
                    if way != .nowhere { Chevron().opacity(way == .on ? 1 : 0) }
                }
                .frame(minHeight: minHeight)
                under
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Ground.above)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Marks without words at the end of a row: their middle on that of the title. By themselves each would stand on its lower edge, one
    /// higher than the other, and make its row taller.
    func besideTitle() -> some View { alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5.5 } }
}

/// How far something is, at the end of a row: the figure on the title's line and a short bar on that of the detail, so that
/// the row is no taller than the one beside it.
struct EndShare: View {
    var share: Double
    var hue = Hue.blue

    var body: some View {
        VStack(alignment: .trailing, spacing: 9) {
            Text(share, format: .percent.precision(.fractionLength(0))).contentTransition(.numericText(value: share))
            ShareBar(share: share, hue: hue).frame(width: 64)
        }
    }
}

/// What is used up of something that runs out, at the end of a row: a ring, as everywhere for an allowance.
struct EndUse: View {
    var share: Double

    var body: some View {
        HStack(spacing: 8) {
            Text(share, format: .percent.precision(.fractionLength(0))).contentTransition(.numericText(value: share))
            UsageRing(share: share)
        }
    }
}

/// How something stands, where its words say what it is.
struct Dot: View {
    var hue: Hue
    /// From the line's start to its words, for the lines between rows.
    static let inset: CGFloat = 20

    var body: some View {
        // As tall as the title beside it, so that it stands at its middle.
        Text(verbatim: " ").font(.app(.callout, .semibold)).frame(width: 8)
            .overlay { Circle().fill(hue.tint.ink).frame(width: 8, height: 8) }
            .accessibilityHidden(true)
    }
}

struct Chevron: View {
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Image(systemName: "chevron.right").font(.app(.caption, .semibold)).foregroundStyle(theme.colors.tertiaryInk.opacity(0.7))
            // Its tip ends where figures and buttons over it do.
            .frame(width: 12, alignment: .trailing).accessibilityHidden(true)
    }
}

struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.pressFeedback(isPressed: configuration.isPressed).answersPointer() }
}

/// The icon of a project: the one its owner chose, that of the first of its repositories that has one, or else a letter.
struct ProjectTile: View {
    var name: String
    var repositories: [String]
    var size: CGFloat = Space.icon
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var scale
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            if let icon = app.icons.icon(of: name, in: repositories) {
                // White, as the system puts behind an icon that is clear in places.
                Image(decorative: icon, scale: scale).resizable().interpolation(.high).scaledToFill().background(.white)
                    .transition(.opacity)
            } else {
                Letter(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: 1 / scale) }
        .accessibilityHidden(true)
        .onChange(of: repositories, initial: true) {
            if let client = app.client { app.icons.want(repositories, from: client) }
        }
    }
}

extension ProjectTile {
    init(_ project: Project, size: CGFloat = Space.icon) {
        self.init(name: project.name, repositories: project.repositories.map(\.repository), size: size)
    }

    init(_ repository: Repository, size: CGFloat = Space.icon) { self.init(name: repository.name, repositories: [repository.repository], size: size) }
}

/// For a project without an icon: its first letter, always on the same colour.
private struct Letter: View {
    var name: String
    var size: CGFloat

    var body: some View {
        // Swift's own hash is another with each launch.
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        Text(verbatim: String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(Self.colours[sum % Self.colours.count]).gradient)
    }

    private static let colours = [
        0xB4622A, 0x2F7FD0, 0x2A9474, 0x7E62C4, 0xC2484F, 0x4A7A3A, 0x3F4C9C, 0xA8821C, 0x1F8799, 0x95497F,
    ].map { ColorPair(light: UInt32($0), dark: UInt32($0)) }
}

/// What came of something, in words and a small mark.
struct Sign: View {
    var words: Text
    var symbol: String
    var hue: Hue

    nonisolated init(_ words: Text, _ symbol: String, _ hue: Hue) { (self.words, self.symbol, self.hue) = (words, symbol, hue) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
            words.lineLimit(1)
        }
        .foregroundStyle(hue.words)
    }
}

/// Figures side by side, plain: the numbers speak, not boxes round them.
struct Figures: View {
    var items: [(value: String, label: LocalizedStringResource)]
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { place, item in
                if place > 0 { theme.hairline.frame(width: 1, height: 30).padding(.trailing, 12) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.value).font(.app(.title3)).foregroundStyle(theme.ink).contentTransition(.numericText())
                    Text(item.label).font(.app(.caption)).foregroundStyle(theme.secondaryInk)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension View {
    /// One line, and as many as it takes for a reader who needs large words.
    func oneLine() -> some View { modifier(OneLine()) }
}

private struct OneLine: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View { content.lineLimit(size.isAccessibilitySize ? nil : 1) }
}

extension AppModel {
    /// The tile of a project for a menu, which takes nothing but a picture.
    func picture(of project: String) -> Image {
        let side = 22.0, icon = icons.icon(of: project, in: self.project(project)?.repositories.map(\.repository) ?? [])
        let drawn = ImageRenderer(content: Group {
            if let icon { Image(decorative: icon, scale: 1).resizable().interpolation(.high).scaledToFill().background(.white) } else { Letter(name: project, size: side) }
        }
        .frame(width: side, height: side).clipShape(.rect(cornerRadius: side * 0.27, style: .continuous)))
        drawn.scale = 3
        return drawn.cgImage.map(Image.init(menu:)) ?? Image(systemName: "folder")
    }
}
