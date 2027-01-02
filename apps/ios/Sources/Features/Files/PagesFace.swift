import MisotoTheme
import PDFKit
import SwiftUI

/// A PDF: its pages one below the other, with the number of the one in sight and how large it is.
struct PagesFace: View {
    var data: Data
    var search: PageSearch
    @State private var desk = PagesDesk()
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Group {
            if desk.isLocked { EmptyScene("This PDF has a password", systemImage: "lock.doc", description: Text("It can be opened in another app.")).frame(maxHeight: .infinity) } else if desk.isBroken {
                EmptyScene("This is no PDF that can be read", systemImage: "doc.questionmark").frame(maxHeight: .infinity)
            } else { Hosted(make: { desk.view }) }
        }
        .overlay(alignment: .bottom) { if desk.count > 0 { foot.padding(.bottom, 12) } }
        .task(id: data) { await desk.open(data, search) }
    }

    private var foot: some View {
        HStack(spacing: 2) {
            sign("Smaller", "minus.magnifyingglass") { desk.zoom(by: 1 / 1.25) }
            Text("\(desk.page) of \(desk.count)").font(.app(.footnote, .medium)).monospacedDigit().foregroundStyle(theme.ink).contentTransition(.numericText()).frame(minWidth: 76)
            sign("Larger", "plus.magnifyingglass") { desk.zoom(by: 1.25) }
        }
        .padding(.horizontal, 4).floats(in: .capsule).animation(Moves.choice, value: desk.page)
    }

    private func sign(_ name: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action).labelStyle(.iconOnly).buttonStyle(.plain).font(.app(.footnote, .medium)).foregroundStyle(theme.secondaryInk).frame(width: 36, height: 34).contentShape(.rect)
    }
}

@MainActor @Observable
final class PagesDesk {
    @ObservationIgnored let view = PDFView()
    private(set) var page = 1
    private(set) var count = 0
    private(set) var isLocked = false
    private(set) var isBroken = false
    @ObservationIgnored private var found: [PDFSelection] = []
    @ObservationIgnored private var seeking: Task<Void, Never>?

    init() {
        (view.autoScales, view.displayMode, view.displayDirection, view.backgroundColor) = (true, .singlePageContinuous, .vertical, .clear)
        view.pageBreakMargins.bottom = 12
    }

    func open(_ data: Data, _ search: PageSearch) async {
        guard let document = PDFDocument(data: data) else { return isBroken = true }
        (isLocked, isBroken) = (document.isLocked, false)
        guard !document.isLocked else { return }
        let before = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = document
        if let before, let same = document.page(at: min(before, document.pageCount - 1)) { view.go(to: same) }
        count = document.pageCount
        search.seek = { [weak self, weak search] in self?.seek($0, search) }
        search.show = { [weak self] in self?.show($0) }
        for await _ in NotificationCenter.default.notifications(named: .PDFViewPageChanged, object: view).map({ _ in () }) { page = view.currentPage.map { document.index(for: $0) + 1 } ?? 1 }
    }

    func zoom(by share: CGFloat) { view.scaleFactor = min(max(view.scaleFactor * share, view.minScaleFactor), view.maxScaleFactor) }

    /// Page by page, so that the window goes on in between.
    private func seek(_ words: String, _ search: PageSearch?) {
        seeking?.cancel()
        (found, view.highlightedSelections) = ([], nil)
        guard !words.isEmpty, let document = view.document else { return search?.stands(0) ?? () }
        seeking = Task {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            var all: [PDFSelection] = []
            for at in 0..<document.pageCount {
                guard !Task.isCancelled, all.count < 2_000 else { break }
                guard let page = document.page(at: at), let text = page.string as NSString? else { continue }
                var rest = NSRange(location: 0, length: text.length)
                while rest.length > 0 {
                    let next = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: rest)
                    guard next.location != NSNotFound else { break }
                    if let place = page.selection(for: next) { place.color = .systemYellow; all.append(place) }
                    rest = NSRange(location: NSMaxRange(next), length: text.length - NSMaxRange(next))
                }
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            (found, view.highlightedSelections) = (all, all)
            search?.found(all.count)
        }
    }

    private func show(_ at: Int) {
        guard found.indices.contains(at) else { return }
        view.setCurrentSelection(found[at], animate: true)
        view.scrollSelectionToVisible(nil)
    }
}
