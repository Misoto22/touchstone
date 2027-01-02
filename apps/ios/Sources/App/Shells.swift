import MisotoFoundation
import SwiftUI

/// What is around the screens of the simulators: the real devices, each read once for as long as the app runs.
@MainActor @Observable
final class Shells {
    private(set) var found: [String: CGImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    /// Pixels of the longer side, as the service draws them.
    private nonisolated static let most = 1200

    func picture(of shell: Shell?) -> CGImage? { shell.flatMap { found[key($0)] } }

    /// Apart from the view that shows it, which may be gone before it comes.
    func want(_ shell: Shell, from client: Client) {
        let key = key(shell)
        guard asked.insert(key).inserted else { return }
        Task {
            guard let data = try? await client.picture(.shell(model: shell.model, mark: shell.mark)), let picture = await Self.decode(data) else {
                asked.remove(key)
                return
            }
            withAnimation(Moves.light) { found[key] = picture }
        }
    }

    private func key(_ shell: Shell) -> String { "\(shell.model)-\(shell.mark)" }

    @concurrent private nonisolated static func decode(_ data: Data) async -> CGImage? { ImageDownsampler.downsample(data: data, maxPixelSize: most) }
}
