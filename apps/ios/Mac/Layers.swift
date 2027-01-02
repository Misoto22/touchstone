import AppKit
import SwiftUI

extension View {
    /// A layer over the window is also left with a click beside it.
    func leavesOutside() -> some View { modifier(LeavesOutside()) }

    /// Keys that are heard before a field takes them. True: it was for us.
    func hears(_ take: @escaping @MainActor (NSEvent) -> Bool) -> some View { background { Ear(kinds: .keyDown, isOurs: { $0.window === $1.window }, take: take) } }

    /// Says where in this each press was, and leaves it to whom it is for.
    func hearsPresses(_ tell: @escaping @MainActor (CGPoint) -> Void) -> some View {
        background {
            Ear(kinds: [.leftMouseDown, .rightMouseDown], isOurs: { event, view in
                let place = view.convert(event.locationInWindow, from: nil)
                if event.window === view.window, view.bounds.contains(place) { tell(CGPoint(x: place.x, y: view.bounds.height - place.y)) }
                return false
            }) { _ in false }
        }
    }
}

private struct LeavesOutside: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.background {
            Ear(kinds: .leftMouseDown, isOurs: { event, view in event.window != nil && event.window === view.window?.sheetParent && view.window?.attachedSheet == nil }) { _ in
                dismiss()
                return true
            }
        }
    }
}

/// Hears what goes to the window it is in, as long as it is there.
private struct Ear: NSViewRepresentable {
    var kinds: NSEvent.EventTypeMask
    var isOurs: @MainActor (NSEvent, NSView) -> Bool
    var take: @MainActor (NSEvent) -> Bool

    func makeNSView(context _: Context) -> Listener { Listener() }

    func updateNSView(_ view: Listener, context _: Context) {
        view.take = { [isOurs, take] event, view in isOurs(event, view) && take(event) }
        view.listen(to: kinds)
    }

    static func dismantleNSView(_ view: Listener, coordinator _: ()) { view.stop() }

    final class Listener: NSView {
        var take: @MainActor (NSEvent, NSView) -> Bool = { _, _ in false }
        private var monitor: Any?

        func listen(to kinds: NSEvent.EventTypeMask) {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] event in
                let isTaken = MainActor.assumeIsolated { self.map { $0.take(event, $0) } ?? false }
                return isTaken ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// What lies over the whole window: the settings, and looking for something. They stay where the pages below are made anew.
struct Layers: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var size = CGSize(width: 1180, height: 820)
    @State private var look = Look.chosen

    func body(content: Content) -> some View {
        @Bindable var app = app
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .sheet(isPresented: $app.showsSettings) {
                SettingsLayer().frame(width: min(1000, size.width - 64), height: min(760, size.height - 64))
                    .id("\(look.face) \(look.size)").modifier(SettingsDone { look = Look.chosen })
                    .manners().leavesOutside().misotoTheme(.touchstone).environment(\.isSheet, true).presentationBackground(Ground.panel)
            }
            .sheet(isPresented: $app.showsSearch) {
                SearchLayer().frame(width: min(720, size.width - 64), height: min(540, size.height - 64))
                    .manners().leavesOutside().misotoTheme(.touchstone).environment(\.isSheet, true).presentationBackground(Ground.panel)
            }
            .sheet(isPresented: $app.showsKeys) {
                KeysLayer().frame(width: min(560, size.width - 64), height: min(620, size.height - 64))
                    .manners().leavesOutside().misotoTheme(.touchstone).environment(\.isSheet, true).presentationBackground(Ground.panel)
            }
            .refusal($app.refused)
    }
}
