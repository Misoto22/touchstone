import SwiftUI

/// What a page knows of the text on it, and what it wants of it. `Mac/TextGlass.swift` and `Phone/TextGlass.swift` show it.
@MainActor @Observable
final class TextDesk {
    let search = PageSearch()
    /// The line that the next letter goes to, from one.
    var line = 1
    var lines = 1
    @ObservationIgnored weak var surface: (any TextSurface)?
    /// The line that somebody came for, until it was shown.
    @ObservationIgnored var wanted: Int?
    @ObservationIgnored private var found: [NSRange] = []
    /// No page shows more places than these.
    private static let most = 10_000

    init() {
        search.seek = { [weak self] in self?.seek($0) }
        search.show = { [weak self] in self?.show($0) }
    }

    func go(to line: Int) {
        guard let surface else { wanted = line; return }
        surface.show(line: min(max(line, 1), lines))
    }

    func allowReplacing(_ isAllowed: Bool) {
        guard isAllowed != (search.replace != nil) else { return }
        search.replace = isAllowed ? { [weak self] in self?.replace(with: $0, all: $1) } : nil
    }

    /// Some words were written, and what was found stands elsewhere now.
    func changed() { if search.isOpen, !search.words.isEmpty { seek(search.words, isShown: false) } }

    private func seek(_ words: String, isShown: Bool = true) {
        guard let surface else { return }
        found = []
        if !words.isEmpty {
            let text = surface.words as NSString
            var rest = NSRange(location: 0, length: text.length)
            while rest.length > 0, found.count < Self.most {
                let next = text.range(of: words, options: [.caseInsensitive], range: rest)
                guard next.location != NSNotFound else { break }
                found.append(next)
                rest = NSRange(location: NSMaxRange(next), length: text.length - NSMaxRange(next))
            }
        }
        surface.mark(found)
        let near = surface.selection.location
        if isShown { search.found(found.count, near: found.firstIndex { $0.location >= near } ?? 0) } else { search.stands(found.count) }
    }

    private func show(_ at: Int) { if found.indices.contains(at) { surface?.show(found[at]) } }

    private func replace(with words: String, all: Bool) {
        guard let surface, !found.isEmpty else { return }
        surface.put(words, in: all ? found : [found[min(search.at, found.count - 1)]])
        seek(search.words)
    }
}

/// What both systems do with a text.
@MainActor
protocol TextSurface: AnyObject {
    var words: String { get }
    var selection: NSRange { get }
    func mark(_ places: [NSRange])
    func show(_ place: NSRange)
    func show(line: Int)
    /// As if its owner had written it, so that it can be taken back.
    func put(_ words: String, in places: [NSRange])
}

extension Look {
    /// Points of the letters in a file.
    static var codeSize: CGFloat { CGFloat(13).scaled(like: .footnote) * chosen.size.share }
}
