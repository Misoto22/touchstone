import MisotoTheme
import SwiftUI
import UIKit

/// Hides the app while it is locked, over every sheet and menu.
@MainActor
final class Curtain {
    private var window: UIWindow?

    func close(for lock: Lock) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: LockPage(lock: lock).misotoTheme(.touchstone))
        window.isHidden = false
        self.window = window
        Look.colour()
    }

    func open() {
        guard let window else { return }
        self.window = nil
        UIView.animate(withDuration: 0.25) { window.alpha = 0 } completion: { _ in window.isHidden = true }
    }
}
