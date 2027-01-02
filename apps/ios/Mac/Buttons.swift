import AppKit
import MisotoTheme
import SwiftUI

/// The one button of a page that matters most: dark on a light page and light on a dark one, as in a printed thing.
struct Prominent: ButtonStyle {
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let ground = configuration.role == .destructive ? Hue.red.tint.ink : Color(ColorPair(light: 0x1F2226, dark: 0xF1EEE8))
        Plate(configuration: configuration, ink: configuration.role == .destructive ? .white : Color(ColorPair(light: 0xFFFFFF, dark: 0x16181B)), ground: ground, over: ground.opacity(0.84), line: .clear)
    }
}

/// Any other button that stands by itself: a thin line around its words.
struct Quiet: ButtonStyle {
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let colour = configuration.role == .destructive ? Hue.red.words : theme.ink
        Plate(configuration: configuration, ink: colour.opacity(0.86), ground: .clear, over: colour.opacity(0.08), line: colour.opacity(0.16))
    }
}

private struct Plate: View {
    var configuration: ButtonStyleConfiguration
    var ink: Color, ground: Color, over: Color, line: Color
    @Environment(\.isEnabled) private var isEnabled
    @State private var isOver = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Ground.corner, style: .continuous)
        configuration.label.font(.system(size: 13, weight: .medium)).imageScale(.small).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, 11).frame(minWidth: 30, minHeight: 30)
            .background(isOver && isEnabled ? over : ground, in: shape).overlay { shape.strokeBorder(line, lineWidth: 0.75) }
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.35).contentShape(shape)
            .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver).givesWay(to: configuration.isPressed && isEnabled)
    }
}

/// A sign in the bar of the window, as light as the words beside it.
struct BarSign: ButtonStyle {
    var size: CGFloat = 15
    var width: CGFloat = 30
    @Environment(\.misotoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isOver = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly).font(.system(size: size, weight: size < 15 ? .medium : .light)).foregroundStyle(theme.ink.opacity(isOver ? 1 : 0.74))
            .frame(width: width, height: 30).background(theme.ink.opacity(isOver && isEnabled ? 0.08 : 0), in: .rect(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? configuration.isPressed ? 0.6 : 1 : 0.35).contentShape(.rect)
            .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver).givesWay(to: configuration.isPressed && isEnabled, by: 0.9)
    }
}

extension ButtonStyle where Self == Prominent { static var prominent: Prominent { Prominent() } }
extension ButtonStyle where Self == Quiet { static var quiet: Quiet { Quiet() } }

/// Where the page is, in place of the round button of macOS: what stands before its name leads back.
struct ReturnsPlainly: ViewModifier {
    var place: Place?
    @State private var name = PageName()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.way) private var way

    func body(content: Content) -> some View {
        if way.pane != nil { content.modifier(SaysItsBar(place: place, leave: dismiss)) } else { inWindow(content) }
    }

    private func inWindow(_ content: Content) -> some View {
        content.environment(\.pageName, name).modifier(NamesWindow(place: place, name: name)).navigationBarBackButtonHidden().toolbar(removing: .title).toolbar {
            ToolbarItem(placement: .navigation) {
                BarTitle(place: place, name: name).goesBack { dismiss() }
            }
            .sharedBackgroundVisibility(.hidden)
            // Keeps what the name begins apart from the buttons at the end.
            SwiftUI::ToolbarSpacer(.flexible)
        }
    }
}

extension View {
    /// The key for the way back. It has no button: the names before that of the page lead there.
    func goesBack(_ leave: @escaping () -> Void) -> some View {
        background { Button("Back") { leave() }.buttonStyle(.plain).pressed(by: .back).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

/// Where the page is, in the bar of its window.
struct BarTitle: View {
    var place: Place?
    var name: PageName
    var body: some View { Crumbs(place: place, name: name.words).frame(maxWidth: 560, alignment: .leading).fixedSize(horizontal: true, vertical: false).padding(.leading, 6) }
}
