import MisotoMotion
import MisotoTheme
import SwiftUI

/// A terminal on a machine, over the whole screen, with the keys that a phone does not have.
struct TerminalPage: View {
    var machine: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var line = TerminalLine()
    @State private var round = 0
    @State private var before: CGFloat?
    /// As it was left last.
    @AppStorage("remote.terminal.side") private var isOnItsSide = false
    @Environment(\.verticalSizeClass) private var height

    private var name: String { app.control.value?.machines.first { $0.id == machine }?.name ?? machine }

    var body: some View {
        VStack(spacing: 0) {
            if height != .compact { head }
            TerminalGlass(view: line.view).padding(.horizontal, 6)
                .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                    let start = before ?? line.size
                    before = start
                    let now = (start * pinch.magnification).rounded()
                    if now != line.size { line.size = min(max(now, 7), 24) }
                }.onEnded { _ in before = nil })
                .overlay { if line.state == .opening { Spinner() } }
                // Lying on its side there is no head to say so.
                .overlay(alignment: .top) {
                    if height == .compact, line.state.isBroken { status.font(.app(.footnote, .medium)).padding(.horizontal, 12).padding(.vertical, 8).glassEffect() }
                }
            HStack(spacing: 0) {
                if height == .compact { buttons }
                if !Keyboard.isReal || line.state == .ended { keys }
            }
            .padding(.vertical, height == .compact ? 2 : 8)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark).misotoTheme(.touchstone).modifier(Turning(isOnItsSide: $isOnItsSide))
        .task(id: "\(round) \(phase == .background)") { if phase != .background { await line.run(app.client, machine: machine) } }
        .staysAwake()
    }

    private var head: some View {
        HStack(spacing: 10) {
            if let machine = app.control.value?.machines.first(where: { $0.id == machine }) { MachineIcon(machine: machine, size: 30) }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).font(.app(.subheadline, .semibold)).foregroundStyle(.white)
                status.font(.app(.caption))
            }
            Spacer(minLength: 8)
            buttons
        }
        .padding(.leading, Space.margin).padding(.trailing, 8).padding(.vertical, 4)
    }

    @ViewBuilder
    private var buttons: some View {
        button("Smaller text", "textformat.size.smaller") { line.size = max(line.size - 1, 7) }
        button("Larger text", "textformat.size.larger") { line.size = min(line.size + 1, 24) }
        if Turning.isPossible { button("Turn", "rectangle.portrait.rotate") { isOnItsSide.toggle() } }
        button("Close", "xmark") { dismiss() }
    }

    @ViewBuilder
    private var status: some View {
        switch line.state {
        case .opening: Text("Connecting").foregroundStyle(Hue.gray.words)
        case .open: Text(verbatim: line.title.isEmpty ? "Terminal" : line.title).foregroundStyle(Hue.gray.words).lineLimit(1)
        case .lost: Sign(Text("Connecting again"), "arrow.triangle.2.circlepath", .amber)
        case .shut(let why): Sign(Text(verbatim: why), "wifi.slash", .red).lineLimit(1)
        case .ended: Sign(Text("Ended"), "stop.circle", .gray)
        }
    }

    @ViewBuilder
    private var keys: some View {
        if line.state == .ended {
            Button("Open again", systemImage: "arrow.clockwise") {
                line.begin()
                round += 1
            }
            .font(.app(.headline)).buttonStyle(.prominent).buttonBorderShape(.capsule).controlSize(.large)
        } else {
            RemoteKeys {
                // For the whole height once nothing is typed.
                Button { line.view.turnKeyboard() } label: {
                    Image(systemName: "keyboard").font(.app(.callout, .medium)).foregroundStyle(.white).frame(minWidth: 44, minHeight: 40).contentShape(.capsule)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).accessibilityLabel(Text("Keyboard"))
                RemoteKey("esc") { line.type([27]) }
                RemoteKey("ctrl", isHeld: line.holdsControl) { line.holdsControl.toggle() }
                RemoteKey("tab") { line.type([9]) }
                RemoteKey("^C") { line.type([3]) }
                RemoteKey("↑") { line.arrow("A") }
                RemoteKey("↓") { line.arrow("B") }
                RemoteKey("←") { line.arrow("D") }
                RemoteKey("→") { line.arrow("C") }
                ForEach(["/", "-", "|", "~"], id: \.self) { mark in RemoteKey(mark) { line.type(mark) } }
                PasteButton(payloadType: String.self) { words in
                    Task { @MainActor in line.view.paste(words.joined(separator: "\n")) }
                }
                .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(.gray)
            }
        }
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(Text(title))
    }
}
