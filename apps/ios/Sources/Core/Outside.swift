import Foundation

// What the pages ask of shops, websites and clouds besides what the core has worked out already.

extension Deployed: Identifiable { public var id: String { "\(repository) \(environment) \(service) \(machine)" } }
extension DeployedService: Identifiable { public var id: String { name } }

extension StoreApp: Identifiable { var page: URL? { URL(string: "https://appstoreconnect.apple.com/apps/\(id)") } }
extension StoreAppStop: Identifiable { public var id: StoreAppStation { station } }
extension StoreAppGroup: Identifiable { public var id: String { "\(name) \(isInternal)" } }
extension StoreAppBuild: Identifiable {
    public var id: String { "\(platform) \(version) \(number)" }
    var label: String { version.isEmpty ? "(\(number))" : "\(version) (\(number))" }
}

extension Website: Identifiable {
    public var id: String { host }
    var url: URL? { URL(string: "https://\(host)") }
}
extension WebsiteTop: Identifiable { public var id: String { name } }
extension WebsiteSitemap: Identifiable { public var id: String { path } }
extension WebsiteReadableReader: Identifiable { public var id: String { agent } }
extension WebsiteReadable { func has(_ point: WebsitePoint) -> Bool { points.contains(point) } }

extension CloudflarePlan: Identifiable {
    public var id: String { "\(name) \(domain)" }
    var isMonthly: Bool { every == "monthly" }
}
extension CloudflareMeter: Identifiable {}
extension CloudflareBill: Identifiable { public var id: String { account } }
extension CloudflareAlert: Identifiable { public var id: String { "\(kind) \(target) \(name)" } }
extension CloudflareWorker: Identifiable {}
extension CloudflareSite: Identifiable {}
extension CloudflareIssue: Identifiable {}
