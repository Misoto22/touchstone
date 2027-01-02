import MisotoMotion
import SwiftUI

extension View {
    /// A page that is opened, or another part of the app: it comes up a little as it gets clear, where macOS would only swap it.
    func arrivesAsPage(isInFront: Bool = true) -> some View { modifier(Arrival(isInFront: isInFront)) }

    /// What a pointer does to something that can be pressed: it gives way at once, and springs back.
    func givesWay(to isPressed: Bool, by scale: CGFloat = 0.97) -> some View { modifier(GivesWay(isPressed: isPressed, scale: scale)) }
}

private struct Arrival: ViewModifier {
    /// False while another page lies over it. It arrives again when that is left.
    var isInFront: Bool
    @State private var comesBack = false
    @State private var isThere = false
    @ReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        // Not from nothing, and its sections come from half clear themselves: an empty page in between would flash.
        content.opacity(isThere ? 1 : comesBack ? 0.5 : 0.7).offset(y: isThere || reduceMotion ? 0 : comesBack ? -6 : 4)
            .onAppear(perform: arrive)
            .onDisappear { isThere = false }
            .onChange(of: isInFront) {
                guard isInFront else { return }
                withTransaction(\.disablesAnimations, true) { (isThere, comesBack) = (false, true) }
                // In the next picture, so that there is something to come from.
                Task { arrive() }
            }
    }

    private func arrive() { withAnimation(Motion.emphasizedCurve.animation(duration: reduceMotion ? Motion.fast : 0.32)) { isThere = true } }
}

private struct GivesWay: ViewModifier {
    var isPressed: Bool
    var scale: CGFloat
    @ReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        content.scaleEffect(isPressed && !reduceMotion ? scale : 1).animation(isPressed ? Moves.pointer(true) : .spring(duration: 0.3, bounce: 0.35), value: isPressed)
    }
}

/// From the side on which the page that is opened lies, so that one knows where one went.
struct Beside: ViewModifier {
    var shift: CGFloat
    var clear: Double

    func body(content: Content) -> some View { content.offset(x: shift).opacity(clear) }

    static func transition(forward: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: Beside(shift: forward ? 24 : -24, clear: 0.45), identity: Beside(shift: 0, clear: 1)),
            // Gone before the next one is clear: two texts over each other cannot be read.
            removal: .opacity.animation(Moves.pointer(true)))
    }
}
