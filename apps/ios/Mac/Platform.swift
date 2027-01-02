import AppKit
import MisotoTheme
import SwiftTerm
import SwiftUI

// What macOS does in its own way. `Phone/Platform.swift` has the same names for iOS, so that the pages need not know where they are.

enum Clipboard {
    @MainActor static func put(_ text: String) {
        #if DEBUG
            if Fixture.says("copy") { return }
        #endif
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor static func put(picture data: Data) {
        #if DEBUG
            if Fixture.says("copy a picture") { return }
        #endif
        guard let picture = NSImage(data: data) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([picture])
    }
}

enum SystemSettings {
    static let tailscale = URL(string: "https://tailscale.com/download/mac")!
    /// Where the language of each app is chosen.
    static var app: URL? { URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") }
    static var notifications: URL? { URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") }
}

extension ScenePhase {
    /// A window can be seen while another app is in front.
    var isInSight: Bool { self != .background }
}

extension CGFloat {
    /// A page is looked at from further away than a phone is, and with a pointer. Words are 14 and 13 points, as in other windows.
    func scaled(like _: Font.TextStyle) -> CGFloat {
        switch self {
        case ...11: 11
        case 12: 12
        case 13: 12.5
        case 15, 18: 13
        case 16, 17: 14
        case 20: 17
        case 22: 20
        case 25: 22
        case 28, 34: 24
        default: self * 0.8
        }
    }
}

extension Look {
    @MainActor
    static func colour() {
        NSApp.appearance = switch chosen.mode { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }
}

/// What pages and cards are made of: white paper, a sidebar a shade darker, and cards without an edge. Colour is for what has something to say.
enum Ground {
    static let paper = Color(ColorPair(light: 0xFFFFFF, dark: 0x1F1F1E)), side = Color(ColorPair(light: 0xFAFAF9, dark: 0x191918))
    static let surface = Color(ColorPair(light: RGBA(hex: 0x1F1E1D, alpha: 0.04), dark: RGBA(hex: 0xFFFFFF, alpha: 0.055)))
    static let veil = Color.clear
    /// What can be chosen or pressed: what it is made of, its edge and how large it is.
    static let pill = Color.clear, touch: CGFloat = 36, line: CGFloat = 1, button: CGFloat = 28, reach: CGFloat = 28, press = 0.0, corner: CGFloat = 8, ring: CGFloat = 1, composer: CGFloat = 16, panel = Color(ColorPair(light: 0xFFFFFF, dark: 0x262625))
    /// What is chosen is as dark as the words.
    static let accent = Color(ColorPair(light: 0x1F1E1D, dark: 0xF3F2EE))
    /// The corner of a card, the icon of a row, and how thick a bar is.
    static let radius: CGFloat = 12, icon: CGFloat = 32, bar: CGFloat = 4
    /// Distances between what can be seen, all of them on steps of four: from a title to what it holds, and to the next section.
    static let title: CGFloat = 12, section: CGFloat = 32
    /// A row: what is above and below it, the least that its words take, and how tall one is that has only a line of words. What stands
    /// at its end is at its middle.
    static let above: CGFloat = 8, row: CGFloat = 40, plain: CGFloat = 40, endsAtMiddle = true
    /// A sign at the start of a line, and what a card adds above and below a row that lies on it.
    static let sign: CGFloat = 32, inset: CGFloat = 8
    /// Cards side by side, and the weight of what stands out. The titles of sections are quiet.
    static let isTable = true, writesOnPage = true, turnsToFit = false, saysOnlyMore = true, namesOnPage = true, across = 4, scenes = 2, strong = Font.Weight.regular, heading = Font.Weight.medium, hasQuietTitles = true
    /// What goes on.
    static let going = (ColorPair(light: 0x2F76C4, dark: 0x6EA8E0), ColorPair(light: 0xDCE9F6, dark: 0x25394C))
    static let facts = Color(ColorPair(light: RGBA(hex: 0x1F1E1D, alpha: 0.6), dark: RGBA(hex: 0xFFFFFF, alpha: 0.6)))
    /// What this app runs on.
    static let device = "macbook"
    /// Something can be pointed at before it is pressed.
    static let hasPointer = true
    /// What stands below a device that is shown whole: its buttons and the line to write on.
    static let belowDevice: CGFloat = 176
    /// The name of a page, and the one sentence that one begins with that has its name in the bar.
    static var head: Font { .app(.title2, .semibold) }
    static var lead: Font { .app(.title2, .semibold) }
}

extension View {
    /// A card is told by its ground.
    func rim(_: RoundedRectangle) -> some View { self }

    /// The window has one place, whatever is open in it.
    func scenery(of _: AppTab) -> some View { self }

    /// The bar says the name by itself, at its beginning.
    func headed(_ name: Text, @ViewBuilder by _: () -> some View) -> some View { named(name).toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }

    /// What is scrolled is gone before it reaches the bar.
    func clearsBar() -> some View { underBar() }

    /// Glass over words that pass below it. A window is clearer than a phone, and they would be read through it.
    func floats(in shape: some Shape) -> some View { modifier(Floats(shape: shape)) }

    /// Pictures at the start of a row stand by themselves.
    func plate(_: SwiftUI.Color, _: CGFloat) -> some View { self }

    /// Something that lies over a page for a while. It is as large as its content says, which scrolls and says nothing.
    func asSheet() -> some View {
        environment(\.pageBar, nil).manners().misotoTheme(.touchstone).toolbarBackgroundVisibility(.hidden, for: .automatic).scrollEdgeEffectHidden(true, for: .all)
            .modifier(AsTallAsItsContent())
            .environment(\.isSheet, true).presentationBackground(Ground.panel)
    }

    /// The same with room for two things beside each other.
    func asWideSheet() -> some View {
        manners().misotoTheme(.touchstone).toolbarBackgroundVisibility(.hidden, for: .automatic).scrollEdgeEffectHidden(true, for: .all)
            .modifier(AsTallAsItsContent(width: 920, most: 760))
            .environment(\.isSheet, true).presentationBackground(Ground.panel)
    }

    /// A panel next to what the page is about, which stays in use.
    func beside(_ isShown: Binding<Bool>, @ViewBuilder _ panel: () -> some View) -> some View { modifier(PanelBeside(isShown: isShown.wrappedValue, panel: panel())) }

    /// On a Mac what can be put in lies over the page, so that nothing has to make room for it.
    func hinted(_: Hints, isAbove _: Bool, take _: @escaping (Hint) -> Void) -> some View { self }
    func hintedBeside(_ hints: Hints, isAbove: Bool, take: @escaping (Hint) -> Void) -> some View { modifier(HintsBeside(hints: hints, isAbove: isAbove, take: take)) }

    /// Return sends, and with Option it is a new line.
    func sendsOnReturn(_ send: @escaping () -> Void) -> some View { onSubmit(send) }

    /// Buttons, menus and fields without the frames of macOS: what is around them is drawn by the page.
    func manners() -> some View { buttonStyle(.borderless).textFieldStyle(.plain).toggleStyle(Switch()).scrollContentBackground(.hidden) }

    /// What a sheet is made of: macOS has drawn it already, where it is one.
    func sheetGround() -> some View { modifier(SheetGround()) }

    func returnsPlainly(_ place: Place?) -> some View { modifier(ReturnsPlainly(place: place)) }

    func answersPointer() -> some View { modifier(AnswersPointer()) }

    /// A picture at the head of a page goes up to the edge of the window, with nothing over it but the buttons.
    func passesUnderBar() -> some View { scrollEdgeEffectHidden(true, for: .top).navigationTitle(Text(verbatim: " ")).toolbarBackgroundVisibility(.hidden, for: .windowToolbar) }

    /// Over the whole of the window it was opened from, but for a margin.
    func fillsWindow() -> some View {
        let size = (NSApp.mainWindow ?? NSApp.windows.filter(\.isVisible).max { $0.frame.width < $1.frame.width })?.frame.size ?? CGSize(width: 1180, height: 820)
        return frame(width: max(size.width - 64, 480), height: max(size.height - 64, 420))
    }

    /// What is written at the foot of a page. What goes under it gets pale, with no line between them.
    func atFoot(@ViewBuilder _ field: () -> some View) -> some View {
        scrollEdgeEffectHidden(true, for: .bottom).safeAreaInset(edge: .bottom, spacing: 0) {
            field().frame(maxWidth: .infinity).background {
                LinearGradient(stops: [.init(color: Ground.paper.opacity(0), location: 0), .init(color: Ground.paper, location: 0.3)], startPoint: .top, endPoint: .bottom).padding(.top, -24).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
            }
        }
    }

    /// The screen does not go dark while this is there.
    func staysAwake() -> some View { modifier(StaysAwake()) }

    func grows(from _: String, in _: Namespace.ID) -> some View { self }
    func barAtFoot(isShown _: Bool) -> some View { self }
    func defersSystemGestures(on _: Edge.Set) -> some View { self }

    /// Hands a file to another app, or to another person.
    func shares(_ file: Binding<SharedFile?>) -> some View { background { SharePoint(file: file) } }
}


/// A card at the edge of the field, out of which it grows.
private struct HintsBeside: ViewModifier {
    var hints: Hints
    var isAbove: Bool
    var take: (Hint) -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: isAbove ? .top : .bottom) {
            ZStack {
                if !hints.shown.isEmpty {
                    HintList(hints: hints, take: take).floats(in: .rect(cornerRadius: Ground.composer, style: .continuous))
                        .transition(.scale(scale: 0.98, anchor: isAbove ? .bottom : .top).combined(with: .opacity).combined(with: .offset(y: isAbove ? 6 : -6)))
                }
            }
            .alignmentGuide(isAbove ? .top : .bottom) { isAbove ? $0[.bottom] + 6 : $0[.top] - 6 }
            .animation(Moves.key, value: hints.shown.isEmpty)
        }
        .zIndex(1)
    }
}

private struct AnswersPointer: ViewModifier {
    @State private var isOver = false
    /// As round as what it lies behind.
    @State private var isCard = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hasPlate) private var hasPlate

