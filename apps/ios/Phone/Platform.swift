import AVFoundation
import MisotoTheme
import BackgroundTasks
import SwiftTerm
import SwiftUI
import UIKit

// What iOS does in its own way. `Mac/Platform.swift` has the same names for macOS, so that the pages need not know where they are.

enum Clipboard {
    @MainActor static func put(_ text: String) { UIPasteboard.general.string = text }
    @MainActor static func put(picture data: Data) { UIPasteboard.general.image = UIImage(data: data) }
}

enum SystemSettings {
    static let tailscale = URL(string: "https://apps.apple.com/app/tailscale/id1470499037")!
    /// Those of this app.
    @MainActor static var app: URL? { URL(string: UIApplication.openSettingsURLString) }
    @MainActor static var notifications: URL? { URL(string: UIApplication.openNotificationSettingsURLString) }
}

extension ScenePhase {
    /// Somebody can see it.
    var isInSight: Bool { self == .active }
}

extension CGFloat {
    /// As large as the reader wants text of this kind.
    func scaled(like style: Font.TextStyle) -> CGFloat { UIFontMetrics(forTextStyle: style.inUIKit).scaledValue(for: self) }
}

extension Font.TextStyle {
    fileprivate var inUIKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

extension Look {
    /// Lays light or dark over every window, so that sheets have it too.
    @MainActor
    static func colour() {
        let style: UIUserInterfaceStyle = switch chosen.mode { case .system: .unspecified; case .light: .light; case .dark: .dark }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                UIView.transition(with: window, duration: 0.3, options: .transitionCrossDissolve) { window.overrideUserInterfaceStyle = style }
            }
        }
    }
}

/// What pages and cards are made of.
enum Ground {
    static let paper = Color(ColorPair(light: 0xF5F4F3, dark: 0x131311))
    static let surface = Color(ColorPair(light: 0xFFFFFF, dark: 0x252422))
    /// What is between a card and the picture of a page.
    static let veil = Color.clear
    /// What can be chosen or pressed: what it is made of, its edge and how large it is.
    static let pill = surface, touch: CGFloat = 44, line: CGFloat = 1, button: CGFloat = 36, reach: CGFloat = 44, press = 0.07, corner: CGFloat = 100, ring: CGFloat = 2, composer: CGFloat = 26
    static let accent = Color(.accent)
    /// The corner of a card, the icon of a row, and how thick a bar is.
    static let radius: CGFloat = 20, icon: CGFloat = 40, bar: CGFloat = 6
    /// From a title to what it holds, and to the next section.
    static let title: CGFloat = 10, section: CGFloat = 28
    /// A row: what is above and below it, the least that its words take, and how tall one is that has only a line of words.
    static let above: CGFloat = 12, row: CGFloat = 40, plain: CGFloat = 50, endsAtMiddle = false
    /// A sign at the start of a line, and what a card adds above and below a row that lies on it.
    static let sign: CGFloat = 30, inset: CGFloat = 0
    /// Cards side by side, and the weight of what stands out.
    static let isTable = false, writesOnPage = false, turnsToFit = true, saysOnlyMore = false, namesOnPage = false, across = 2, scenes = 1, strong = Font.Weight.semibold, heading = Font.Weight.semibold, hasQuietTitles = false
    /// What goes on.
    static let going = (ColorPair(light: 0x2F7FD0, dark: 0x4F96DE), ColorPair(light: 0xDDEBFA, dark: 0x2C4A69))
    /// What is said below it.
    static let facts = Color(ColorPair(light: 0x6B6864, dark: 0xA8A5A0))
    /// What this app runs on.
    static let device = "iphone.gen3"
    /// Something can be pointed at before it is pressed.
    static let hasPointer = false
    /// What stands below a device that is shown whole.
    static let belowDevice: CGFloat = 24
    /// The one sentence that a page begins with.
    static var head: Font { .app(.title3) }
    static var lead: Font { .app(.lead) }
}

extension View {
    /// A page here is as wide as what one writes in.
    func inPageColumn() -> some View { self }

    /// The system moves pages on a phone.
    func arrivesAsPage(isInFront _: Bool = true) -> some View { self }

