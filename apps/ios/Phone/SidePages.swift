import MisotoMotion
import MisotoTheme
import SwiftUI

/// Pages side by side under one switch. Another one is chosen there, or by swiping. Each scrolls by itself.
struct SidePages<Value: Hashable & Sendable, Content: View>: View {
    @Binding var selection: Value
    var choices: [PageTabs<Value>.Choice]
    var refresh: () async -> Void
    @ViewBuilder var content: (Value) -> Content
    @State private var position = ScrollPosition(idType: Value.self)
    @State private var isByHand = false
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        GeometryReader { room in
            // Not a paged TabView: that one cuts its pages off where the bars begin.
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(choices) { choice in
                        SidePage(bars: room.safeAreaInsets, refresh: refresh) { content(choice.value) }
                            .containerRelativeFrame(.horizontal).accessibilityHidden(choice.value != selection).id(choice.value)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollEdgeEffectHidden(true, for: .all)
            .scrollPosition($position)
            .onScrollPhaseChange { _, phase in isByHand = phase == .tracking || phase == .interacting || (isByHand && phase == .decelerating) }
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.x / max($0.containerSize.width, 1)).rounded()) } action: { _, page in
                // On the way to a page that was chosen in the switch, those between do not count.
                if isByHand, choices.indices.contains(page), choices[page].value != selection { withAnimation(Moves.choice) { selection = choices[page].value } }
            }
            // A curve that arrives. The scroll view gives up on the end of a spring, stands still, and then jumps the rest.
            .onChange(of: selection) { if !isByHand { withAnimation(Moves.room) { position.scrollTo(id: selection) } } }
            // At first, and after a turn of the phone.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in position.scrollTo(id: selection) }
            .ignoresSafeArea()
            .overlay(alignment: .top) { PaperHead(height: room.safeAreaInsets.top) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { if choices.count > 1 { PageTabs(selection: $selection, choices: choices).padding(.horizontal, Space.margin).frame(maxWidth: 760) } }
        .background { Backdrop() }
        .toolbarTitleDisplayMode(.inline)
    }
}

private struct SidePage<Content: View>: View {
    /// What lies over its ends. The pages go on under it, as a page that is alone does.
    var bars: EdgeInsets
    var refresh: () async -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) { content }
                .padding(.horizontal, Space.margin).padding(.top, Space.gap).padding(.bottom, 24)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .measured()
        .safeAreaPadding(.top, bars.top).safeAreaPadding(.bottom, bars.bottom)
        .scrollEdgeEffectHidden(true, for: .top)
        .refreshes(refresh)
    }
}

/// Paper under the bar, the search field and the switch, so that what scrolls by is gone before it reaches them. The effect that the
/// system has for this leaves it half to be seen behind a field, and does not reach pages that lie side by side.
struct PaperHead: View {
    var height: CGFloat
    private static let fade: CGFloat = 14

    var body: some View {
        // The same picture as behind the page, so nothing shows where one ends.
        Backdrop()
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Color.black.frame(height: max(height - Self.fade / 2, 0))
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
                .ignoresSafeArea()
            }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
