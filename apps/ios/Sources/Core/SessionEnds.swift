import CryptoKit
import Foundation

/// The ends of the sessions that were read last, so that a page opens with words on it.
struct SessionEnds: Sendable {
    var folder: URL
    private static let most = 40

    func read(_ talk: TalkKey) -> Data? { try? Data(contentsOf: file(talk)) }

    func keep(_ body: Data, of talk: TalkKey) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? body.write(to: file(talk), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let kept = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard kept.count > Self.most else { return }
        let dated = kept.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for (old, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.most) { try? files.removeItem(at: old) }
    }

    func forget() { try? FileManager.default.removeItem(at: folder) }

    private func file(_ talk: TalkKey) -> URL {
        let name = SHA256.hash(data: Data("\(talk.machine) \(talk.provider) \(talk.id)".utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".json")
    }
}
