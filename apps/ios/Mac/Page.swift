import MisotoMotion
import MisotoTheme
import SwiftUI

/// A page beside the sidebar. The first one of a part has its name at its head, the others have it in the bar.
struct Page<Content: View>: View {
    var title: LocalizedStringResource?
    /// The head of the content says it already; the window takes it for its own name.
    var name: Text?
    var refresh: () async -> Void
    @ViewBuilder var content: Content
    @Environment(\.misotoTheme) private var theme

    /// - Parameter picture: Only a phone has room for one.
    init(_ title: LocalizedStringResource? = nil, picture _: ImageResource? = nil, name: Text? = nil, refresh: @escaping () async -> Void, @ViewBuilder content: () -> Content) {
        (self.title, self.name, self.refresh, self.content) = (title, name, refresh, content())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let title { Text(title).font(Ground.head).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader) }
                VStack(alignment: .leading, spacing: Space.section) { Cascade { content } }.environment(\.isNamed, title != nil)
            }
            .pageColumn(top: title == nil ? 20 : 8)
        }
        .underBar()
        .bareBar(title.map { Text($0) } ?? name).toolbar(removing: title == nil ? nil : .title)
        .rereads(refresh)
    }
}

/// Pages side by side under one switch, one at a time.
struct SidePages<Value: Hashable & Sendable, Content: View>: View {
    @Binding var selection: Value
    var choices: [PageTabs<Value>.Choice]
    var refresh: () async -> Void
    @ViewBuilder var content: (Value) -> Content
    @ReduceMotion private var reduceMotion
    /// Whether the last way led to a page further on.
    @State private var isForward = true

    var body: some View {
        // Known before the page changes, so that it comes from the right side.
        let chosen = Binding { selection } set: { next in
            let places = choices.map(\.value)
            isForward = (places.firstIndex(of: next) ?? 0) >= (places.firstIndex(of: selection) ?? 0)
            selection = next
        }
        VStack(spacing: 0) {
            if choices.count > 1 { PageTabs(selection: chosen, choices: choices).pageColumn(top: 0, bottom: 0) }
            ScrollView { VStack(alignment: .leading, spacing: Space.section) { Cascade(atOnce: false) { content(selection) } }.pageColumn(top: 24) }
                .scrollIndicators(.never)
                .id(selection).transition(reduceMotion ? .opacity : Beside.transition(forward: isForward))
        }
        .animation(Motion.emphasizedCurve.animation(duration: reduceMotion ? Motion.fast : 0.34), value: selection)
        .background(Ground.paper)
        .bareBar(nil)
        .rereads(refresh)
    }
}

extension View {
    /// What one writes in at the foot of a page begins and ends where the page does.
    func inPageColumn() -> some View { environment(\.fieldRoom, .infinity).padding(.horizontal, -Space.field).frame(maxWidth: 880).modifier(Edges()) }

    /// Everything on a page begins and ends on the same two lines.
    fileprivate func pageColumn(top: CGFloat, bottom: CGFloat = 48) -> some View {
        padding(.top, top).padding(.bottom, bottom).frame(maxWidth: 880).modifier(Edges()).frame(maxWidth: .infinity)
    }

    /// What scrolls passes under a bar that is as plain as the page.
    func underBar() -> some View {
        scrollIndicators(.never).scrollEdgeEffectHidden(true, for: .top).background(Ground.paper)
            .overlay(alignment: .top) { Color.clear.frame(height: 0).background(Ground.paper, ignoresSafeAreaEdges: .top) }
    }

    fileprivate func bareBar(_ name: Text?) -> some View { modifier(BareBar(name: name)) }

    /// Command-R, as in a browser. Nothing is pulled down with a pointer.
    fileprivate func rereads(_ read: @escaping () async -> Void) -> some View {
        background { Button("Read again") { Task { await read() } }.pressed(by: .readAgain).opacity(0).accessibilityHidden(true) }
    }
}

/// Less of it where several pages share the window.
private struct Edges: ViewModifier {
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View { content.padding(.horizontal, way.pane != nil && app.desk.isShared ? 24 : 40) }
}

private struct BareBar: ViewModifier {
    /// Nil where the page says its name itself.
    var name: Text?

    func body(content: Content) -> some View {
        Group { if let name { content.named(name) } else { content } }.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}
