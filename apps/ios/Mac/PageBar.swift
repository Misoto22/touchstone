import MisotoTheme
import SwiftUI

// Each pane has a head of its own. A page says here what that is to hold, and the pane draws it. In a window of its own a page writes into
// the bar of the window, in the way of SwiftUI. `Phone/Platform.swift` has the same names.

/// What one page wants in the bar.
@MainActor @Observable
final class PageBar {
    let name = PageName()
    fileprivate(set) var place: Place?
    fileprivate(set) var items = AnyView(EmptyView())
    /// Nil for the page that the others were opened from.
    fileprivate(set) var leave: DismissAction?
}

/// The pages of a pane, the one in front at the end.
@MainActor @Observable
final class PaneBars {
    private var pages: [PageBar] = []
    /// Of several that are opened at once, the lower one may say last that it is there.
    func front(at place: Place?) -> PageBar? { pages.last { $0.place == place } ?? pages.last }

    fileprivate func add(_ page: PageBar) { if !pages.contains(where: { $0 === page }) { pages.append(page) } }
    fileprivate func drop(_ page: PageBar) { pages.removeAll { $0 === page } }
}

extension EnvironmentValues {
    /// Nil where the page writes into the bar of its window.
    @Entry var pageBar: PageBar?
    @Entry var paneBars: PaneBars?
}

/// Makes a page say what the head of its pane holds.
struct SaysItsBar: ViewModifier {
    var place: Place?
    var leave: DismissAction?
    @State private var bar = PageBar()
    @Environment(\.paneBars) private var bars

    func body(content: Content) -> some View {
        content.environment(\.pageBar, bar).environment(\.pageName, bar.name).navigationBarBackButtonHidden()
            .onAppear {
                (bar.leave, bar.place) = (leave, place)
                bars?.add(bar)
            }
            .onDisappear { bars?.drop(bar) }
    }
}

extension View {
    /// What the page is called, in the bar over it.
    func named(_ name: Text) -> some View { modifier(Named(name: name)) }
    func named(_ name: LocalizedStringKey) -> some View { modifier(Named(name: Text(name))) }

    /// Buttons at the end of the bar.
    func toolbar(@BarBuilder content: () -> BarItems<some View>) -> some View { modifier(InBar(items: content().views)) }
}

/// A button at the end of the bar.
struct BarItem<Content: View> { @ViewBuilder var content: Content }

/// The glass of a phone is parted by it. Here there is none.
struct ToolbarSpacer { init(_: SpacerSizing, placement _: ToolbarItemPlacement) {} }

/// What was written for the bar, and nothing that SwiftUI would put there itself.
struct BarItems<Views: View> { var views: Views }

@resultBuilder
enum BarBuilder {
    static func buildExpression<Content: View>(_ item: BarItem<Content>) -> Content { item.content }
    static func buildExpression(_: ToolbarSpacer) -> EmptyView { EmptyView() }
    static func buildBlock<each Content: View>(_ items: repeat each Content) -> TupleView<(repeat each Content)> { TupleView((repeat each items)) }
    static func buildOptional<Content: View>(_ item: Content?) -> Content? { item }
    static func buildFinalResult<Content: View>(_ items: Content) -> BarItems<Content> { BarItems(views: items) }
}

private struct Named: ViewModifier {
    var name: Text
    @Environment(\.pageName) private var page

    func body(content: Content) -> some View {
        if let page { content.onChange(of: name, initial: true) { page.words = name } } else { content.navigationTitle(name) }
    }
}

private struct InBar<Items: View>: ViewModifier {
    var items: Items
    @Environment(\.pageBar) private var bar
    @Environment(\.pageName) private var name

    func body(content: Content) -> some View {
        if let bar { content.background { Tells(items: AnyView(items), bar: bar) } } else {
            content.toolbar {
                // The first page of a part has no name in the bar that would hold them at its end.
                if name == nil { SwiftUI::ToolbarSpacer(.flexible) }
                ToolbarItem(placement: .primaryAction) { HStack(spacing: 8) { items }.menusLikeButtons().buttonStyle(BarSign()) }.sharedBackgroundVisibility(.hidden)
            }
        }
    }
}

/// Hands over the buttons each time the page is made anew, which SwiftUI says in no other way.
private struct Tells: NSViewRepresentable {
    var items: AnyView
    var bar: PageBar

    func makeNSView(context _: Context) -> NSView { NSView() }
    func updateNSView(_: NSView, context _: Context) { Task { bar.items = items } }
}
