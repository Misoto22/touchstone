import SwiftUI

/// The names of all files of a folder, and which of its folders are open.
@MainActor @Observable
final class FileFolder {
    let of: FilesOf
    private(set) var tree: FileTree?
    private(set) var trouble: Trouble?
    /// The lines of the tree, those that are different, or what was found.
    private(set) var rows: [FileEntry] = []
    private(set) var changes = 0
    var words = "" { didSet { if words != oldValue { list() } } }
    var showsChanges = false { didSet { list() } }
    @ObservationIgnored private var open: Set<String> = []
    @ObservationIgnored private var isReading = false
    /// So many can be looked through. Who wants another one writes a letter more.
    private static let most = 200

    init(of: FilesOf) { self.of = of }

    var isSought: Bool { !words.trimmingCharacters(in: .whitespaces).isEmpty }

    func read(_ client: Client?) async {
        guard let client, !isReading else { return }
        isReading = true
        defer { isReading = false }
        do {
            if let new = try await client.names(of: of, tag: tree?.tag()) {
                let isFirst = tree == nil
                (tree, changes) = (new, new.changed().count)
                if changes == 0 { showsChanges = false }
                withAnimation(isFirst ? nil : Moves.news) { list() }
            }
            trouble = nil
        } catch let problem as Trouble { trouble = problem } catch {}
    }

    func turn(_ folder: String) {
        if open.remove(folder) == nil { open.insert(folder) }
        withAnimation(Moves.room) { list() }
    }

    /// Opens the folders on the way to a file.
    func lead(to path: String) {
        guard let tree else { return }
        open.formUnion(tree.way(path: path))
        list()
    }

    private func list() {
        guard let tree else { return }
        rows = isSought ? tree.sought(words: words, most: Self.most) : showsChanges ? tree.changed() : tree.rows(open: Array(open))
    }
}
