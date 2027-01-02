import MisotoComponents
import MisotoTheme
import SwiftUI

/// What a project is made of, one by one: its app, its web page, its server. Nothing for one that is a single thing.
struct ProjectParts: View {
    var project: Project
    var at: Date

    var body: some View {
        let parts = project.parts
        if parts.count > 1 {
            RowSection("Components", note: Text("\(parts.count) parts")) {
                ForEach(parts) { ProjectPartRow(project: project, part: $0, at: at) }
            }
        }
    }
}

/// One part: what it is made with and where, and on the page of all of them what changed in it last.
struct ProjectPartRow: View {
    var project: Project
    var part: ProjectPart
    var at: Date
    var isShort = false

    var body: some View {
        if let url = part.url { Link(destination: url) { row }.buttonStyle(Pressable()) } else { row }
    }

    private var row: some View {
        let each = part
        return Row(title: project.name(of: each), way: part.url == nil ? .nowhere : .on) {
            TechIcon(name: each.part.tech, symbol: each.part.kind.symbol)
        } detail: {
            VStack(alignment: .leading, spacing: 2) {
                facts(each).oneLine()
                if !isShort, let changed = each.part.changed { Text(verbatim: Headline(changed.title).words).oneLine() }
                if !isShort, each.part.holes > 0 {
                    Sign(Text("\(each.part.holes) packages with a serious hole"), "exclamationmark.shield.fill", .red)
                }
            }
        } end: {
            if let changed = each.part.changed { When(date: changed.at, at: at) }
        } under: {
        }
    }

    /// What it is made with, and where it is.
    private func facts(_ each: ProjectPart) -> Text {
        let folder = each.part.folders.first { !$0.isEmpty }
        let place = folder ?? (project.repositories.count > 1 ? each.repository.name : nil)
        let facts = [each.part.tech, place ?? ""].filter { !$0.isEmpty }
        return Text(verbatim: facts.joined(separator: " · "))
    }
}

struct ProjectPart: Identifiable, Hashable {
    var repository: Repository
    var part: DevelopmentPart

    var id: String { "\(repository.id) \(part.kind) \(part.folders.joined(separator: " "))" }
    /// The last of the names on the way to it, or the repository's.
    fileprivate var folder: String { part.folders.first?.split(separator: "/").last.map(String.init) ?? repository.name }
    /// Its folder on GitHub.
    var url: URL? { URL(string: "https://github.com/\(repository.repository)/tree/HEAD/\(part.folders.first ?? "")") }
}

extension Project {
    /// What a part is called. Where it has several of a kind, each also by what it is for, which its folder tells, or else its repository.
    func name(of one: ProjectPart) -> Text {
        let alike = parts.filter { $0.part.kind == one.part.kind && $0.id != one.id }
        guard !alike.isEmpty else { return one.part.name }
        let word = alike.contains { $0.folder == one.folder } ? one.repository.name : one.folder
        switch word.lowercased() {
        case "web", "site", "website", "www", "landing": return Text("Website")
        case "console", "admin", "dashboard", "backoffice": return Text("Admin console")
        default: return Text("\(one.part.name) · \(word)")
        }
    }

    var parts: [ProjectPart] { repositories.flatMap { place in (place.development?.parts ?? []).map { ProjectPart(repository: place, part: $0) } } }

    /// What it is made with: of each part, or else the language GitHub counts most of.
    var techs: [String] {
        let all = repositories.flatMap { place -> [String] in
            let found = (place.development?.parts ?? []).filter { $0.kind != .infra && $0.kind != .docs }.map(\.tech).filter { !$0.isEmpty }
            return found.isEmpty ? [place.development?.language ?? ""] : found
        }
        return all.reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
    }
}

extension DevelopmentPart {
    /// A core is called after what it is written in: "Rust core".
    fileprivate var name: Text { kind == .core && !tech.isEmpty ? Text("\(tech) core") : Text(kind.title) }
}

extension DevelopmentPartKind {
    var title: LocalizedStringResource {
        switch self {
        case .ios: "iOS app"
        case .mac: "Mac app"
        case .web: "Web"
        case .server: "Server"
        case .core: "Core"
        case .infra: "Deployment"
        case .docs: "Docs"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .ios: "iphone"
        case .mac: "macbook"
        case .web: "globe"
        case .server: "server.rack"
        case .core: "gearshape.2"
        case .infra: "shippingbox"
        case .docs: "book"
        case .other: "square.stack.3d.up"
        }
    }
}
