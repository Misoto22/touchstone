import AppKit
import SwiftUI

extension View {
    /// Command-G, and with Shift the other way. A field that is written in keeps both for itself, so they are taken before it gets them.
    func findKeys(_ go: @escaping (_ up: Bool) -> Void) -> some View { modifier(FindKeys(go: go)) }
}

private struct FindKeys: ViewModifier {
    var go: (Bool) -> Void
    @State private var watch: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                watch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
                    guard event.charactersIgnoringModifiers?.lowercased() == "g", held == .command || held == [.command, .shift] else { return event }
                    go(held == .command)
                    return nil
                }
            }
            .onDisappear { if let watch { NSEvent.removeMonitor(watch) } }
    }
}