    /// The edge of a card.
    func rim(_ shape: RoundedRectangle) -> some View { modifier(Rim(shape: shape)) }
    /// The ground of a small picture at the start of a row.
    func plate(_ colour: SwiftUI.Color, _ size: CGFloat) -> some View { background(colour, in: .rect(cornerRadius: size * 0.31, style: .continuous)) }
    /// A sign is in the middle of its plate.
    func atStart(of side: CGFloat) -> some View { frame(width: side, height: side) }
    /// What a sheet is made of.
    func sheetGround() -> some View { background(Ground.paper) }
    /// The tabs are at the foot.
    func tabWords() -> some View { self }
    /// What the first page of all has in its bar.
    func homeBar() -> some View { modifier(HomeBar()) }
    /// The way back is that of iOS.
    func returnsPlainly(_: Place?) -> some View { self }
    /// A page whose name is drawn by itself, in the middle of the bar.
    func headed(_ name: Text, @ViewBuilder by title: () -> some View) -> some View {
        let title = title()
        return navigationTitle(name).toolbarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .principal) { title } }
    }

    /// The bar of iOS sees to it.
    func clearsBar() -> some View { self }

    /// Glass over words that pass below it.
    func floats(in shape: some Shape) -> some View { glassEffect(.regular, in: shape) }

    /// Only a pointer moves the edges inside a page.
    func gripped(at _: HorizontalEdge, width _: Binding<Double>, in _: ClosedRange<Double>, usual _: Double) -> some View { self }

    /// Something that lies over a page for a while.
    func asSheet() -> some View { misotoTheme(.touchstone) }
    func asWideSheet() -> some View { asSheet() }
    /// A phone has no room beside a page, so it comes up from below and leaves half of the page in sight.
    func beside(_ isShown: Binding<Bool>, @ViewBuilder _ panel: @escaping () -> some View) -> some View {
        sheet(isPresented: isShown) { panel().asSheet().presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
    }
    /// Under the glass of the field itself: what stands outside of a bar is seen, and no finger reaches it.
    func hinted(_ hints: Hints, isAbove _: Bool, take: @escaping (Hint) -> Void) -> some View { modifier(HintsWithin(hints: hints, take: take)) }
    func hintedBeside(_: Hints, isAbove _: Bool, take _: @escaping (Hint) -> Void) -> some View { self }

    /// Return is a new line here, as on any phone.
    func sendsOnReturn(_: @escaping () -> Void) -> some View { self }
    /// Everything is drawn by iOS as it should be.
    func manners() -> some View { self }
    /// A finger is not seen before it touches.
    func answersPointer() -> some View { self }

    /// Tells why something was not done.
    func refusal(_ problem: Binding<String?>) -> some View {
        alert("That did not work", isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }) {
        } message: {
            Text(verbatim: problem.wrappedValue ?? "")
        }
    }

    func atFoot(@ViewBuilder _ field: () -> some View) -> some View { safeAreaBar(edge: .bottom, content: field) }

    /// It covers all there is anyway.
    func fillsWindow() -> some View { self }

    /// Asks before it is done.
    func confirms(_ title: Text, isPresented: Binding<Bool>, note: Text? = nil, @ViewBuilder answers: () -> some View) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible, actions: answers) { if let note { note } }
    }

    /// Asks for a word or two.
    func asksFor(_ title: Text, isPresented: Binding<Bool>, note: Text? = nil, @ViewBuilder field: () -> some View, @ViewBuilder answers: () -> some View) -> some View {
        alert(title, isPresented: isPresented) {
            field()
            Button("Cancel", role: .cancel) {}
            answers()
        } message: { if let note { note } }
    }

    /// A field under the bar to look for something on this page.
    func looksFor(_ words: Binding<String>, prompt: LocalizedStringResource = "Search", always: Bool = true) -> some View {
        searchable(text: words, placement: .navigationBarDrawer(displayMode: always ? .always : .automatic), prompt: Text(prompt))
    }

    func passesUnderBar() -> some View { self }

    /// The screen does not go dark while this is there.
    func staysAwake() -> some View {
        onAppear { UIApplication.shared.isIdleTimerDisabled = true }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// The page comes out of what was touched.
    func grows(from id: String, in space: Namespace.ID) -> some View { navigationTransition(.zoom(sourceID: id, in: space)) }
    func barAtFoot(isShown: Bool) -> some View { toolbarVisibility(isShown ? .visible : .hidden, for: .tabBar) }

    /// Only a large window has room for a picture behind everything.
    func scenery(of _: AppTab) -> some View { self }

    /// Hands a file to another app, or to another person.
    func shares(_ file: Binding<SharedFile?>) -> some View {
        sheet(item: file) { ShareSheet(file: $0.url).presentationDetents([.medium, .large]) }
    }
}

