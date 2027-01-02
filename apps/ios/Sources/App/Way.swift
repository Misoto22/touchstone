import SwiftUI

/// The pages that lead to each other: those of the open part of the app, those of a pane beside it, or those in a window of their own.
/// A phone has the first only.
enum Way: Hashable {
    case part, pane(Int), window(TalkKey)
    /// It stands beside the open part.
    var isPane: Bool { if case .pane = self { true } else { false } }
}

extension EnvironmentValues {
    /// Where this page stands, so that what it opens opens there.
    @Entry var way = Way.part
}

extension AppModel {
    /// All of it, the page in front at the end. Nothing leads to the first page of a part, so that one is not in it.
    subscript(way: Way) -> [Place] {
        get {
            switch way {
            case .part: paths[tab] ?? []
            case .pane(let id): desk[id]
            case .window(let key): own[key] ?? []
            }
        }
        set {
            switch way {
            case .part: paths[tab] = newValue
            case .pane(let id): desk[id] = newValue
            case .window(let key): own[key] = newValue
            }
        }
    }

    /// The pages that the keys go to.
    var front: Way { window.map(Way.window) ?? side }

    /// The session that is open there, also under its changes.
    func session(in way: Way) -> TalkKey? {
        self[way].lazy.reversed().compactMap { switch $0 { case .session(let key), .changes(let key), .files(.session(let key)), .file(.session(let key), _, _): key; default: nil } }.first
    }

    /// Somebody has it in front of them now.
    func isOpen(_ key: TalkKey) -> Bool { own[key] != nil || ([.part] + desk.ways).contains { self[$0].last == .session(key) } }

    /// The page is done. One that began its pane stays, since there is nothing to go back to.
    func leave(_ place: Place, of way: Way) {
        if self[way].last == place, way == .part || self[way].count > 1 { self[way].removeLast() }
    }

    /// Lies over the page it is about, and is gone again with the same button.
    func turnChanges(of key: TalkKey, in way: Way) {
        if self[way].last == .changes(key) { leave(.changes(key), of: way) } else { self[way].append(.changes(key)) }
    }
}
