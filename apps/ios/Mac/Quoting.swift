import AppKit
import MisotoMotion
import MisotoTheme
import SwiftUI

extension View {
    /// Words that were chosen with the pointer can be taken into the field: a small button stands beside them.
    func quotes(_ take: @escaping (String) -> Void) -> some View { modifier(Quotes(take: take)) }

    /// Here they are chosen where they stand.
    func choosesWords(of _: String, _: @escaping (String) -> Void) -> some View { self }
}

private struct Quotes: ViewModifier {
    var take: (String) -> Void
    @State private var chosen: (words: String, place: CGPoint)?
    @State private var watch: Any?
    @State private var window = WindowOf()
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { space in
                    if let chosen {
                        let frame = space.frame(in: .global)
                        Button {
                            take(chosen.words)
                            withAnimation(Moves.choice) { self.chosen = nil }
                        } label: {
                            Label("Quote", systemImage: "text.quote").labelIconToTitleSpacing(5).font(.app(.footnote, .medium)).foregroundStyle(theme.ink).padding(.horizontal, 11).frame(height: 30).contentShape(.rect)
                        }
                        .buttonStyle(.plain).floats(in: .capsule).fixedSize()
                        .position(x: min(max(chosen.place.x - frame.minX, 50), frame.width - 50), y: max(chosen.place.y - frame.minY - 30, 20))
                        .transition(.scale(scale: 0.9).combined(with: .opacity)).accessibilityIdentifier("quote")
                    }
                }
            }
            .background { WindowPoint(window: window) }
            .onAppear {
                watch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .scrollWheel, .keyDown]) { event in
                    guard event.window != nil, event.window === window.it else { return event }
                    if event.type == .leftMouseUp { Task { look(event) } } else if chosen != nil, !isOnButton(event) { withAnimation(Moves.choice) { chosen = nil } }
                    return event
                }
            }
            .onDisappear { if let watch { NSEvent.removeMonitor(watch) } }
    }

    private func point(_ event: NSEvent) -> CGPoint { CGPoint(x: event.locationInWindow.x, y: (event.window?.contentView?.frame.height ?? 0) - event.locationInWindow.y) }

    private func isOnButton(_ event: NSEvent) -> Bool {
        guard let chosen, event.type == .leftMouseDown else { return false }
        let point = point(event)
        return abs(point.x - chosen.place.x) < 70 && abs(point.y - chosen.place.y + 30) < 24
    }

    /// What is chosen is known to whoever would give it to a service of macOS. The pasteboard of the owner is left alone.
    private func look(_ event: NSEvent) {
        guard let first = event.window?.firstResponder, !(first is NSText), let giver = first.validRequestor(forSendType: .string, returnType: nil) as? NSServicesMenuRequestor else { return }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard giver.writeSelection?(to: board, types: [.string]) == true, let words = board.string(forType: .string), !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        withAnimation(Moves.choice) { chosen = (words, point(event)) }
    }
}

private final class WindowOf { weak var it: NSWindow? }

private struct WindowPoint: NSViewRepresentable {
    var window: WindowOf

    final class Point: NSView {
        var window_: WindowOf?
        override func viewDidMoveToWindow() { window_?.it = window }
    }

    func makeNSView(context _: Context) -> Point { let point = Point(); point.window_ = window; return point }
    func updateNSView(_: Point, context _: Context) {}
}
