import MisotoMotion
import MisotoTheme
import SwiftUI

// Menus of our own, under the names that SwiftUI has for those of macOS, so that the pages need not know where they are.

/// A button with a list under it. Inside of another menu it is a line that opens in its place.
struct Menu<Face: View, Items: View>: View {
    @ViewBuilder var items: Items
    @ViewBuilder var face: Face
    @State private var anchor = MenuAnchor()
    @State private var isOpen = false
    @Environment(\.menu) private var menu
    @Environment(\.menuHasButtonStyle) private var hasButtonStyle

    init(@ViewBuilder content: () -> Items, @ViewBuilder label: () -> Face) { (items, face) = (content(), label()) }

    var body: some View {
        if menu == nil {
            let button = Button { anchor.toggle() } label: { face }.background { MenuAnchorPoint(anchor: anchor, items: items) }
            if hasButtonStyle { button } else { button.buttonStyle(.plain) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                MenuLine(opens: isOpen, closes: false) { withAnimation(Motion.unlessReduced(Moves.room)) { isOpen.toggle() } } label: { face }
                if isOpen { VStack(alignment: .leading, spacing: 0) { items.menuWords() }.padding(.leading, 26).transition(.opacity) }
            }
        }
    }
}

extension Menu where Face == Label<Text, Image> {
    init(_ title: LocalizedStringResource, systemImage: String, @ViewBuilder content: () -> Items) {
        self.init(content: content) { Label { Text(title) } icon: { Image(systemName: systemImage) } }
    }
}

/// One of several. In a menu each is a line, and the chosen one has a tick.
struct Picker<Name: View, Value: Hashable, Options: View>: View {
    @Binding var selection: Value
    @ViewBuilder var options: Options
    @ViewBuilder var name: Name
    /// Only what is chosen is shown until somebody asks for the others.
    private var isFolded = false
    @State private var isOpen = false
    @Environment(\.menu) private var menu
    @Environment(\.labelsVisibility) private var labels

    init(selection: Binding<Value>, @ViewBuilder content: () -> Options, @ViewBuilder label: () -> Name) { (_selection, options, name) = (selection, content(), label()) }

    func pickerStyle(_: MenuPickerStyle) -> Self {
        var folded = self
        folded.isFolded = true
        return folded
    }

    var body: some View {
        if menu == nil { SwiftUI.Picker(selection: $selection) { options } label: { name } } else {
            if isFolded { folded } else {
                Section { Group(subviews: options) { all in ForEach(all) { line($0) } } } header: { if labels != .hidden { name } }
            }
        }
    }

    /// One line, with what it is for and what is chosen, and the others below it when somebody asks.
    private var folded: some View {
        Group(subviews: options) { all in
            MenuLine(opens: isOpen, closes: false) { withAnimation(Motion.unlessReduced(Moves.room)) { isOpen.toggle() } } label: {
                HStack(spacing: 20) {
                    name
                    Spacer(minLength: 0)
                    if let chosen = all.first(where: isChosen) { chosen.labelStyle(.titleOnly).opacity(0.55) }
                }
            }
            if isOpen { ForEach(all) { line($0).padding(.leading, 12) }.transition(.opacity) }
        }
    }

    private func isChosen(_ one: Subview) -> Bool { one.containerValues.tag(for: Value.self) == selection }

    private func line(_ one: Subview) -> some View {
        MenuLine(isOn: isChosen(one)) { if let value = one.containerValues.tag(for: Value.self) { selection = value } } label: { one }
    }
}

extension Picker where Name == Text {
    init(_ title: LocalizedStringResource, selection: Binding<Value>, @ViewBuilder content: () -> Options) { self.init(selection: selection, content: content) { Text(title) } }
}

extension View {
    /// What a right click opens: the same list, where the pointer is.
    func menuAtPointer(@ViewBuilder _ items: () -> some View) -> some View { modifier(AtPointer(items: items())) }

    /// The button that opens a menu looks like the others around it, and not only like its label.
    func menusLikeButtons() -> some View { environment(\.menuHasButtonStyle, true) }

    /// What can stand in a menu, as its lines.
    fileprivate func menuWords() -> some View { buttonStyle(MenuButton()).toggleStyle(MenuToggle()).labelStyle(MenuLabel()).labelsVisibility(.automatic) }
}

extension ToggleStyle where Self == MenuToggle { static var inMenu: MenuToggle { MenuToggle() } }

private struct AtPointer<Items: View>: ViewModifier {
    var items: Items
    @State private var anchor = MenuAnchor()

    func body(content: Content) -> some View {
        content.overlay { MenuAnchorPoint(anchor: anchor, items: items, takesRightClick: true) }.accessibilityAction(.showMenu) { anchor.toggle() }
    }
}

// MARK: what is in it

/// The whole list, as it lies in its window.
struct MenuCard<Items: View>: View {
    var model: MenuModel
    var most: CGFloat
    /// Where it comes from.
    var corner: UnitPoint
    var items: Items
    var tellsSize: (CGSize) -> Void
    @State private var height: CGFloat = 0
    @State private var isThere = false
    @Environment(\.misotoTheme) private var theme

