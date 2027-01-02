import MisotoTheme
import SwiftUI

/// A scrolling page on paper, with a picture over its top where it has one.
struct Page<Content: View>: View {
    var title: LocalizedStringResource?
    var picture: ImageResource?
    /// The name at the head of the content, for the bar once that has gone by.
    var name: Text?
    var refresh: () async -> Void
    @ViewBuilder var content: Content
    @State private var isPastCover = false
    @Environment(\.misotoTheme) private var theme

    @Environment(\.horizontalSizeClass) private var width

    private var cover: CGFloat { width == .regular ? 320 : 196 }
    private var head: CGFloat { picture == nil ? 40 : cover - 100 }

    init(_ title: LocalizedStringResource? = nil, picture: ImageResource? = nil, name: Text? = nil, refresh: @escaping () async -> Void, @ViewBuilder content: () -> Content) {
        (self.title, self.picture, self.name, self.refresh, self.content) = (title, picture, name, refresh, content())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let picture { Cover(picture: picture, height: cover) }
                VStack(alignment: .leading, spacing: Space.section) { Cascade(atOnce: false) { content } }
                    .padding(.horizontal, Space.margin)
                    .padding(.top, picture == nil ? 12 : 6)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
            }
        }
            .swipesRows()
        .measured()
        .ignoresSafeArea(edges: picture == nil ? [] : .top)
        .background { Backdrop() }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollEdgeEffectHidden(picture == nil || !isPastCover, for: .top)
        .overlay(alignment: .top) { if picture == nil { GeometryReader { room in PaperHead(height: room.safeAreaInsets.top) } } }
        .onScrollGeometryChange(for: Bool.self) { [head] in $0.contentOffset.y + $0.contentInsets.top > head } action: { _, isPast in isPastCover = isPast }
        .refreshes(refresh)
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            if let title {
                if picture == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Text(title).font(.app(.largeTitle)).foregroundStyle(theme.ink).fixedSize().accessibilityAddTraits(.isHeader)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                } else {
                    // The picture and the sentence under it are the title until they have gone by.
                    ToolbarItem(placement: .principal) { late(Text(title)) }
                }
            } else if let name {
                ToolbarItem(placement: .principal) { late(name) }
            }
        }
    }

    private func late(_ title: Text) -> some View {
        title.font(.app(.headline)).lineLimit(1).opacity(isPastCover ? 1 : 0)
            .animation(Moves.light, value: isPastCover).accessibilityHidden(!isPastCover)
    }
}

extension View {
    /// Lets the rows in it be swiped for what can be done with them. Before iOS 27 only a `List` can, and a long press does it.
    @ViewBuilder
    fileprivate func swipesRows() -> some View {
        // Xcode 26, which GitHub's machines have, does not know the container.
        #if compiler(>=6.4)
        if #available(iOS 27, macOS 27, *) { swipeActionsContainer() } else { self }
        #else
        self
        #endif
    }
}
