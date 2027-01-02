import SwiftUI
import UIKit

/// Turns a page on its side, also where the phone is told to stay upright. It is upright again when the page goes.
struct Turning: ViewModifier {
    @Binding var isOnItsSide: Bool
    /// A tablet and a computer stand as they stand.
    static var isPossible: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    func body(content: Content) -> some View {
        content
            .onChange(of: isOnItsSide, initial: true) { _, now in turn(now) }
            .onDisappear { if isOnItsSide { turn(false) } }
    }

    private func turn(_ isOnItsSide: Bool) {
        guard Self.isPossible, isOnItsSide || Ways.allowed == .landscape else { return }
        Ways.allowed = isOnItsSide ? .landscape : .portrait
        guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState != .background }) else { return }
        // A page that lies over another one is asked first.
        var page = scene.keyWindow?.rootViewController
        while let here = page {
            here.setNeedsUpdateOfSupportedInterfaceOrientations()
            page = here.presentedViewController
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: Ways.allowed)) { _ in }
        guard !isOnItsSide else { return }
        // Upright again, it follows the phone as before.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if Ways.allowed == .portrait { Ways.allowed = .allButUpsideDown }
        }
    }
}

/// The ways in which the app may stand. UIKit asks only the delegate of the app.
final class Ways: NSObject, UIApplicationDelegate {
    static var allowed = UIInterfaceOrientationMask.allButUpsideDown

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Turning.isPossible ? Self.allowed : .all
    }
}