    func body(content: Content) -> some View {
        let isLit = isOver && isEnabled
        content
            .onPreferenceChange(IsCard.self) { isCard = $0 }
            .background { RoundedRectangle(cornerRadius: isCard ? Ground.radius : 8, style: .continuous).fill(Color.primary.opacity(isLit && !(hasPlate && !isCard) ? 0.05 : 0)).allowsHitTesting(false) }
            .callsPlate(isLit && !isCard)
            .onHover { isOver = $0 }.animation(Moves.pointer(isOver), value: isOver)
    }
}

private struct StaysAwake: ViewModifier {
    @State private var activity: (any NSObjectProtocol)?

    func body(content: Content) -> some View {
        content
            .onAppear { activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "A machine is used from here") }
            .onDisappear {
                if let activity { ProcessInfo.processInfo.endActivity(activity) }
                activity = nil
            }
    }
}

/// The system's own menu for it, which wants a place to hang from.
private struct SharePoint: NSViewRepresentable {
    @Binding var file: SharedFile?

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context _: Context) {
        guard let url = file?.url else { return }
        Task { @MainActor in
            file = nil
            guard let root = view.window?.contentView else { return }
            NSSharingServicePicker(items: [url]).show(relativeTo: NSRect(x: root.bounds.maxX - 40, y: root.isFlipped ? 30 : root.bounds.maxY - 30, width: 1, height: 1), of: root, preferredEdge: .minY)
        }
    }
}

