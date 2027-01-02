import SwiftUI

extension View {
    /// Command-G, and with Shift the other way, on a keyboard that is connected.
    func findKeys(_ go: @escaping (_ up: Bool) -> Void) -> some View {
        background {
            Group {
                Button("Further up") { go(true) }.keyboardShortcut("g")
                Button("Further down") { go(false) }.keyboardShortcut("g", modifiers: [.command, .shift])
            }
            .opacity(0).accessibilityHidden(true)
        }
    }
}
