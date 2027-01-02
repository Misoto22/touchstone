import SwiftUI
import Synchronization

/// The app's typefaces: Figtree for Latin text, the system's for Chinese, and in the titles of pages a Chinese serif.
///
/// Each font names its Chinese typeface itself. Left to find one, iOS takes it as light as regular text whatever the
/// weight, and opens its file again for each size.
enum TypeStyle {
    case figure, largeTitle, title, lead, title2, title3, section
    case headline, body, callout, subheadline, footnote, caption, caption2

    fileprivate var isHeading: Bool { [.figure, .lead, .title2, .title3, .section, .headline].contains(self) }

    fileprivate var size: (points: CGFloat, style: Font.TextStyle, isTitle: Bool) {
        switch self {
        case .figure: (44, .largeTitle, false)
        case .largeTitle: (34, .largeTitle, true)
        case .title: (28, .title, true)
        // Whole sentences, for which the title font has not enough characters.
        case .lead: (25, .title, false)
        case .title2: (22, .title2, false)
        case .title3: (20, .title3, false)
        case .section: (18, .headline, false)
        case .headline: (17, .headline, false)
        case .body: (17, .body, false)
        case .callout: (16, .callout, false)
        case .subheadline: (15, .subheadline, false)
        case .footnote: (13, .footnote, false)
        case .caption: (12, .caption, false)
        case .caption2: (11, .caption2, false)
        }
    }
}

extension Font {
    /// A text style at the reader's text size. `RootView` is made anew when that changes.
    /// - Parameter most: How many times its size it may grow to, where a drawing has no room for more.
    static func app(_ style: TypeStyle, _ weight: Font.Weight = .regular, most: CGFloat = .infinity) -> Font {
        let (size, metrics, isTitle) = style.size
        let weight = style == .section ? .semibold : style.isHeading ? weight == .regular ? Ground.heading : weight : weight == .semibold ? Ground.strong : weight
        let look = Look.chosen, wanted = size.scaled(like: metrics) * look.size.share
        return AppFonts.font(size: min(wanted, size * most), isTitle: isTitle, weight: weight, face: look.face)
    }
}

extension Font {
    /// Code and commands, as large as the text around them.
    static func code(_ style: TypeStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(size: codeSize(style), weight: weight, design: .monospaced)
    }

    /// As wide as a letter of it is at most.
    static func codeWidth(_ style: TypeStyle) -> CGFloat { codeSize(style) * 0.625 }

    private static func codeSize(_ style: TypeStyle) -> CGFloat {
        let (size, metrics, _) = style.size
        return size.scaled(like: metrics) * Look.chosen.size.share
    }
}

private enum AppFonts {
    private struct Key: Hashable { var size: CGFloat, isTitle: Bool, weight: Font.Weight, face: Look.Face }
    private static let made = Mutex<[Key: Font]>([:])
    /// "wght", as fonts number their axes.
    private static let weightAxis = 0x7767_6874

    static func font(size: CGFloat, isTitle: Bool, weight: Font.Weight, face: Look.Face) -> Font {
        let key = Key(size: size, isTitle: isTitle, weight: weight, face: face)
        return made.withLock { made in
            if let font = made[key] { return font }
            let font = key.face.design.map { Font.system(size: key.size, weight: key.isTitle ? .bold : key.weight, design: $0) } ?? Font(draw(key))
            made[key] = font
            return font
        }
    }

    private static func draw(_ key: Key) -> CTFont {
        let (axis, chinese): (Int, String) =
            switch key.weight {
            case .medium: (500, "PingFangSC-Medium")
            case .semibold: (600, "PingFangSC-Semibold")
            case .bold: (700, "PingFangSC-Semibold")
            default: (400, "PingFangSC-Regular")
            }
        var named: [CFString: Any] = [
            kCTFontNameAttribute: key.isTitle ? "TouchstoneTitle-Bold" : "Figtree-Regular",
            kCTFontCascadeListAttribute: [
                CTFontDescriptorCreateWithNameAndSize((key.isTitle ? "PingFangSC-Semibold" : chinese) as CFString, 0)
            ],
        ]
        // The title font has one weight.
        if !key.isTitle { named[kCTFontVariationAttribute] = [weightAxis: axis] }
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(named as CFDictionary), key.size, nil)
    }
}