/// With Command down, what is clicked opens beside what is there.
enum Pointer {
    @MainActor static var wantsBeside: Bool { NSApp.currentEvent.map { ($0.type == .leftMouseUp || $0.type == .leftMouseDown) && $0.modifierFlags.contains(.command) } ?? false }
}

@MainActor enum Keyboard {
    nonisolated static let isReal = true
    static var pointer: CGPoint? { NSEvent.mouseLocation }
}

struct RunningLabel: NSViewRepresentable {
    var since: Date
    var font: CTFont
    var colour: SwiftUI.Color

    func makeNSView(context _: Context) -> Label { Label() }

    func updateNSView(_ label: Label, context _: Context) {
        (label.font, label.textColor) = (font as NSFont, NSColor(colour))
        label.begin(since)
    }

    static func dismantleNSView(_ label: Label, coordinator _: ()) { label.stop() }

    /// As wide as the longest it will be, so that nothing has to make room.
    func sizeThatFits(_: ProposedViewSize, nsView label: Label, context _: Context) -> CGSize? {
        let size = ("00:00:00" as NSString).size(withAttributes: [.font: font as NSFont])
        return CGSize(width: size.width.rounded(.up) + 4, height: size.height.rounded(.up))
    }

    final class Label: NSTextField {
        private var since: Date?
        private var ticking: Task<Void, Never>?

        func begin(_ since: Date) {
            guard since != self.since else { return }
            ticking?.cancel()
            self.since = since
            (isEditable, isSelectable, isBordered, drawsBackground) = (false, false, false, false)
            ticking = Running.tick(since: since) { [weak self] in self?.stringValue = $0 }
        }

        func stop() { ticking?.cancel() }
    }
}

struct TurningBlades: NSViewRepresentable {
    var size: CGFloat
    var colour: CGColor
    var isStill: Bool

    func makeNSView(context _: Context) -> NSView {
        let view = NSView(), layer = BladesLayer()
        layer.isGeometryFlipped = true
        (view.layer, view.wantsLayer) = (layer, true)
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) { (view.layer as? BladesLayer)?.show(size: size, colour: colour, isStill: isStill) }
}

/// On a Mac, apps make sounds beside each other.
enum Sound {
    static func listens() throws {}
    static func speaks() {}
    static func rests() {}
}

extension Image {
    /// For a menu, which takes a picture as large as it is.
    init(menu icon: CGImage) { self.init(nsImage: NSImage(cgImage: icon, size: NSSize(width: 16, height: 16 * Double(icon.height) / Double(max(icon.width, 1))))) }
}

