import MisotoTheme
import SwiftUI
import UIKit

extension View {
    /// Here whole paragraphs are chosen where they stand, and single words on a page of their own.
    func quotes(_: @escaping (String) -> Void) -> some View { self }

    /// Ends a line of buttons with the one that opens that page.
    func choosesWords(of text: String, _ take: @escaping (String) -> Void) -> some View { modifier(ChoosesWords(text: text, take: take)) }
}

private struct ChoosesWords: ViewModifier {
    var text: String
    var take: (String) -> Void
    @State private var isOpen = false
    @Environment(\.misotoTheme) private var theme

    func body(content: Content) -> some View {
        HStack(spacing: 2) {
            content
            Button("Select text", systemImage: "text.cursor") { isOpen = true }.labelStyle(.iconOnly).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).buttonStyle(.plain).frame(width: 40, height: 40).contentShape(.rect)
        }
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                Words(text: text) { words in
                    take(words)
                    isOpen = false
                }
                .ignoresSafeArea(edges: .bottom).navigationTitle("Select text").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { isOpen = false } } }
            }
            .asSheet()
        }
    }
}

/// The words in a view that lets any part of them be chosen, with one more thing to do with it.
private struct Words: UIViewRepresentable {
    var text: String
    var take: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(take: take) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        (view.isEditable, view.delegate, view.text, view.font) = (false, context.coordinator, text, .preferredFont(forTextStyle: .body))
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 32, right: 12)
        (view.backgroundColor, view.adjustsFontForContentSizeCategory) = (.clear, true)
        return view
    }

    func updateUIView(_: UITextView, context _: Context) {}

    final class Coordinator: NSObject, UITextViewDelegate {
        var take: (String) -> Void
        init(take: @escaping (String) -> Void) { self.take = take }

        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let words = (view.text as NSString).substring(with: range)
            guard !words.isEmpty else { return nil }
            let quote = UIAction(title: String(localized: "Quote"), image: UIImage(systemName: "text.quote")) { [take] _ in take(words) }
            return UIMenu(children: [quote] + suggestedActions)
        }
    }
}
