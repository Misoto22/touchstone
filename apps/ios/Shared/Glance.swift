import Foundation

/// What the widget shows: how the projects stood when the app last read them. The app writes it, in its own words.
struct Glance: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable, Identifiable {
        var project: String
        var words: String
        /// It waits for a decision, and nothing is broken.
        var isCalm: Bool

        var id: String { project }
    }

    /// When GitHub told the oldest of it.
    var at: Date
    /// Projects that need their owner. `items` has the first of them.
    var needing: Int
    var working: Int
    /// Projects of which not everything is known.
    var unknown: Int
    var items: [Item]
}

/// Where the app and its widget both can look. Files there open once the phone was unlocked after it started.
enum SharedFolder {
    private static let group = "group.com.misoto22.touchstone"

    /// Without the group, as in a build that is not signed, only the app itself has it.
    private static var place: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? .applicationSupportDirectory
    }

    static func read(_ name: String, in folder: URL? = nil) -> Data? { try? Data(contentsOf: (folder ?? place).appending(path: name)) }

    /// A folder in it, for what can be read anew at any time, so that it has no place in a backup.
    static func inner(_ name: String, in folder: URL? = nil) -> URL {
        var inner = (folder ?? place).appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? inner.setResourceValues(values)
        return inner
    }

    /// Nil takes the file away.
    static func write(_ data: Data?, _ name: String, in folder: URL? = nil) {
        let folder = folder ?? place
        var file = folder.appending(path: name)
        guard let data else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // It can be read anew at any time, so it has no place in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }
}

/// What `touchstone setup` shows as a code: the address of a computer.
enum ComputerLink {
    /// What a camera read, where it is such a code.
    static func address(in text: String) -> String? { URL(string: text).flatMap(address) }

    static func address(_ url: URL) -> String? {
        guard url.scheme == ProjectLink.scheme, url.host() == "connect" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "to" }?.value
    }
}

/// The address of a project's page, for the widget.
enum ProjectLink {
    static let scheme = "touchstone"

    static func url(_ project: String) -> URL? {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.queryItems) = (scheme, "project", [URLQueryItem(name: "name", value: project)])
        return parts.url
    }

    static func project(_ url: URL) -> String? {
        guard url.scheme == scheme, url.host() == "project" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
    }
}
