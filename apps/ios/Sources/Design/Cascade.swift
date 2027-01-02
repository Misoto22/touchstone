import MisotoMotion
import SwiftUI

/// The sections of a page come one shortly after the other, from the top: when the page opens, and when what it shows has been read.
struct Cascade<Content: View>: View {
    /// A page that is pushed moves as a whole already, and what it has then is simply there.
    var atOnce = true
    @ViewBuilder var content: Content
    @State private var isOpen = false

    var body: some View {
        Group(subviews: content) { all in
            ForEach(Array(all.enumerated()), id: \.element.id) { place, section in section.modifier(Comes(place: place, isStill: !atOnce && !isOpen)) }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            isOpen = true
        }
    }
}

private struct Comes: ViewModifier {
    var place: Int
    /// As it was when it appeared, and not as it is later.
    @State private var isStill: Bool
    @State private var isThere = false
    @ReduceMotion private var reduceMotion

    init(place: Int, isStill: Bool) { (self.place, _isStill) = (place, State(initialValue: isStill)) }

    func body(content: Content) -> some View {
        let isClear = isThere || isStill
        // Not from nothing: an empty page in between would flash.
        content.opacity(isClear ? 1 : 0.5).offset(y: isClear || reduceMotion ? 0 : 10)
            .onAppear {
                guard !isClear else { return }
                // What is further down is not waited for any longer.
                withAnimation(.spring(duration: 0.34, bounce: 0.04).delay(Double(min(place, 6)) * 0.022)) { isThere = true }
            }
    }
}
