import MisotoMotion
import SwiftUI

extension View {
    /// One plate for all lines in it, which goes with the pointer from line to line, where each would light up and go out by itself.
    func glidesUnderPointer() -> some View { modifier(Glides()) }

    /// Says that the pointer is over this line, for the plate under all of them.
    func callsPlate(_ isOver: Bool) -> some View { anchorPreference(key: UnderPointer.self, value: .bounds) { isOver ? $0 : nil } }
}

extension EnvironmentValues {
    /// The list around draws the plate under the pointer.
    @Entry var hasPlate = false
}

private struct UnderPointer: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private struct Glides: ViewModifier {
    @ReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        content.environment(\.hasPlate, true).backgroundPreferenceValue(UnderPointer.self) { anchor in
            GeometryReader { space in Plate(frame: anchor.map { space[$0] }, isStill: reduceMotion) }.allowsHitTesting(false)
        }
        // A list in another has a plate of its own.
        .transformPreference(UnderPointer.self) { $0 = nil }
    }
}

private struct Plate: View {
    var frame: CGRect?
    var isStill: Bool
    /// Where it was last, so that it fades there.
    @State private var last = CGRect.zero
    @State private var isShown = false

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05))
            .frame(width: last.width, height: last.height).offset(x: last.minX, y: last.minY).opacity(isShown ? 1 : 0)
            .onChange(of: frame) { _, next in
                if let next {
                    // It comes up where the pointer is, and glides only from a line that had it.
                    withAnimation(isShown && !isStill ? .spring(duration: 0.2, bounce: 0.1) : nil) { last = next }
                    withAnimation(Moves.pointer(true)) { isShown = true }
                } else { withAnimation(Moves.pointer(false)) { isShown = false } }
            }
    }
}