/// A Mac is used in a window of its own, beside everything else.
struct RemotePlace: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: app.remote, initial: true) {
            guard let remote = app.remote else { return }
            app.remote = nil
            openWindow(value: remote)
        }
    }
}

/// A window stands as it stands.
struct Turning: ViewModifier {
    @Binding var isOnItsSide: Bool
    static let isPossible = false
    func body(content: Content) -> some View { content }
}

/// Photos come from the library or from files.
struct Camera: View {
    static let isThere = false
    var take: (Data) -> Void
    var body: some View { EmptyView() }
}

/// The code to scan is on this very screen, so the address is typed or comes by itself.
struct ScanPage: View {
    static let isPossible = false
    var found: (String) -> Void
    var body: some View { EmptyView() }
}

extension TerminalView {
    /// A real keyboard has the key for it.
    var controlModifier: Bool { get { false } set {} }

    func dress() { (nativeBackgroundColor, nativeForegroundColor, caretColor) = (.black, NSColor(white: 0.92, alpha: 1), .systemBlue) }
    func letters(_ size: CGFloat) { font = .monospacedSystemFont(ofSize: size, weight: .regular) }
    func paste(_ text: String) { insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    func turnKeyboard() { window?.makeFirstResponder(self) }
    static func open(_ url: URL) { ThisSystem.open(url) }
}

struct TerminalGlass: NSViewRepresentable {
    var view: TerminalView

    func makeNSView(context _: Context) -> TerminalView {
        view.setAccessibilityIdentifier("terminal")
        Task { @MainActor in view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_: TerminalView, context _: Context) {}
}

// MARK: names that SwiftUI has for iOS only

enum TypedAs { case URL, numberPad, decimalPad }
enum Capitals { case never }

extension View {
    func keyboardType(_: TypedAs) -> some View { self }
    func textInputAutocapitalization(_: Capitals) -> some View { self }
    func statusBarHidden(_: Bool = true) -> some View { self }
    func fullScreenCover(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View { sheet(isPresented: isPresented, content: content) }
}

extension ToolbarItemPlacement {
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var topBarLeading: ToolbarItemPlacement { .navigation }
}

/// When another look counts: at once, since the settings are beside the page.
struct SettingsDone: ViewModifier {
    var action: () -> Void
    @State private var look = Look.chosen

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            guard Look.chosen != look else { return }
            look = Look.chosen
            action()
        }
    }
}

private struct SheetGround: ViewModifier {
    @Environment(\.isSheet) private var isSheet
    func body(content: Content) -> some View { content.background(isSheet ? SwiftUI.Color.clear : Ground.paper) }
}

/// Glass over a page. In a sheet nothing lies under it, and a quiet ground is enough.
private struct Floats<Form: Shape>: ViewModifier {
    var shape: Form
    @Environment(\.isSheet) private var isSheet
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        if isSheet { content.background(theme.ink.opacity(0.05), in: shape) } else { content.background(Ground.panel, in: shape).overlay { shape.stroke(theme.hairline, lineWidth: 1) }.shadow(color: .black.opacity(0.06), radius: 12, y: 3) }
    }
}

/// The page makes room for the panel. In a narrow window there is none to make, and the panel lies over a part of it.
private struct PanelBeside<Panel: View>: ViewModifier {
    var isShown: Bool
    var panel: Panel
    @State private var hasRoom = true
    @AppStorage("panel.beside") private var wide = 380.0

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Ground.composer, style: .continuous)
        content.safeAreaPadding(.trailing, isShown && hasRoom ? wide + 12 : 0)
            .overlay(alignment: .trailing) {
                if isShown {
                    panel.frame(width: wide).frame(maxHeight: .infinity).background(Ground.panel, in: shape).clipShape(shape)
                        .overlay { shape.strokeBorder(Color.primary.opacity(0.09)) }.shadow(color: .black.opacity(0.06), radius: 12, y: 4)
                        .gripped(at: .leading, width: $wide, in: 300...560, usual: 380)
                        .padding([.trailing, .vertical], 12).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 780 } action: { hasRoom = $0 }
    }
}

/// A layer of Core Animation in a page. It takes no clicks.
struct LayerHost<Own: CALayer>: NSViewRepresentable {
    var make: () -> Own
    var tell: (Own) -> Void

    func makeNSView(context _: Context) -> Host { Host(make()) }
    func updateNSView(_ host: Host, context _: Context) { tell(host.own) }

    final class Host: NSView {
        let own: Own

        init(_ own: Own) {
            self.own = own
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(own)
        }

        /// Its corner is above, as on a phone.
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // By bounds and position, for it may be turning.
            (own.bounds, own.position) = (bounds, CGPoint(x: bounds.midX, y: bounds.midY))
            CATransaction.commit()
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("made in code") }
        override func hitTest(_: NSPoint) -> NSView? { nil }
    }
}
