import AppKit
import MisotoTheme
import SwiftUI

/// The words themselves, in a text view of AppKit: a letter is drawn there and the page never hears of it. With a field of SwiftUI
/// each letter lays out the whole page again, which takes a tenth of a second in a long session.
struct WordsField: NSViewRepresentable {
    var wording: Wording
    var prompt: LocalizedStringResource
    @Binding var isWriting: Bool
    /// True: it was for us.
    var press: (WritingKey) -> Bool
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.misotoTheme) private var theme

    /// Another one with each line more or less.
    @State private var growth = 0

    private static let most = 7

    func makeNSView(context _: Context) -> Area { Area() }

    func updateNSView(_ area: Area, context _: Context) {
        let words = area.words
        // Only what comes from elsewhere. What is typed is there already.
        _ = wording.placed
        words.wording = wording
        words.press = press
        words.changeFocus = { isWriting = $0 }
        _ = growth
        words.grow = { growth += 1 }
        words.look(font: Font.app(.body).resolve(in: fonts).ctFont as NSFont, ink: NSColor(theme.ink), prompt: String(localized: prompt), promptInk: NSColor(theme.colors.tertiaryInk))
        words.put(wording.text, caret: wording.caret)
        words.focus(isWriting)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView area: Area, context _: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        return CGSize(width: width, height: area.words.height(in: width, most: Self.most))
    }

    final class Area: NSScrollView {
        let words = Words(usingTextLayoutManager: false)

        init() {
            super.init(frame: .zero)
            (drawsBackground, borderType, hasVerticalScroller, verticalScrollElasticity) = (false, .noBorder, false, .none)
            words.autoresizingMask = .width
            documentView = words
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }
    }

    final class Words: NSTextView {
        var wording: Wording?
        var press: (WritingKey) -> Bool = { _ in false }
        var changeFocus: (Bool) -> Void = { _ in }
        var grow: () -> Void = {}
        private var prompt = NSAttributedString()
        private var wantsFocus = false
        private var most = 1

        convenience init(usingTextLayoutManager uses: Bool) {
            // The older layout tells the height of a text at once and exactly.
            precondition(!uses)
            let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
            storage.addLayoutManager(layout)
            layout.addTextContainer(container)
            self.init(frame: .zero, textContainer: container)
            (container.widthTracksTextView, container.lineFragmentPadding, textContainerInset) = (true, 0, .zero)
            (isRichText, importsGraphics, allowsUndo, drawsBackground, isVerticallyResizable, isHorizontallyResizable) = (false, false, true, false, true, false)
            maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            // What is written here is often code.
            (isAutomaticQuoteSubstitutionEnabled, isAutomaticDashSubstitutionEnabled, isAutomaticTextReplacementEnabled) = (false, false, false)
            setAccessibilityIdentifier("composer")
        }

        func look(font new: NSFont, ink: NSColor, prompt words: String, promptInk: NSColor) {
            if font != new { font = new }
            if textColor != ink { (textColor, insertionPointColor) = (ink, ink) }
            typingAttributes = [.font: new, .foregroundColor: ink]
            let next = NSAttributedString(string: words, attributes: [.font: new, .foregroundColor: promptInk])
            guard next != prompt else { return }
            (prompt, needsDisplay) = (next, true)
            setAccessibilityPlaceholderValue(words)
        }

        func put(_ text: String, caret: Int?) {
            guard string != text else { return }
            let all = NSRange(location: 0, length: string.utf16.count)
            guard shouldChangeText(in: all, replacementString: text) else { return }
            textStorage?.replaceCharacters(in: all, with: NSAttributedString(string: text, attributes: typingAttributes))
            didChangeText()
            setSelectedRange(NSRange(location: min(caret ?? text.utf16.count, text.utf16.count), length: 0))
            scrollRangeToVisible(selectedRange())
        }

        func focus(_ wanted: Bool) {
            guard wanted != wantsFocus else { return }
            wantsFocus = wanted
            // Not in the middle of what is being laid out.
            Task { [weak self] in
                guard let self, let window, wantsFocus == wanted, (window.firstResponder === self) != wanted else { return }
                window.makeFirstResponder(wanted ? self : nil)
            }
        }

        // MARK: how high it is

        func height(in width: CGFloat, most: Int) -> CGFloat {
            self.most = most
            guard let layoutManager, let textContainer, let font else { return 0 }
            // It is asked for other widths too, and stays as wide as it is.
            let own = textContainer.size.width
            if own != width { textContainer.size.width = width }
            defer { if own != width { textContainer.size.width = own } }
            layoutManager.ensureLayout(for: textContainer)
            let line = layoutManager.defaultLineHeight(for: font)
            return min(max(layoutManager.usedRect(for: textContainer).height, line), line * CGFloat(most)).rounded(.up)
        }

        // MARK: what is typed

        override func didChangeText() {
            super.didChangeText()
            needsDisplay = string.utf16.count < 2 || needsDisplay
            wording?.write(string, caret: selectedRange().length == 0 ? selectedRange().location : nil)
            if let area = enclosingScrollView, area.bounds.width > 0, height(in: area.bounds.width, most: most) != area.bounds.height { grow() }
        }

        override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            // While a letter goes in, the text that belongs to this is told in a moment.
            guard !stillSelecting, let wording, wording.text.utf16.count == string.utf16.count else { return }
            wording.select(selectedRange().length == 0 ? selectedRange().location : nil)
        }

        override func keyDown(with event: NSEvent) {
            // Letters that are still being put together have the keys for themselves.
            guard !hasMarkedText() else { return super.keyDown(with: event) }
            let isOurs: Bool
            switch (event.keyCode, event.modifierFlags.intersection([.command, .option, .shift, .control])) {
            case (126, []): isOurs = press(.up)
            case (125, []): isOurs = press(.down)
            case (48, []): isOurs = press(.tab)
            case (53, []): isOurs = press(.escape)
            case (36, []), (76, []): isOurs = press(.enter)
            case (36, .option), (76, .option): isOurs = press(.enterLater)
            case (36, .shift), (76, .shift):
                insertNewlineIgnoringFieldEditor(nil)
                isOurs = true
            default: isOurs = false
            }
            if !isOurs { super.keyDown(with: event) }
        }

        override func insertTab(_: Any?) { window?.selectNextKeyView(nil) }
        override func insertBacktab(_: Any?) { window?.selectPreviousKeyView(nil) }
        /// Escape is for closing things here, not for guessing words.
        override func complete(_: Any?) {}

        override func paste(_ sender: Any?) {
            guard let text = NSPasteboard.general.string(forType: .string), press(.paste(text)) else { return pasteAsPlainText(sender) }
        }

        override func becomeFirstResponder() -> Bool {
            let isDone = super.becomeFirstResponder()
            if isDone { tell(true) }
            return isDone
        }

        override func resignFirstResponder() -> Bool {
            let isDone = super.resignFirstResponder()
            if isDone { tell(false) }
            return isDone
        }

        private func tell(_ isOn: Bool) {
            guard wantsFocus != isOn else { return }
            wantsFocus = isOn
            Task { [weak self] in if let self, wantsFocus == isOn { changeFocus(isOn) } }
        }

        override func draw(_ dirty: NSRect) {
            super.draw(dirty)
            if string.isEmpty { prompt.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        }
    }
}