private struct HintsWithin: ViewModifier {
    var hints: Hints
    var take: (Hint) -> Void

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if !hints.shown.isEmpty { HintList(hints: hints, take: take).padding(.horizontal, 4).padding(.top, 4).transition(.opacity.combined(with: .offset(y: 8))) }
            content
        }
        .animation(Moves.choice, value: hints.shown.count)
    }
}

private struct Rim: ViewModifier {
    var shape: RoundedRectangle
    @Environment(\.misotoTheme) private var theme
    func body(content: Content) -> some View { content.overlay { shape.strokeBorder(theme.hairline) } }
}

private struct ShareSheet: UIViewControllerRepresentable {
    var file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file], applicationActivities: nil) }
    func updateUIViewController(_: UIActivityViewController, context: Context) {}
}

/// What is typed here has keys for everything only where there is a keyboard to touch.
@MainActor enum Keyboard {
    nonisolated static let isReal = false
    static let pointer: CGPoint? = nil
}

struct RunningLabel: UIViewRepresentable {
    var since: Date
    var font: CTFont
    var colour: SwiftUI.Color

    func makeUIView(context _: Context) -> Label { Label() }

    func updateUIView(_ label: Label, context _: Context) {
        (label.font, label.textColor) = (font as UIFont, UIColor(colour))
        label.begin(since)
    }

    static func dismantleUIView(_ label: Label, coordinator _: ()) { label.stop() }

    /// As wide as the longest it will be, so that nothing has to make room.
    func sizeThatFits(_: ProposedViewSize, uiView label: Label, context _: Context) -> CGSize? {
        let size = ("00:00:00" as NSString).size(withAttributes: [.font: font as UIFont])
        return CGSize(width: size.width.rounded(.up) + 4, height: size.height.rounded(.up))
    }

    final class Label: UILabel {
        private var since: Date?
        private var ticking: Task<Void, Never>?

        func begin(_ since: Date) {
            guard since != self.since else { return }
            ticking?.cancel()
            self.since = since
            ticking = Running.tick(since: since) { [weak self] in self?.text = $0 }
        }

        func stop() { ticking?.cancel() }
    }
}

struct TurningBlades: UIViewRepresentable {
    var size: CGFloat
    var colour: CGColor
    var isStill: Bool

    func makeUIView(context _: Context) -> Plate { Plate() }
    func updateUIView(_ plate: Plate, context _: Context) { (plate.layer as? BladesLayer)?.show(size: size, colour: colour, isStill: isStill) }

    final class Plate: UIView {
        override static var layerClass: AnyClass { BladesLayer.self }
    }
}

/// Who else makes sounds on this phone.
enum Sound {
    static func listens() throws {
        try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: .duckOthers)
        try AVAudioSession.sharedInstance().setActive(true)
    }

    static func speaks() { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers) }
    static func rests() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

extension Image {
    /// For a menu, which takes a picture as large as it is.
    init(menu icon: CGImage) { self.init(uiImage: UIImage(cgImage: icon, scale: CGFloat(icon.width) / 22, orientation: .up).withRenderingMode(.alwaysOriginal)) }
}

extension Notices {
    /// iOS picks the moment; this is only the earliest.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// A machine lies over everything else while it is used.
struct RemotePlace: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content.fullScreenCover(item: $app.remote) { RemotePage(remote: $0) }
    }
}

