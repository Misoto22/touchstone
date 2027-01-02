import MisotoFoundation
import SwiftUI

/// The icons of the projects, each read once for as long as the app runs.
@MainActor @Observable
final class ProjectIcons {
    private(set) var found: [String: CGImage] = [:]
    /// The colours of those that have one.
    private(set) var tones: [String: IconTone] = [:]
    /// Those that the owner chose, by the name of a project or folder in lower case. They come first.
    private(set) var own: [String: Own] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var looked = Date.distantPast

    struct Own {
        /// What the service calls this picture. Another one has another word.
        var mark: String
        var icon: CGImage
        var tone: IconTone?
    }

    func icon(of name: String, in repositories: [String]) -> CGImage? { own[name.lowercased()]?.icon ?? repositories.lazy.compactMap { self.found[$0] }.first }
    func tone(of name: String, in repositories: [String]) -> IconTone? {
        if let own = own[name.lowercased()] { own.tone } else { repositories.lazy.compactMap { self.tones[$0] }.first }
    }

    /// Reads which ones were chosen, here or on another phone, at most once a minute.
    func readOwn(from client: Client, atOnce: Bool = false) async {
        guard atOnce || looked.timeIntervalSinceNow < -60 else { return }
        looked = .now
        guard let marks = try? await client.ownIcons() else { return }
        for (name, mark) in marks where own[name]?.mark != mark {
            guard let data = try? await client.picture(.ownIcon(name: name)), let (icon, tone) = await Self.decode(data) else { continue }
            withAnimation(Moves.light) { own[name] = Own(mark: mark, icon: icon, tone: tone) }
        }
        let gone = own.keys.filter { marks[$0] == nil }
        if !gone.isEmpty { withAnimation(Moves.light) { for name in gone { own[name] = nil } } }
    }
    /// Pixels: the largest tile, at three to a point.
    private nonisolated static let most = 180
    /// Seconds between two tries. The service may still be waiting for GitHub.
    private static let pauses = [4, 10, 30]

    /// Asks for them apart from the view that shows them, which may be gone before they come.
    func want(_ repositories: [String], from client: Client) {
        for repository in repositories where found[repository] == nil { Task { await read(repository, from: client) } }
    }

    /// Without an icon, or with one that cannot be read, the tile keeps its letter.
    func read(_ repository: String, from client: Client, pauses: [Int] = pauses) async {
        guard asked.insert(repository).inserted else { return }
        for pause in pauses + [0] {
            do {
                if let data = try await client.picture(.icon(repository: repository)), let (icon, tone) = await Self.decode(data) {
                    withAnimation(Moves.light) { (found[repository], tones[repository]) = (icon, tone) }
                }
                return
            } catch {
                // Cut short because the page went away: the next one asks again.
                guard pause > 0 else { break }
                do { try await Task.sleep(for: .seconds(pause)) } catch { break }
            }
        }
        asked.remove(repository)
    }

    /// For a menu, which takes a picture as large as it is. A letter in a square where the project has none.
    func small(_ repository: String) -> Image {
        let name = repository.split(separator: "/").last.map(String.init) ?? ""
        guard let icon = icon(of: name, in: [repository]) else {
            let first = name.first?.lowercased() ?? ""
            return Image(systemName: first.range(of: "[a-z]", options: .regularExpression) == nil ? "app" : "\(first).square")
        }
        return Image(menu: icon)
    }

    @concurrent private nonisolated static func decode(_ data: Data) async -> (CGImage, IconTone?)? {
        ImageDownsampler.downsample(data: data, maxPixelSize: most).map { ($0, IconTone($0)) }
    }
}
