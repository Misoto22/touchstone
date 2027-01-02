import AppKit
import ServiceManagement

/// What the app does to the rest of the Mac. With made-up data it is only said, so that everything can be pressed in a test.
@MainActor
enum ThisSystem {
    static func edit(_ path: String) {
        guard !isSaid("edit \(path)") else { return }
        NSWorkspace.shared.open([URL(filePath: path)], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    static func show(_ path: String) {
        guard !isSaid("show \(path)") else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    static func open(_ url: URL) {
        guard !isSaid("open \(url.absoluteString)") else { return }
        NSWorkspace.shared.open(url)
    }

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    static func openAtLogin(_ on: Bool) throws {
        guard !isSaid("login \(on)") else { return }
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    private static func isSaid(_ what: String) -> Bool {
        #if DEBUG
            Fixture.says(what)
        #else
            false
        #endif
    }
}