    static var edge: CGFloat { 5 }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                Group(sections: items) { parts in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(parts) { part in
                            if part.id != parts.first?.id { MenuRule() }
                            part.header.font(.app(.caption, .medium)).foregroundStyle(theme.secondaryInk).labelStyle(.titleOnly).padding(.horizontal, 9).frame(height: 26).accessibilityAddTraits(.isHeader)
                            ForEach(part.content) { Spoken(words: $0) }.frame(minHeight: 30).padding(.horizontal, 9)
                        }
                    }
                }
                .menuWords().font(.system(size: 13)).foregroundStyle(theme.ink).lineLimit(1)
                .frame(minWidth: 180, maxWidth: 320, alignment: .leading).padding(Self.edge)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall in if isThere { withAnimation(Motion.unlessReduced(Moves.room)) { height = tall } } else { height = tall } }
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .all)
            .onChange(of: model.wanted) { if let wanted = model.wanted { reader.scrollTo(wanted) } }
        }
        .frame(height: min(max(height, 40), most)).fixedSize()
        .modifier(MenuPlate(corner: corner, isThere: $isThere, tellsSize: tellsSize)).environment(\.menu, model)
    }
}

/// More than lines, in a small panel that looks and comes as a menu does.
struct PanelCard<Content: View>: View {
    var width: CGFloat
    var most: CGFloat
    var corner: UnitPoint
    var content: Content
    var tellsSize: (CGSize) -> Void
    @State private var isThere = false

    var body: some View {
        content.environment(\.pageBar, nil).manners().misotoTheme(.touchstone).environment(\.isSheet, true).environment(\.isPanel, true)
            .modifier(AsTallAsItsContent(width: width, most: most)).modifier(MenuPlate(corner: corner, isThere: $isThere, tellsSize: tellsSize))
    }
}

/// What a menu lies on, and how it comes.
private struct MenuPlate: ViewModifier {
    var corner: UnitPoint
    @Binding var isThere: Bool
    var tellsSize: (CGSize) -> Void
    @ReduceMotion private var reduceMotion
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background(Ground.panel, in: shape).clipShape(shape).overlay { shape.strokeBorder(theme.hairline, lineWidth: 1) }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { tellsSize($0) }
            .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
            .scaleEffect(isThere || reduceMotion ? 1 : 0.94, anchor: corner).opacity(isThere ? 1 : 0)
            .onAppear { withAnimation(Moves.choice) { isThere = true } }
            .padding(MenuAir.size).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner.y == 0 ? .topLeading : .bottomLeading)
    }
}

private struct MenuRule: View {
    @Environment(\.misotoTheme) private var theme
    var body: some View { Rectangle().fill(theme.hairline).frame(height: 1).padding(.horizontal, 9).padding(.vertical, 5) }
}

/// A line that can be chosen, with the pointer or with the keys.
private struct MenuLine<Words: View>: View {
    var isOn = false
    /// Whether what is behind it is shown. Nil where there is nothing behind it.
    var opens: Bool?
    var role: ButtonRole?
    var closes = true
    var act: () -> Void
    @ViewBuilder var label: Words
    @State private var id = UUID()
    @Environment(\.menu) private var menu
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button(role: role, action: fire) {
            HStack(spacing: 8) {
                label.labelStyle(MenuLabel())
                Spacer(minLength: 16)
                if isOn { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
                if let opens { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.secondaryInk).rotationEffect(.degrees(opens ? 90 : 0)).accessibilityHidden(true) }
            }
            .foregroundStyle(role == .destructive ? Hue.red.words : theme.ink).opacity(isEnabled ? 1 : 0.35)
            .frame(height: 30).contentShape(.rect)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.ink.opacity(menu?.on == id ? 0.07 : 0)).padding(.horizontal, -9) }
        }
        .buttonStyle(Bare()).accessibilityAddTraits(isOn ? .isSelected : []).id(id).preference(key: MenuLines.self, value: [id])
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).insetBy(dx: -9, dy: 0) } action: { menu?.lines[id] = .init(frame: $0, isEnabled: isEnabled, act: fire) }
        .onChange(of: isEnabled) { menu?.lines[id]?.isEnabled = isEnabled }
        .onDisappear { menu?.lines[id] = nil }
    }

    private func fire() {
        // Gone first, so that what it opens is not under it.
        if closes { menu?.close() }
        act()
    }

    private struct Bare: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
    }
}

private struct MenuButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { MenuLine(role: configuration.role, act: configuration.trigger) { configuration.label } }
}

/// VoiceOver presses the button itself and not the line that it looks like, and the menu would stay. Here it does what the line does.
private struct Spoken<Words: View>: View {
    var words: Words
    @State private var line: UUID?
    @Environment(\.menu) private var menu

    var body: some View {
        Group { if let line { words.accessibilityAction { menu?.lines[line]?.act() } } else { words } }.onPreferenceChange(MenuLines.self) { line = $0.count == 1 ? $0[0] : nil }
    }
}

private struct MenuLines: PreferenceKey {
    static var defaultValue: [UUID] { [] }
    static func reduce(value: inout [UUID], nextValue: () -> [UUID]) { value += nextValue() }
}

struct MenuToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { MenuLine(isOn: configuration.isOn) { configuration.isOn.toggle() } label: { configuration.label } }
}

private struct MenuLabel: LabelStyle {
    @Environment(\.misotoTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 13)).foregroundStyle(.primary.opacity(0.75)).frame(width: 18, height: 18)
            configuration.title
        }
    }
}

extension EnvironmentValues {
    /// The menu that this is in.
    @Entry var menu: MenuModel?
    @Entry fileprivate(set) var menuHasButtonStyle = false
}
