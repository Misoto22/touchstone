import MisotoTheme
import SwiftUI
import UIKit

/// The text of a file with the numbers of its lines, to read and to write in. Long lines go on below, since a phone is narrow.
/// `Mac/TextGlass.swift` has the same for macOS.
struct TextGlass: UIViewRepresentable {
    var file: OpenFile
    var desk: TextDesk
    /// Of the words that are to stand there.
    var edition: Int
    var isWritten: Bool
    /// They always do here.
    var wraps: Bool

    func makeUIView(context _: Context) -> TextPane { TextPane(desk: desk) }
    static func dismantleUIView(_ pane: TextPane, coordinator _: ()) { pane.leave() }
    func updateUIView(_ pane: TextPane, context _: Context) { pane.show(file, isWritten: isWritten) }
}

final class TextPane: UITextView, UITextViewDelegate, TextSurface {
    private let desk: TextDesk
    private let numbers = LineNumbers()
    private let stretches = Stretches()
    private var lines = LineStarts()
    private var file: OpenFile?
    private var edition = -1
    private var marked: [NSRange] = []
    private var seen = CGPoint(x: -1, y: -1)

    private static var look: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle(), font = UIFont.monospacedSystemFont(ofSize: Look.codeSize, weight: .regular)
        style.lineSpacing = (Look.codeSize * 0.4).rounded()
        style.tabStops = []
        style.defaultTabInterval = ("    " as NSString).size(withAttributes: [.font: font]).width
        return [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: style]
    }

    init(desk: TextDesk) {
        self.desk = desk
        let storage = NSTextStorage(), layout = NSLayoutManager(), room = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        (layout.allowsNonContiguousLayout, room.widthTracksTextView) = (true, true)
        storage.addLayoutManager(layout)
        layout.addTextContainer(room)
        super.init(frame: .zero, textContainer: room)
        (delegate, backgroundColor, alwaysBounceVertical, keyboardDismissMode) = (self, .clear, true, .interactive)
        (autocorrectionType, autocapitalizationType, smartQuotesType, smartDashesType, smartInsertDeleteType, spellCheckingType) = (.no, .none, .no, .no, .no, .no)
        accessibilityIdentifier = "file text"
        addSubview(numbers)
        stretches.paint = { [weak self] in self?.paint($0) }
        desk.surface = self
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    func leave() { file?.leave(self) }

    func show(_ file: OpenFile, isWritten: Bool) {
        self.file = file
        file.surface = self
        if isEditable != isWritten {
            isEditable = isWritten
            if isWritten { becomeFirstResponder() }
        }
        guard edition != file.edition, file.text != nil else { return }
        let isFirst = edition < 0
        edition = file.edition
        guard isFirst || text != file.words else { return }
        let top = contentOffset
        textStorage.setAttributedString(NSAttributedString(string: file.words, attributes: Self.look))
        typingAttributes = Self.look
        undoManager?.removeAllActions()
        lines = LineStarts(file.words as NSString)
        (desk.lines, marked) = (lines.count, [])
        textContainerInset = UIEdgeInsets(top: 10, left: numbers.width(for: lines.count), bottom: 24, right: 10)
        stretches.look(at: file.words, in: codeLanguage(name: file.key.path), isNew: true)
        if !isFirst { setContentOffset(top, animated: false) }
        seen = CGPoint(x: -1, y: -1)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let wanted = desk.wanted, bounds.height > 0, edition >= 0 {
            desk.wanted = nil
            show(line: wanted)
        }
        guard contentOffset != seen else { return }
        seen = contentOffset
        draw()
    }

    private func draw() {
        let place = CGRect(x: 0, y: contentOffset.y - textContainerInset.top, width: bounds.width, height: bounds.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: place.insetBy(dx: 0, dy: -place.height / 2), in: textContainer)
        stretches.show(layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        numbers.frame = CGRect(x: contentOffset.x, y: contentOffset.y, width: textContainerInset.left, height: bounds.height)
        numbers.show(lines, of: self, current: desk.line)
    }

    private func paint(_ stretch: Stretches.Stretch) {
        guard NSMaxRange(stretch.place) <= textStorage.length else { return }
        textStorage.beginEditing()
        textStorage.addAttribute(.foregroundColor, value: UIColor.label, range: stretch.place)
        for mark in stretch.marks { if let ink = Self.inks[mark.tint] { textStorage.addAttribute(.foregroundColor, value: ink, range: mark.place) } }
        textStorage.endEditing()
    }

    private static let inks: [CodeTint: UIColor] = [CodeTint.comment, .keyword, .text, .number, .name, .key].reduce(into: [:]) { $0[$1] = CodeInk.colour($1).map { UIColor($0) } }

    // MARK: what is written

    func textView(_: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let steps = file?.text?.indent.map { String(repeating: " ", count: Int($0)) } ?? "\t"
        var words = text
        if text == "\n" {
            let all = self.text as NSString, line = all.lineRange(for: NSRange(location: range.location, length: 0))
            words += all.substring(with: NSRange(location: line.location, length: range.location - line.location)).prefix { $0 == " " || $0 == "\t" }
        } else if text == "\t" { words = steps }
        guard words != text, let start = position(from: beginningOfDocument, offset: range.location), let end = position(from: start, offset: range.length), let place = textRange(from: start, to: end) else { return true }
        replace(place, withText: words)
        return false
    }

    func textViewDidChange(_: UITextView) {
        lines = LineStarts(text as NSString)
        if desk.lines != lines.count { desk.lines = lines.count }
        stretches.look(at: text, in: codeLanguage(name: file?.key.path ?? ""), isNew: false)
        draw()
        file?.wrote()
        desk.changed()
    }

    func textViewDidChangeSelection(_: UITextView) {
        let line = lines.line(of: selectedRange.location) + 1
        if line != desk.line { desk.line = line }
    }

    // MARK: what the page wants of it

    var words: String { text }
    var selection: NSRange { selectedRange }

    func mark(_ places: [NSRange]) {
        textStorage.beginEditing()
        if !marked.isEmpty { textStorage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: textStorage.length)) }
        for place in places { textStorage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.28), range: place) }
        textStorage.endEditing()
        marked = places
    }

    func show(_ place: NSRange) {
        selectedRange = place
        bring(layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: place, actualCharacterRange: nil), in: textContainer))
    }

    func show(line: Int) {
        guard lines.starts.indices.contains(line - 1) else { return }
        let start = lines.starts[line - 1], end = line < lines.count ? lines.starts[line] - 1 : textStorage.length, place = NSRange(location: start, length: max(end - start, 0))
        layoutManager.ensureLayout(forCharacterRange: place)
        bring(layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: place, actualCharacterRange: nil), in: textContainer))
        guard place.length > 0 else { return }
        // It lights up for a moment, so that the eye finds it.
        textStorage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.28), range: place)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard let self, self.marked.isEmpty, NSMaxRange(place) <= self.textStorage.length else { return }
            self.textStorage.removeAttribute(.backgroundColor, range: place)
        }
    }

    private func bring(_ place: CGRect) {
        let most = max(contentSize.height - bounds.height + adjustedContentInset.bottom, -adjustedContentInset.top)
        setContentOffset(CGPoint(x: 0, y: min(max(place.midY + textContainerInset.top - bounds.height / 3, -adjustedContentInset.top), most)), animated: false)
    }

    func put(_ words: String, in places: [NSRange]) {
        guard isEditable else { return }
        undoManager?.beginUndoGrouping()
        for place in places.reversed() {
            if let start = position(from: beginningOfDocument, offset: place.location), let end = position(from: start, offset: place.length), let there = textRange(from: start, to: end) { replace(there, withText: words) }
        }
        undoManager?.endUndoGrouping()
        textViewDidChange(self)
    }
}

