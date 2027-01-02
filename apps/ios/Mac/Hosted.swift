import QuickLookUI
import SwiftUI

/// A view of AppKit on a page. `Phone/Hosted.swift` has the same name for UIKit, so that what both systems have is written once.
struct Hosted<Inner: NSView>: NSViewRepresentable {
    var make: () -> Inner
    var update: (Inner) -> Void = { _ in }

    func makeNSView(context _: Context) -> Inner { make() }
    func updateNSView(_ view: Inner, context _: Context) { update(view) }
}

/// What macOS itself can show of a file.
struct QuickGlance: NSViewRepresentable {
    var file: URL

    func makeNSView(context _: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context _: Context) { if view.previewItem?.previewItemURL != file { view.previewItem = file as NSURL } }
    static func dismantleNSView(_ view: QLPreviewView, coordinator _: ()) { view.close() }
}

extension View {
    /// The keys for what is done with a file.
    func savesWithKeys() -> some View { pressed(by: .save) }
    func findsWithKeys() -> some View { pressed(by: .find) }
}

extension FileAbout {
    /// It lies on this very Mac, and other programs can open it too.
    func isOnThisMac(_ place: TalksPlace?) -> Bool { place?.isHere == true && FileManager.default.fileExists(atPath: self.place) }
}

extension NSView {
    /// What tests find it by.
    func accessibilityName(_ name: String) { setAccessibilityIdentifier(name) }
}
