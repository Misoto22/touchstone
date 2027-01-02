import AppKit
import MisotoTheme
import SwiftUI

/// The text of a file with the numbers of its lines, to read and to write in. Only what is in sight is laid out and has its colours,
/// so that a file of twenty thousand lines scrolls like one of twenty. `Phone/TextGlass.swift` has the same for iOS.
struct TextGlass: NSViewRepresentable {
    var file: OpenFile
    var desk: TextDesk
    /// Of the words that are to stand there.
    var edition: Int
    var isWritten: Bool
    var wraps: Bool
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context _: Context) -> TextPane { TextPane(desk: desk) }

    static func dismantleNSView(_ pane: TextPane, coordinator _: ()) { pane.leave() }

    func updateNSView(_ pane: TextPane, context _: Context) {
        pane.show(file, isWritten: isWritten, wraps: wraps)
        pane.dress(scheme)
    }
}

final class TextPane: NSView, NSTextViewDelegate, TextSurface {
    private let desk: TextDesk
    private let scroll = NSScrollView()
    private let page: CodePage
    private let numbers = LineNumbers()
    private let stretches = Stretches()
    private var lines = LineStarts()
    private var file: OpenFile?
    private var edition = -1
    private var isPlaced = false
    private var wraps: Bool?
    private var scheme: ColorScheme?
    private var marked: [NSRange] = []
    /// Of this file alone: what was written elsewhere in the window stays as it is.
    private let undoing = UndoManager()

    private static let style: NSParagraphStyle = {
        let style = NSMutableParagraphStyle(), size = Look.codeSize
        style.lineSpacing = (size * 0.45).rounded()
        style.tabStops = []
        style.defaultTabInterval = NSFont.monospacedSystemFont(ofSize: size, weight: .regular).maximumAdvancement.width * 4
        return style
    }()

