import MisotoTheme
import SwiftUI

/// Where there is nothing to show yet: a sign instead of an empty page, why, and what to do.
struct EmptyScene<Name: View, Words: View, Actions: View>: View {
    @ViewBuilder var name: Name
    @ViewBuilder var words: Words
    @ViewBuilder var actions: Actions
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            name.labelStyle(OnPaper())
            words.font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            actions.padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360).frame(maxWidth: .infinity).padding(.vertical, 20)
    }
}

extension EmptyScene where Actions == EmptyView {
    init(@ViewBuilder name: () -> Name, @ViewBuilder words: () -> Words) { self.init(name: name, words: words) {} }
}

extension EmptyScene where Name == Label<Text, Image>, Words == Text?, Actions == EmptyView {
    init(_ title: LocalizedStringResource, systemImage: String, description: Text? = nil) {
        self.init { Label { Text(title) } icon: { Image(systemName: systemImage) } } words: { description } actions: {}
    }
}

/// The symbol alone, in a field of points that fades away from it.
private struct OnPaper: LabelStyle {
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.system(size: 24, weight: .regular)).foregroundStyle(theme.ink)
                .frame(width: 60, height: 60).background(theme.paper, in: .circle).overlay { Circle().strokeBorder(theme.hairline) }
                .frame(maxWidth: 280).frame(height: 128).background { field }
                .accessibilityHidden(true)
            configuration.title.font(.app(.headline)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
        }
    }

    private var field: some View {
        Canvas { context, size in
            let step: CGFloat = 14, dot: CGFloat = 2, middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let across = Int(size.width / 2 / step), down = Int(size.height / 2 / step)
            for column in -across...across {
                for row in -down...down {
                    let at = CGPoint(x: middle.x + CGFloat(column) * step, y: middle.y + CGFloat(row) * step)
                    let far = hypot((at.x - middle.x) / (size.width / 2), (at.y - middle.y) / (size.height / 2))
                    guard far < 1 else { continue }
                    context.fill(Path(ellipseIn: CGRect(x: at.x - dot / 2, y: at.y - dot / 2, width: dot, height: dot)), with: .color(theme.secondaryInk.opacity(0.4 * (1 - far))))
                }
            }
        }
    }
}
