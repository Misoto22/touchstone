import MisotoTheme
import SwiftUI
import UIKit

/// The words themselves, in a text view of UIKit: a letter is drawn there and the page never hears of it. With a field of SwiftUI
/// each letter lays out the whole page again, which is slow in a long session.
struct WordsField: UIViewRepresentable {
    var wording: Wording
    var prompt: LocalizedStringResource
    @Binding var isWriting: Bool
    /// What is touched has no such keys, but what is put in is asked about.
    var press: (WritingKey) -> Bool
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.misotoTheme) private var theme

    /// Another one with each line more or less.
    @State private var growth = 0

    private static let most = 7

    func makeUIView(context _: Context) -> Words { Words() }

    func updateUIView(_ words: Words, context _: Context) {
        // Only what comes from elsewhere. What is typed is there already.
        _ = wording.placed
        words.wording = wording
        words.press = press
        words.changeFocus = { isWriting = $0 }
        _ = growth
        words.grow = { growth += 1 }
        words.look(font: Font.app(.body).resolve(in: fonts).ctFont as UIFont, ink: UIColor(theme.ink), prompt: String(localized: prompt), promptInk: UIColor(theme.colors.tertiaryInk))
        words.put(wording.text, caret: wording.caret)
        words.focus(isWriting)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView words: Words, context _: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        return CGSize(width: width, height: words.height(in: width, most: Self.most))
    }

    final class Words: UITextView, UITextViewDelegate {
        var wording: Wording?
        var press: (WritingKey) -> Bool = { _ in false }
        var changeFocus: (Bool) -> Void = { _ in }
        var grow: () -> Void = {}
        private let prompt = UILabel()
        private var wantsFocus = false
        private var most = 1

        init() {
            super.init(frame: .zero, textContainer: nil)
            (backgroundColor, textContainerInset, textContainer.lineFragmentPadding) = (.clear, .zero, 0)
            (showsVerticalScrollIndicator, isScrollEnabled, delegate) = (false, false, self)
            // What is written here is often code.
            (smartQuotesType, smartDashesType) = (.no, .no)
            accessibilityIdentifier = "composer"
            prompt.isAccessibilityElement = false
            addSubview(prompt)
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        func look(font new: UIFont, ink: UIColor, prompt words: String, promptInk: UIColor) {
            if font != new { font = new }
            if textColor != ink { textColor = ink }
            (prompt.font, prompt.textColor, prompt.text) = (new, promptInk, words)
            accessibilityHint = words
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            prompt.frame = CGRect(x: 0, y: 0, width: bounds.width, height: prompt.intrinsicContentSize.height)
        }

        func put(_ text: String, caret: Int?) {
            guard self.text != text else { return }
            self.text = text
            selectedRange = NSRange(location: min(caret ?? text.utf16.count, text.utf16.count), length: 0)
            changed()
        }

        func focus(_ wanted: Bool) {
            guard wanted != wantsFocus else { return }
            wantsFocus = wanted
            // Not in the middle of what is being laid out.
            Task { [weak self] in
                guard let self, wantsFocus == wanted, isFirstResponder != wanted else { return }
                _ = wanted ? becomeFirstResponder() : resignFirstResponder()
            }
        }

        // MARK: how high it is

        func height(in width: CGFloat, most: Int) -> CGFloat {
            self.most = most
            let line = font?.lineHeight ?? 0, whole = sizeThatFits(CGSize(width: width, height: .infinity)).height
            let isLong = whole > line * CGFloat(most) + 1
            if isScrollEnabled != isLong { isScrollEnabled = isLong }
            return min(max(whole, line), line * CGFloat(most)).rounded(.up)
        }

        // MARK: what is typed

        func textViewDidChange(_: UITextView) { changed() }

        private func changed() {
            prompt.isHidden = hasText
            wording?.write(text, caret: selectedRange.length == 0 ? selectedRange.location : nil)
            if bounds.width > 0, height(in: bounds.width, most: most) != bounds.height { grow() }
        }

        func textViewDidChangeSelection(_: UITextView) {
            // While a letter goes in, the text that belongs to this is told in a moment.
            guard let wording, wording.text.utf16.count == text.utf16.count else { return }
            wording.select(selectedRange.length == 0 ? selectedRange.location : nil)
        }

        override func paste(_ sender: Any?) {
            guard let text = UIPasteboard.general.string, press(.paste(text)) else { return super.paste(sender) }
        }

        func textViewDidBeginEditing(_: UITextView) { tell(true) }
        func textViewDidEndEditing(_: UITextView) { tell(false) }

        private func tell(_ isOn: Bool) {
            guard wantsFocus != isOn else { return }
            wantsFocus = isOn
            Task { [weak self] in if let self, wantsFocus == isOn { changeFocus(isOn) } }
        }
    }
}
