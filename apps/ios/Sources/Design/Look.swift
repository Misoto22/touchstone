import MisotoComponents
import MisotoTheme
import SwiftUI

extension Theme {
    /// The accent is the violet of the app's mark, and is set in the asset catalogue,
    /// where the system reads it too.
    static let touchstone = Theme(
        colors: Theme.Colors(
            paper: Ground.paper, surface: Ground.surface,
            ink: Color(ColorPair(light: 0x201F1D, dark: 0xE6E4E2)),
            secondaryInk: Color(ColorPair(light: 0x5C5B57, dark: 0xA9A7A3)),
            tertiaryInk: Color(ColorPair(light: 0x73716E, dark: 0x94928E)),
            hairline: Color(ColorPair(light: RGBA(hex: 0x201F1D, alpha: 0.09), dark: RGBA(hex: 0xE6E4E2, alpha: 0.09))),
            accent: Ground.accent,
            onAccent: Color(ColorPair(light: 0xFFFFFF, dark: 0x1A1918)),
            success: Color(ColorPair(light: 0x1F6B41, dark: 0x88D1A2)),
            warning: Color(ColorPair(light: 0x875814, dark: 0xE6BD77)),
            error: Color(ColorPair(light: 0xB33832, dark: 0xF2988E))),
        radii: Theme.Radii(card: Ground.radius))
}

/// Colour says how something stands, and nothing else: blue goes on, amber waits for the reader, green is well, and red
/// went wrong.
enum Hue: CaseIterable {
    case blue, amber, green, red, gray

    /// To draw with.
    var tint: WorkTint {
        switch self {
        case .blue: Self.blueTint
        case .amber: Self.amberTint
        case .green: Self.greenTint
        case .red: Self.redTint
        case .gray: Self.grayTint
        }
    }

    /// For words, which need more contrast than a bar.
    var words: Color {
        switch self {
        case .blue: Self.blueWords
        case .amber: Self.amberWords
        case .green: Self.greenWords
        case .red: Self.redWords
        case .gray: Self.grayWords
        }
    }

    private static func tint(_ ink: ColorPair, _ soft: ColorPair) -> WorkTint { WorkTint(ink: Color(ink), soft: Color(soft)) }
    private static let blueTint = tint(Ground.going.0, Ground.going.1)
    private static let amberTint = tint(ColorPair(light: 0xC98412, dark: 0xC48A2C), ColorPair(light: 0xFBECD0, dark: 0x59431C))
    private static let greenTint = tint(ColorPair(light: 0x2A9474, dark: 0x35A283), ColorPair(light: 0xD9F0E8, dark: 0x225244))
    private static let redTint = tint(ColorPair(light: 0xCF4A42, dark: 0xE0746B), ColorPair(light: 0xFFE4E0, dark: 0x532C29))
    private static let grayTint = tint(ColorPair(light: 0x8A8783, dark: 0x94928E), ColorPair(light: 0xECEAE8, dark: 0x3A3936))
    private static let blueWords = Color(ColorPair(light: 0x1F6CB0, dark: 0x8EBFF3))
    private static let amberWords = Color(ColorPair(light: 0x875814, dark: 0xE6BD77))
    private static let greenWords = Color(ColorPair(light: 0x1F6B41, dark: 0x88D1A2))
    private static let redWords = Color(ColorPair(light: 0xB33832, dark: 0xF2988E))
    private static let grayWords = Color(ColorPair(light: 0x65635F, dark: 0xB0AEAA))
}

/// Colour that tells one thing in a chart from the others, always in this order. Each differs from its neighbours for
/// readers who see fewer colours, too. None is violet: that is what can be touched.
enum Series {
    static let colours = [
        (0xD0653B, 0xDB7A55), (0x17907B, 0x2FA48D), (0x3E74D6, 0x5B8DEB), (0xC2568F, 0xCC6BA3), (0xB3830F, 0xB88420),
    ].map { Color(ColorPair(light: UInt32($0.0), dark: UInt32($0.1))) }
    /// What is left over when the colours run out.
    static let rest = Hue.gray.tint.ink
}

enum Space {
    /// From the edge of the screen, and again inside a card. All that stands on a page begins and ends on one of these two.
    static let margin: CGFloat = 16
    /// Between sections.
    static let section = Ground.section
    /// Between cards that belong together, and between an icon and its words.
    static let gap: CGFloat = 12
    /// From the edge to what one writes in: on a table in line with what is said, on a phone a little wider.
    static let field: CGFloat = Ground.isTable ? margin : gap
    /// Between a section's title and what it holds.
    static let title = Ground.title
    /// The icon at the start of a row.
    static let icon = Ground.icon
    /// From the start of a row to its words.
    static let words: CGFloat = icon + gap
}

extension WorkTimelineStyle {
    static var touchstone: WorkTimelineStyle {
        var style = WorkTimelineStyle(.touchstone)
        style.heading = .app(.footnote, .semibold, most: 1.25)
        style.headingDetail = .app(.footnote, most: 1.25)
        style.title = .app(.subheadline, .semibold, most: 1.25)
        style.note = .app(.caption, most: 1.25).monospacedDigit()
        style.clock = .app(.caption, most: 1.25).monospacedDigit()
        style.clockNow = .app(.caption, .semibold, most: 1.25).monospacedDigit()
        return style
    }
}
