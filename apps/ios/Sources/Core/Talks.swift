import Foundation

// What the pages ask of sessions, models and rules besides what the core has worked out already.

extension TalksPlace: Identifiable { public var id: String { machine } }
extension TalksPlaceProgram: Identifiable { var canWork: Bool { isInstalled && isSignedIn } }
extension TalksPlaceFolder: Identifiable { public var id: String { folder } }
extension TalksWaiting: Identifiable {}

extension Talk: Identifiable {
    var key: TalkKey { TalkKey(machine: machine, provider: provider, id: id) }
    var at: Date { Date(timeIntervalSince1970: updated) }
    /// It goes on only with an answer of its owner.
    var asks: Bool { isAsking == true }
    var isBusy: Bool { isRunning || isElsewhere && Date.now.timeIntervalSince(at) < 90 }
}

extension Provider: Identifiable {}
extension ProviderAccount: Identifiable {}
extension ProviderModel: Identifiable { public var id: String { name } }
extension ProviderThere: Identifiable { public var id: String { machine } }

extension UsageSum: Identifiable {}

extension UsageSums {
    /// The largest first. By tokens they are so already.
    func of(_ side: UsageSide, by measure: UsageMeasure = .tokens) -> [UsageSum] {
        measure == .tokens ? of(side) : of(side).sorted { ($1.cost, $0.id) < ($0.cost, $1.id) }
    }

    private func of(_ side: UsageSide) -> [UsageSum] {
        switch side {
        case .provider: providers
        case .model: models
        case .project: projects
        }
    }

    func total(_ measure: UsageMeasure) -> Double { measure == .tokens ? Double(tokens) : cost }
}

extension UsageSum {
    func amount(_ measure: UsageMeasure) -> Double { measure == .tokens ? Double(tokens) : cost }
    func days(_ measure: UsageMeasure) -> [Double] { measure == .tokens ? dayTokens : dayCosts }
}

extension ConventionsStray: Identifiable { public var id: String { "\(project) \(kind) \(machine) \(what)" } }

extension Rules {
    /// A path or a name as it would come out.
    static func example(_ form: String, project: String = "shop", repository: String = "shop-web", root: String = "~/code") -> String {
        rulesExample(form: form, project: project, repository: repository, root: root)
    }
}

extension RunnersRoute: Identifiable { public var id: String { name } }
extension RunnersPlace: Identifiable {
    public var id: String { repository }
    var name: String { repository.split(separator: "/").last.map(String.init) ?? repository }
}
extension RunnersPool: Identifiable { public var id: String { "\(scope) \(kind)" } }
extension RunnersHost: Identifiable { public var id: String { host } }

extension Usage {
    /// How the service writes a day.
    static let dayStyle = Date.ISO8601FormatStyle().year().month().day()
}

extension TalkKey: Codable {
    private enum CodingKeys: String, CodingKey { case machine, provider, id }

    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(machine: try box.decode(String.self, forKey: .machine), provider: try box.decode(String.self, forKey: .provider), id: try box.decode(String.self, forKey: .id))
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(machine, forKey: .machine)
        try box.encode(provider, forKey: .provider)
        try box.encode(id, forKey: .id)
    }
}

/// Written down with the pages that are open.
extension FilesOf: Codable {
    private enum Key: String, CodingKey { case talk, machine, folder }

    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        self = if let talk = try box.decodeIfPresent(TalkKey.self, forKey: .talk) { .session(talk: talk) } else {
            .checkout(machine: try box.decode(String.self, forKey: .machine), folder: try box.decode(String.self, forKey: .folder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        switch self {
        case .session(let talk): try box.encode(talk, forKey: .talk)
        case .checkout(let machine, let folder):
            try box.encode(machine, forKey: .machine)
            try box.encode(folder, forKey: .folder)
        }
    }
}
