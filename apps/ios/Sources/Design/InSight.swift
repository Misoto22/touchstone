import SwiftUI

extension View {
    /// Says whether any of it is in sight of what it scrolls in, sideways and down. What moves for ever rests meanwhile: a page beside
    /// this one is laid out, and would go on being drawn for nobody.
    func inSight(_ isInSight: Binding<Bool>) -> some View { modifier(InSight(isInSight: isInSight)) }
}

private struct InSight: ViewModifier {
    @Binding var isInSight: Bool
    @State private var isThere = true
    /// A page that is put away for a while is in the background.
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self) { place in
            let whole = CGRect(origin: .zero, size: place.size)
            return [Axis.horizontal, .vertical].allSatisfy { place.bounds(of: .scrollView(axis: $0)).map(whole.intersects) ?? true }
        } action: { isThere = $0 }
        .onChange(of: isThere && phase != .background, initial: true) { isInSight = $1 }
    }
}