    init(desk: TextDesk) {
        self.desk = desk
        // The older of the two ways to lay out text: it takes colours without laying out anything again.
        let storage = NSTextStorage(), layout = NSLayoutManager(), room = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(room)
        page = CodePage(frame: .zero, textContainer: room)
        super.init(frame: .zero)
        page.delegate = self
        (page.isRichText, page.allowsUndo, page.usesFontPanel, page.usesFindBar, page.isContinuousSpellCheckingEnabled, page.drawsBackground) = (false, true, false, false, false, false)
        (page.isAutomaticQuoteSubstitutionEnabled, page.isAutomaticDashSubstitutionEnabled, page.isAutomaticTextReplacementEnabled, page.isAutomaticSpellingCorrectionEnabled) = (false, false, false, false)
        (page.isAutomaticLinkDetectionEnabled, page.isAutomaticDataDetectionEnabled, page.isGrammarCheckingEnabled, page.smartInsertDeleteEnabled) = (false, false, false, false)
        (page.textContainerInset, page.autoresizingMask, page.isVerticallyResizable) = (NSSize(width: 6, height: 10), [.width], true)
        (page.minSize, page.maxSize) = (.zero, NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        page.font = .monospacedSystemFont(ofSize: Look.codeSize, weight: .regular)
        page.defaultParagraphStyle = Self.style
        page.setAccessibilityIdentifier("file text")
        (scroll.documentView, scroll.drawsBackground, scroll.hasVerticalScroller, scroll.hasHorizontalScroller, scroll.autohidesScrollers, scroll.scrollerStyle) = (page, false, true, true, true, .overlay)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentView.postsBoundsChangedNotifications = true
        numbers.page = page
        addSubview(scroll)
        addSubview(numbers)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        stretches.paint = { [weak self] in self?.paint($0) }
        desk.surface = self
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = numbers.width(for: lines.count)
        numbers.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = CGRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
        if let wanted = desk.wanted, bounds.height > 0, edition >= 0 {
            desk.wanted = nil
            show(line: wanted)
        } else if !isPlaced, bounds.height > 0, edition >= 0 {
            // The first time that it has a size, its height was still that of an empty page.
            page.sizeToFit()
            page.scroll(.zero)
        }
        isPlaced = bounds.height > 0 && edition >= 0
        moved()
    }

    // MARK: what stands on it

    func show(_ file: OpenFile, isWritten: Bool, wraps: Bool) {
        self.file = file
        file.surface = self
        page.isEditable = isWritten
        page.indent = file.text?.indent.map(Int.init)
        if wraps != self.wraps { wrap(wraps) }
        guard edition != file.edition, file.text != nil else { return }
        let isFirst = edition < 0
        edition = file.edition
        put(file.words, isFirst: isFirst)
    }

    func leave() { file?.leave(self) }

    private func put(_ words: String, isFirst: Bool) {
        guard let storage = page.textStorage, isFirst || page.string != words else { return }
        // Read again, it stays at the lines that were in sight.
        let top = scroll.contentView.bounds.origin, old = page.selectedRange()
        let look: [NSAttributedString.Key: Any] = [.font: page.font ?? .systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.style]
        storage.setAttributedString(NSAttributedString(string: words, attributes: look))
        page.typingAttributes = look
        undoing.removeAllActions()
        lines = LineStarts(words as NSString)
        (desk.lines, marked) = (lines.count, [])
        stretches.look(at: words, in: codeLanguage(name: file?.key.path ?? ""), isNew: true)
        page.setSelectedRange(NSRange(location: isFirst ? 0 : min(old.location, storage.length), length: 0))
        page.scroll(isFirst ? .zero : top)
        needsLayout = true
    }

    private func wrap(_ wraps: Bool) {
        self.wraps = wraps
        scroll.hasHorizontalScroller = !wraps
        page.isHorizontallyResizable = !wraps
        page.textContainer?.widthTracksTextView = wraps
        page.textContainer?.size = NSSize(width: wraps ? scroll.contentSize.width : CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if wraps { page.setFrameSize(NSSize(width: scroll.contentSize.width, height: page.frame.height)) }
        numbers.needsDisplay = true
    }

    /// Light or dark: what is drawn by hand is drawn again.
    func dress(_ scheme: ColorScheme) {
        guard scheme != self.scheme else { return }
        self.scheme = scheme
        page.insertionPointColor = .labelColor
        numbers.needsDisplay = true
    }

    private func paint(_ stretch: Stretches.Stretch) {
        guard let layout = page.layoutManager, NSMaxRange(stretch.place) <= layout.textStorage?.length ?? 0 else { return }
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: stretch.place)
        for mark in stretch.marks { if let colour = Self.inks[mark.tint] { layout.addTemporaryAttribute(.foregroundColor, value: colour, forCharacterRange: mark.place) } }
    }

    private static let inks: [CodeTint: NSColor] = [CodeTint.comment, .keyword, .text, .number, .name, .key].reduce(into: [:]) { $0[$1] = CodeInk.colour($1).map { NSColor($0) } }

    @objc private func moved() {
        guard let layout = page.layoutManager, let room = page.textContainer else { return }
        let seen = scroll.documentVisibleRect.offsetBy(dx: -page.textContainerOrigin.x, dy: -page.textContainerOrigin.y)
        // Some more than is in sight, so that what comes next has its colours already.
        let glyphs = layout.glyphRange(forBoundingRect: seen.insetBy(dx: 0, dy: -seen.height / 2), in: room)
        stretches.show(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        numbers.show(lines, current: desk.line)
    }

    // MARK: what is written

    func undoManager(for _: NSTextView) -> UndoManager? { undoing }

    func textDidChange(_: Notification) {
        let words = page.string, before = lines.count
        lines = LineStarts(words as NSString)
        if lines.count != before {
            desk.lines = lines.count
            needsLayout = true
        }
        stretches.look(at: words, in: codeLanguage(name: file?.key.path ?? ""), isNew: false)
        numbers.show(lines, current: desk.line)
        file?.wrote()
        desk.changed()
    }

    func textViewDidChangeSelection(_: Notification) {
        let line = lines.line(of: page.selectedRange().location) + 1
        guard line != desk.line else { return }
        desk.line = line
        numbers.show(lines, current: line)
    }

    // MARK: what the page wants of it

    var words: String { page.string }
    var selection: NSRange { page.selectedRange() }

    func mark(_ places: [NSRange]) {
        guard let layout = page.layoutManager, let length = layout.textStorage?.length else { return }
        if !marked.isEmpty { layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length)) }
        for place in places { layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.28), forCharacterRange: place) }
        marked = places
    }

    func show(_ place: NSRange) {
        page.setSelectedRange(place)
        page.scrollRangeToVisible(place)
        page.showFindIndicator(for: place)
    }

    func show(line: Int) {
        guard let layout = page.layoutManager, lines.starts.indices.contains(line - 1) else { return }
        let start = lines.starts[line - 1], end = line < lines.count ? lines.starts[line] - 1 : layout.textStorage?.length ?? start
        layout.ensureLayout(forCharacterRange: NSRange(location: start, length: max(end - start, 0)))
        let glyph = layout.glyphIndexForCharacter(at: start), there = layout.numberOfGlyphs > 0 ? layout.lineFragmentRect(forGlyphAt: min(glyph, layout.numberOfGlyphs - 1), effectiveRange: nil) : .zero
        page.scroll(NSPoint(x: 0, y: max(there.midY - scroll.contentSize.height / 3, 0)))
        page.setSelectedRange(NSRange(location: start, length: 0))
        if end > start { page.showFindIndicator(for: NSRange(location: start, length: end - start)) }
    }

    func put(_ words: String, in places: [NSRange]) {
        guard page.isEditable, page.shouldChangeText(inRanges: places.map { NSValue(range: $0) }, replacementStrings: places.map { _ in words }) else { return }
        page.textStorage?.beginEditing()
        // From the end, so that those before stay where they are.
        for place in places.reversed() { page.textStorage?.replaceCharacters(in: place, with: words) }
        page.textStorage?.endEditing()
        page.didChangeText()
    }
}

