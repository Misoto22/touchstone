import MisotoTheme
import SwiftUI

/// A part of the window in a view of AppKit. SwiftUI works out the place of everything in a page once more when the page is moved; here only
/// this view is moved, and the page hears nothing of it.
final class PaneHost<Page: View>: NSView {
    private let host: NSHostingView<Inside>

    init(_ page: Page, _ app: AppModel, _ panel: Panel, _ around: PaneAround = PaneAround()) {
        host = NSHostingView(rootView: Inside(around: around, app: app, panel: panel, page: page))
        super.init(frame: .zero)
        // It lies under no bar: the head of the pane is over it.
        (host.safeAreaRegions, host.sizingOptions, wantsLayer, clipsToBounds) = ([], [], true, true)
        addSubview(host)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if host.frame.size != size { host.setFrameSize(size) }
    }

    /// As the window itself has it. Light and dark come from the window.
    private struct Inside: View {
        var around: PaneAround
        var app: AppModel
        var panel: Panel
        var page: Page
        var body: some View { page.formStyle(.grouped).manners().environment(app).environment(panel).misotoTheme(.touchstone).environment(\.scenePhase, around.phase) }
    }
}