/// The numbers beside the lines, drawn for those that are in sight.
private final class LineNumbers: UIView {
    private var lines = LineStarts()
    private weak var page: TextPane?
    private var current = 1

    init() {
        super.init(frame: .zero)
        (isOpaque, backgroundColor, isUserInteractionEnabled, contentMode) = (false, .clear, false, .redraw)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    func width(for count: Int) -> CGFloat { CGFloat(max(String(count).count, 2)) * 7.5 + 18 }

    func show(_ lines: LineStarts, of page: TextPane, current: Int) {
        (self.lines, self.page, self.current) = (lines, page, current)
        setNeedsDisplay()
    }

    override func draw(_: CGRect) {
        guard let page else { return }
        let top = page.contentOffset.y - page.textContainerInset.top, layout = page.layoutManager, font = UIFont.monospacedDigitSystemFont(ofSize: Look.codeSize - 2, weight: .regular)
        let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: CGRect(x: 0, y: top, width: page.bounds.width, height: bounds.height), in: page.textContainer)
        let letters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var line = lines.line(of: letters.location)
        while line < lines.count, lines.starts[line] <= NSMaxRange(letters) {
            let start = lines.starts[line]
            let row = start >= page.textStorage.length ? layout.extraLineFragmentRect : layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            if row.height > 0 {
                let number = NSAttributedString(string: String(line + 1), attributes: [.font: font, .foregroundColor: UIColor.tertiaryLabel])
                number.draw(at: CGPoint(x: bounds.width - 8 - number.size().width, y: row.minY - top + 1))
            }
            line += 1
        }
    }
}