/// The page that the letters stand on. Tab and Return do what a programmer expects of them.
final class CodePage: NSTextView {
    /// Spaces of one step. Nil: a tab.
    var indent: Int?

    override func insertTab(_: Any?) { insertText(indent.map { String(repeating: " ", count: $0) } ?? "\t", replacementRange: selectedRange()) }

    override func insertNewline(_: Any?) {
        let text = string as NSString, line = text.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: selectedRange().location - line.location))
        insertText("\n" + before.prefix { $0 == " " || $0 == "\t" }, replacementRange: selectedRange())
    }
}

/// The numbers beside the lines, drawn for those that are in sight.
private final class LineNumbers: NSView {
    weak var page: NSTextView?
    private var lines = LineStarts()
    private var current = 1
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: Look.codeSize - 1.5, weight: .regular)

    override var isFlipped: Bool { true }

    func width(for count: Int) -> CGFloat { CGFloat(max(String(count).count, 2)) * 7.5 + 26 }

    func show(_ lines: LineStarts, current: Int) {
        (self.lines, self.current) = (lines, current)
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let page, let layout = page.layoutManager, let room = page.textContainer, let clip = page.enclosingScrollView?.contentView else { return }
        let top = clip.bounds.minY - page.textContainerOrigin.y
        let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: CGRect(x: 0, y: top, width: 1, height: bounds.height), in: room)
        let letters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var line = lines.line(of: letters.location)
        while line < lines.count, lines.starts[line] <= NSMaxRange(letters) {
            let start = lines.starts[line]
            let row = start >= (page.textStorage?.length ?? 0) ? layout.extraLineFragmentRect : layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            if row.height > 0 {
                let number = NSAttributedString(string: String(line + 1), attributes: [.font: Self.font, .foregroundColor: line + 1 == current ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor])
                number.draw(at: NSPoint(x: bounds.width - 12 - number.size().width, y: row.minY - top + 1))
            }
            line += 1
        }
    }
}
