import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The screen of a Mac, to look at and to use from here. What needs its keyboard stands at the foot.
struct MacPage: View {
    var machine: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale
    @State private var film = MacFilm()
    @State private var chosen: Int?
    @State private var zoom: CGFloat = 1
    @State private var width: CGFloat = 400
    @State private var isWriting = false
    /// As it was left last.
    @AppStorage("remote.screen.side") private var isOnItsSide = false
    /// Two fingers make larger what is on the Mac, and not the picture of it.
    @AppStorage("remote.screen.pinch") private var pinchesThere = false
    @Environment(\.verticalSizeClass) private var height
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var screen: MacScreen? { film.screen }
    private var isReady: Bool { screen.map { $0.sees && !$0.isLocked } ?? false }
    /// As sharp as it is looked at.
    private var pixels: Int { Int(min(max(width * scale * zoom, 1000), 3840)) }

    var body: some View {
        @Bindable var film = film
        ZStack {
            Color.black.ignoresSafeArea()
            if isReady {
                MacGlass(film: film, size: film.size, pinchesThere: pinchesThere) { film.tell($0) } zoomed: { zoom = $0 }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .accessibilityElement().accessibilityLabel(Text("The screen of the computer")).accessibilityIdentifier("mac screen")
                    .opacity(film.isLive ? 1 : 0.5)
                    .overlay(alignment: .top) {
                        VStack(spacing: 8) {
                            LineSign(film: film)
                            if let fault = film.fault, fault == .offline || fault == .refused { told(fault) } else if screen?.touches == false {
                                Button { film.tell(.init(act: "ask")) } label: { told(.untouched) }.buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 8)
                    }
            } else if let screen { ToAllow(screen: screen) { film.tell(.init(act: "ask")) } } else if let fault = film.fault {
                EmptyScene { Label { Text(fault.title) } icon: { Image(systemName: "display.trianglebadge.exclamationmark") } } words: {
                    VStack(spacing: 10) {
                        Text(fault.advice)
                        code(fault)
                    }
                }
                .padding(.horizontal, Space.margin)
            } else { Spinner() }
        }
        .safeAreaInset(edge: .bottom) { if isWriting, isReady { writing.padding(.bottom, 6) } }
        .safeAreaInset(edge: .bottom) { if height != .compact { buttons } }
        .safeAreaInset(edge: .trailing) { if height == .compact, !isWriting { buttons } }
        .modifier(Turning(isOnItsSide: $isOnItsSide))
        .animation(Moves.news, value: isReady).animation(Moves.room, value: isWriting)
        .statusBarHidden().persistentSystemOverlays(.hidden).environment(\.colorScheme, .dark).misotoTheme(.touchstone)
        .refusal($film.problem)
        .task(id: phase == .background) { if phase != .background { await film.run(app.client, machine: machine) } }
        .onChange(of: "\(isReady) \(chosen ?? 0) \(pixels)", initial: true) { if isReady { film.watch(chosen, width: pixels) } }
        .staysAwake()
    }

    private func told(_ fault: ScreenFault) -> some View {
        HStack(spacing: 8) {
            Sign(Text(fault.title), "exclamationmark.triangle", .amber)
            code(fault)
        }
        .font(.app(.footnote, .medium)).padding(.horizontal, 12).padding(.vertical, 8).glassEffect(.regular.interactive())
    }

    private func code(_ fault: ScreenFault) -> some View { Text("Code \(String(fault.code))").font(.app(.caption)).monospacedDigit().foregroundStyle(.secondary) }

    private func press(_ key: String, _ with: String...) { film.tell(.init(act: "press", button: key, with: with)) }

    /// ChatGPT comes to the front, and what calls Skydive is pressed there.
    private func callSkydive() {
        Task {
            film.tell(.init(act: "open", app: "chatgpt"))
            try? await Task.sleep(for: .milliseconds(900))
            press("space", "control")
            if !Keyboard.isReal { (isWriting, isFocused) = (true, true) }
        }
    }

    // MARK: the foot

    /// What is typed there, and the keys that a phone does not have.
    private var writing: some View {
        VStack(spacing: 8) {
            RemoteKeys {
                // Lying on its side there is no room for the other buttons above the keyboard.
                if height == .compact {
                    Button(action: toggleWriting) { Image(systemName: "keyboard.chevron.compact.down").font(.app(.callout, .medium)).foregroundStyle(.white).frame(minWidth: 44, minHeight: 40).contentShape(.capsule) }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).accessibilityLabel(Text("Write"))
                }
                RemoteKey("esc") { press("escape") }
                RemoteKey("tab") { press("tab") }
                RemoteKey("⌫") { press("delete") }
                RemoteKey("↑") { press("up") }
                RemoteKey("↓") { press("down") }
                RemoteKey("←") { press("left") }
                RemoteKey("→") { press("right") }
                RemoteKey("⌘C") { press("c", "command") }
                RemoteKey("⌘V") { press("v", "command") }
                RemoteKey("⌘Z") { press("z", "command") }
                RemoteKey("⌘T") { press("t", "command") }
                RemoteKey("⌘W") { press("w", "command") }
                RemoteKey("⌘L") { press("l", "command") }
            }
            HStack(spacing: 8) {
                TextField("Types on the computer", text: $text).font(.app(.body)).focused($isFocused).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.send).onSubmit(write)
                Button("Return", systemImage: "return", action: write).labelStyle(.iconOnly).buttonStyle(.prominent).buttonBorderShape(.circle)
            }
            .padding(.leading, Space.margin).padding(.trailing, 8).frame(minHeight: 50).glassEffect(.regular, in: .capsule).padding(.horizontal, Space.gap)
        }
    }

    private var buttons: some View {
        let line = height == .compact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return line {
            button("Close", "xmark") { dismiss() }
            if Turning.isPossible { button("Turn", "rectangle.portrait.rotate") { isOnItsSide.toggle() } }
            if isReady {
                Menu {
                    Picker("Two fingers enlarge", selection: $pinchesThere) {
                        Label("The picture here", systemImage: "iphone").tag(false)
                        Label("What is open on the Mac", systemImage: "macwindow").tag(true)
                    }
                    .pickerStyle(.inline)
                    Button("Actual size on the Mac", systemImage: "1.magnifyingglass") { press("0", "command") }
                } label: { Image(systemName: pinchesThere ? "macwindow" : "plus.magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)).frame(width: 48, height: 44).contentShape(.rect) }
                .accessibilityLabel(Text("Two fingers enlarge"))
                if !Keyboard.isReal { button("Write", isWriting ? "keyboard.chevron.compact.down" : "keyboard", toggleWriting) }
                Button { film.tell(.init(act: "open", app: "chrome")) } label: { TechMark(tech: Tech("chrome") ?? .init("google")!, size: 22).frame(width: 48, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(Text(verbatim: "Chrome"))
                Menu {
                    Button("Open ChatGPT", systemImage: "bubble.left") { film.tell(.init(act: "open", app: "chatgpt")) }
                    Button("Call Skydive", systemImage: "cursorarrow.rays", action: callSkydive)
                } label: { if let tech = Tech("chatgpt") { TechMark(tech: tech, size: 22).frame(width: 48, height: 44).contentShape(.rect) } }
                .accessibilityLabel(Text(verbatim: "ChatGPT"))
                if let screens = screen?.screens, screens.count > 1 {
                    Menu {
                        Picker("Screen", selection: $chosen) { ForEach(screens) { Text(verbatim: $0.name).tag(Optional($0.id)) } }
                    } label: { Image(systemName: "display.2").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 44).contentShape(.rect) }
                    .accessibilityLabel(Text("Screen"))
                }
            }
        }
        .padding(4).glassEffect(.regular.interactive(), in: .capsule).padding(height == .compact ? .trailing : .bottom, 6)
    }

    private func toggleWriting() {
        isWriting.toggle()
        isFocused = isWriting
    }

    private func write() {
        let words = text
        text = ""
        isFocused = true
        if !words.isEmpty { film.tell(.init(act: "type", text: words)) }
        press("return")
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)).frame(width: 48, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(Text(title))
    }
}

/// What macOS has to be told once, in front of the computer.
private struct ToAllow: View {
    var screen: MacScreen
    var ask: () -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if screen.sees, screen.isLocked { EmptyScene("The computer is locked", systemImage: "lock.display", description: Text("Unlock it there, and its screen shows up here.")) } else {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow it once on the computer").font(.app(.title2)).foregroundStyle(theme.ink)
                    Text("System Settings, Privacy & Security. Look for “Touchstone Screen”.").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    row("Screen Recording", "To see the screen", "rectangle.dashed.badge.record", screen.sees)
                    Between()
                    row("Accessibility", "To click and type", "cursorarrow.click.2", screen.touches)
                }
                .rows()
                Act(screen.sees ? "Open Accessibility there" : "Open Screen Recording there", symbol: "hand.tap") { ask() }.font(.app(.headline)).buttonStyle(.prominent).buttonBorderShape(.capsule).controlSize(.large).frame(maxWidth: .infinity)
            }
            .padding(24).frame(maxWidth: 460)
        }
    }

    private func row(_ title: LocalizedStringResource, _ purpose: LocalizedStringResource, _ symbol: String, _ isOn: Bool) -> some View {
        Row(title: Text(title)) { WorkIcon(symbol: symbol, tint: (isOn ? Hue.green : .amber).tint, size: Space.icon) } detail: { Text(purpose).oneLine() } end: {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Hue.green.words : theme.colors.tertiaryInk).contentTransition(.symbolEffect(.replace))
        } under: {}
    }
}

/// Keys that a phone does not have, in a row over its own.
struct RemoteKeys<Keys: View>: View {
    @ViewBuilder var keys: Keys

    var body: some View {
        ScrollView(.horizontal) { HStack(spacing: 6) { keys }.padding(.horizontal, Space.gap) }.scrollIndicators(.hidden)
    }
}

struct RemoteKey: View {
    var name: String
    /// It is held, and counts for the next key.
    var isHeld = false
    var act: () -> Void

    init(_ name: String, isHeld: Bool = false, act: @escaping () -> Void) { (self.name, self.isHeld, self.act) = (name, isHeld, act) }

    var body: some View {
        Button(action: act) {
            Text(verbatim: name).font(.code(.callout, .medium)).foregroundStyle(isHeld ? .black : .white).frame(minWidth: 44, minHeight: 40).padding(.horizontal, 4).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(isHeld ? .regular.tint(.white).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}