extension TerminalView {
    func dress() {
        inputAccessoryView = nil
        (nativeBackgroundColor, nativeForegroundColor, caretColor) = (UIColor.black, UIColor(white: 0.92, alpha: 1), .systemBlue)
        (keyboardAppearance, indicatorStyle, backgroundColor) = (.dark, .white, UIColor.black)
    }

    func letters(_ size: CGFloat) { font = .monospacedSystemFont(ofSize: size, weight: .regular) }
    func paste(_ text: String) { insertText(text) }
    /// Shows or puts away the keyboard.
    func turnKeyboard() { if isFirstResponder { _ = resignFirstResponder() } else { _ = becomeFirstResponder() } }
    static func open(_ url: URL) { UIApplication.shared.open(url) }
}

struct TerminalGlass: UIViewRepresentable {
    var view: TerminalView

    func makeUIView(context: Context) -> TerminalView {
        view.accessibilityIdentifier = "terminal"
        // Once it is on the page, or there is nobody to give the keys to.
        Task { @MainActor in view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_: TerminalView, context: Context) {}
}

/// The settings lie over the page they were opened from.
struct SettingsPlace: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        @Bindable var app = app
        content.sheet(isPresented: $app.showsSettings) { SettingsSheet() }
    }
}

/// When another look counts. Not while the settings are open, which would close with the page below them.
struct SettingsDone: ViewModifier {
    var action: () -> Void
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View { content.onChange(of: app.showsSettings) { if !app.showsSettings { action() } } }
}

extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle {
    /// The one button of a page that matters most.
    static var prominent: BorderedProminentButtonStyle { .borderedProminent }
}

extension PrimitiveButtonStyle where Self == BorderedButtonStyle {
    /// Any other button that stands by itself.
    static var quiet: BorderedButtonStyle { .bordered }
}

/// A phone has one page at a time, and no panes beside it.
struct Panes {
    init(store _: UserDefaults?) {}
    subscript(_: Int) -> [Place] { get { [] } nonmutating set {} }
    var ways: [Way] { [] }
    func clear() {}
}

extension AppModel {
    func takes(_: TalkKey) -> Bool { false }
    func showChanges(of key: TalkKey, from way: Way) { turnChanges(of: key, in: way) }
    func pane(beginningWith _: Place) -> Way? { nil }
    func filesPane(of _: Way) -> Way? { nil }
    func attach(_: [Place], to _: Way) -> Bool { false }
    func close(_: Way) {}
}

struct OpenApart: View {
    var talk: Talk
    var isOpen = false
    var body: some View { EmptyView() }
}

extension View {
    /// The button that agrees.
    func answersToReturn() -> some View { keyboardShortcut(.return, modifiers: .command) }
}

extension View {
    /// What the page is called, in the bar over it.
    func named(_ name: Text) -> some View { navigationTitle(name) }
    func named(_ name: LocalizedStringKey) -> some View { navigationTitle(name) }
}

/// A button at the end of the bar.
struct BarItem<Content: View>: ToolbarContent {
    @ViewBuilder var content: Content
    var body: some ToolbarContent { ToolbarItem(placement: .topBarTrailing) { content } }
}

extension ToggleStyle where Self == DefaultToggleStyle {
    /// On or off, as a line of a menu.
    static var inMenu: DefaultToggleStyle { .automatic }
}

extension View {
    /// What a long press opens.
    func menuAtPointer(@ViewBuilder _ items: () -> some View) -> some View { contextMenu(menuItems: items) }
}

/// A layer of Core Animation in a page. It takes no touches.
struct LayerHost<Own: CALayer>: UIViewRepresentable {
    var make: () -> Own
    var tell: (Own) -> Void

    func makeUIView(context _: Context) -> Host { Host(make()) }
    func updateUIView(_ host: Host, context _: Context) { tell(host.own) }

    final class Host: UIView {
        let own: Own

        init(_ own: Own) {
            self.own = own
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            layer.addSublayer(own)
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("made in code") }

        override func layoutSubviews() {
            super.layoutSubviews()
            // By bounds and position, for it may be turning.
            (own.bounds, own.position) = (bounds, CGPoint(x: bounds.midX, y: bounds.midY))
        }
    }
}
