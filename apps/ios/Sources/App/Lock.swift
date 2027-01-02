import LocalAuthentication
import MisotoMotion
import MisotoTheme
import SwiftUI

/// Keeps the app shut until the owner of the phone is there. What it can do to their machines is worth that.
@MainActor @Observable
final class Lock {
    static let isOnKey = "locks"
    private(set) var isShut: Bool
    private var isAsking = false
    @ObservationIgnored private let curtain = Curtain()

    init() { isShut = UserDefaults.standard.bool(forKey: Self.isOnKey) }

    private var isOn: Bool { UserDefaults.standard.bool(forKey: Self.isOnKey) }

    /// What the phone knows its owner by.
    static var means: (name: String, symbol: String)? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        return switch context.biometryType {
        case .faceID: ("Face ID", "faceid")
        case .touchID: ("Touch ID", "touchid")
        case .opticID: ("Optic ID", "opticid")
        default: (String(localized: "Passcode"), "lock.fill")
        }
    }

    /// Only somebody who can open it may turn it on or off.
    func turn(_ on: Bool) async {
        if await ask() { UserDefaults.standard.set(on, forKey: Self.isOnKey) }
    }

    func change(to phase: ScenePhase) {
        switch phase {
        // Also what iOS shows among the open apps.
        case .inactive where isOn && !isAsking: curtain.close(for: self)
        case .background where isOn:
            isShut = true
            curtain.close(for: self)
        case .active: if isShut, isOn { open() } else if !isAsking { curtain.open() }
        default: break
        }
    }

    func open() {
        curtain.close(for: self)
        Task { if await ask() { isShut = false; curtain.open() } }
    }

    private func ask() async -> Bool {
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        #if DEBUG
            if Fixture.says("who is there") { return true }
        #endif
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Open Touchstone"))) ?? false
    }
}

struct LockPage: View {
    var lock: Lock
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 28) {
                Canvas { context, size in Blades.draw(in: context, size: size, turn: 0, apart: 0, colour: theme.accent) }.frame(width: 84, height: 84)
                if lock.isShut { Button("Open", systemImage: Lock.means?.symbol ?? "lock.fill") { lock.open() }.buttonStyle(.glass).font(.app(.headline)) }
            }
        }
        .ignoresSafeArea()
    }
}
