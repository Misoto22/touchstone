import QuickLook
import SwiftUI

/// A view of UIKit on a page. `Mac/Hosted.swift` has the same name for AppKit, so that what both systems have is written once.
struct Hosted<Inner: UIView>: UIViewRepresentable {
    var make: () -> Inner
    var update: (Inner) -> Void = { _ in }

    func makeUIView(context _: Context) -> Inner { make() }
    func updateUIView(_ view: Inner, context _: Context) { update(view) }
}

/// What iOS itself can show of a file.
struct QuickGlance: UIViewControllerRepresentable {
    var file: URL

    func makeCoordinator() -> Shown { Shown(file: file) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let page = QLPreviewController()
        page.dataSource = context.coordinator
        return page
    }

    func updateUIViewController(_ page: QLPreviewController, context: Context) {
        guard context.coordinator.file != file else { return }
        context.coordinator.file = file
        page.reloadData()
    }

    final class Shown: NSObject, QLPreviewControllerDataSource {
        var file: URL
        init(file: URL) { self.file = file }
        func numberOfPreviewItems(in _: QLPreviewController) -> Int { 1 }
        func previewController(_: QLPreviewController, previewItemAt _: Int) -> any QLPreviewItem { file as NSURL }
    }
}

extension View {
    /// The keys for what is done with a file, where there are some.
    func savesWithKeys() -> some View { keyboardShortcut("s") }
    func findsWithKeys() -> some View { keyboardShortcut("f") }
}

extension UIView {
    /// What tests find it by.
    func accessibilityName(_ name: String) { accessibilityIdentifier = name }
}
