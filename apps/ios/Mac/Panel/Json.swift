import Foundation

/// A value of a settings file, whatever it is. The program checks it, and knows the names.
enum Json: Codable, Hashable, Sendable {
    case nothing, flag(Bool), number(Double), text(String), list([Json]), tree([String: Json])

    init(from decoder: any Decoder) throws {
        let given = try decoder.singleValueContainer()
        if given.decodeNil() { self = .nothing } else if let flag = try? given.decode(Bool.self) { self = .flag(flag) } else if let number = try? given.decode(Double.self) { self = .number(number) } else if let text = try? given.decode(String.self) { self = .text(text) } else if let list = try? given.decode([Json].self) { self = .list(list) } else { self = .tree(try given.decode([String: Json].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var given = encoder.singleValueContainer()
        switch self {
        case .nothing: try given.encodeNil()
        case .flag(let flag): try given.encode(flag)
        // Settings that count want a whole number.
        case .number(let number): if let whole = Int(exactly: number) { try given.encode(whole) } else { try given.encode(number) }
        case .text(let text): try given.encode(text)
        case .list(let list): try given.encode(list)
        case .tree(let tree): try given.encode(tree)
        }
    }

    subscript(path: [String]) -> Json {
        get { path.reduce(self) { inside, name in inside.tree[name] ?? .nothing } }
        set {
            guard let first = path.first else { return self = newValue }
            var tree = tree
            tree[first, default: .nothing][Array(path.dropFirst())] = newValue
            if newValue == .nothing, path.count == 1 { tree[first] = nil }
            self = .tree(tree)
        }
    }

    var tree: [String: Json] { if case .tree(let tree) = self { tree } else { [:] } }
    var list: [Json] { if case .list(let list) = self { list } else { [] } }
    var texts: [String] { list.map(\.text) }
    var text: String { if case .text(let text) = self { text } else { "" } }
    var flag: Bool { self == .flag(true) }
    var number: Double? { if case .number(let number) = self { number } else { nil } }

    static func texts(_ texts: [String]) -> Json { .list(texts.map(Json.text)) }
}
