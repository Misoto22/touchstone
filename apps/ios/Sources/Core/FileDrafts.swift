import CryptoKit
import Foundation

/// What was written into a file and not saved, kept on this device until it is.
struct FileDrafts: Sendable {
    var folder: URL

    struct Draft: Codable, Equatable, Sendable {
        /// The version that it was written into.
        var tag: String
        var text: String
    }

    func read(_ key: FileKey) -> Draft? { (try? Data(contentsOf: file(key))).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) } }

    /// Nil takes it away.
    func keep(_ draft: Draft?, of key: FileKey) {
        guard let draft, let data = try? JSONEncoder().encode(draft) else {
            try? FileManager.default.removeItem(at: file(key))
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func forget() { try? FileManager.default.removeItem(at: folder) }

    private func file(_ key: FileKey) -> URL {
        let place = switch key.of {
        case .session(let talk): "\(talk.machine) \(talk.provider) \(talk.id)"
        case .checkout(let machine, let folder): "\(machine) \(folder)"
        }
        let name = SHA256.hash(data: Data("\(place)\n\(key.path)".utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".json")
    }
}
