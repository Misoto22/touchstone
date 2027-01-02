import SwiftUI
import Synchronization

/// How the app looks on this phone, as its owner chose.
struct Look: Hashable, Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case system, light, dark
    }

    enum Face: String, CaseIterable, Sendable {
        case touchstone, system, rounded, serif

        /// Nil: the app's own.
        var design: Font.Design? { switch self { case .touchstone: nil; case .system: .default; case .rounded: .rounded; case .serif: .serif } }
    }

    /// On top of the text size of iOS.
    enum Size: String, CaseIterable, Sendable {
        case small, usual, large, larger

        var share: CGFloat { switch self { case .small: 0.92; case .usual: 1; case .large: 1.1; case .larger: 1.2 } }
    }

    var mode = Mode.system, face = Face.touchstone, size = Size.usual

    private static let held = Mutex(read())
    static var chosen: Look { held.withLock { $0 } }

    /// Keeps it. Pages that are there keep their fonts until they are made anew.
    @MainActor
    func choose() {
        let store = UserDefaults.standard
        store.set(mode.rawValue, forKey: "look.mode")
        store.set(face.rawValue, forKey: "look.face")
        store.set(size.rawValue, forKey: "look.size")
        Self.held.withLock { $0 = self }
        Self.colour()
    }

    private static func read() -> Look {
        let store = UserDefaults.standard
        func value<Choice: RawRepresentable<String>>(_ key: String, _ usual: Choice) -> Choice { store.string(forKey: "look.\(key)").flatMap(Choice.init) ?? usual }
        return Look(mode: value("mode", .system), face: value("face", .touchstone), size: value("size", .usual))
    }
}
