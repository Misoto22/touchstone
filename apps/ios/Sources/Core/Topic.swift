import Foundation

/// A question about keeping projects running. Each has a page for all projects and one for each.
enum Topic: String, CaseIterable, Codable { case checks, security, packages, releases }

extension Topic {
    /// How many things there are to do about it.
    func count(_ place: Repository) -> Int {
        switch self {
        case .checks: place.failing.count
        case .security: place.holes.count
        case .packages: place.outdated
        case .releases: place.unreleased > 0 ? 1 : 0
        }
    }
}
