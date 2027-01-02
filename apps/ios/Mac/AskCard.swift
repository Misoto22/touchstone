import MisotoTheme
import SwiftUI

/// Something to be answered before it is done: what is asked, what comes of it, and the answers beside each other.
private struct AskCard<Fields: View, Answers: View>: View {
    var title: Text
    var note: Text?
    /// What leaves everything as it is.
    var leave: LocalizedStringResource = "Cancel"
    @ViewBuilder var fields: Fields
    @ViewBuilder var answers: Answers
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title.font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
            if let note { note.font(.system(size: 13)).foregroundStyle(theme.secondaryInk).padding(.top, 6) }
            if Fields.self != EmptyView.self {
                fields.textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 10).frame(height: 32)
                    .overlay { RoundedRectangle(cornerRadius: Ground.corner, style: .continuous).strokeBorder(theme.hairline, lineWidth: 1) }.padding(.top, 16)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button { dismiss() } label: { Text(leave) }.buttonStyle(.quiet).keyboardShortcut(.cancelAction)
                answers.buttonStyle(Answer())
            }
            .padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
        .padding(20).frame(width: 380, alignment: .leading)
        .misotoTheme(.touchstone).presentationSizing(.fitted).presentationBackground(Ground.panel)
    }
}

/// Answers, and with that the question is gone. Return answers too, unless something is lost by it.
private struct Answer: PrimitiveButtonStyle {
    @Environment(\.dismiss) private var dismiss

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            dismiss()
            configuration.trigger()
        } label: { configuration.label }
            .buttonStyle(.prominent).keyboardShortcut(configuration.role == .destructive ? nil : .defaultAction)
    }
}

extension View {
    /// Asks before it is done.
    func confirms(_ title: Text, isPresented: Binding<Bool>, note: Text? = nil, @ViewBuilder answers: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented) { AskCard(title: title, note: note) { EmptyView() } answers: { answers() } }
    }

    /// Asks for a word or two.
    func asksFor(_ title: Text, isPresented: Binding<Bool>, note: Text? = nil, @ViewBuilder field: @escaping () -> some View, @ViewBuilder answers: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented) { AskCard(title: title, note: note) { field() } answers: { answers() } }
    }

    /// Says why something was not done.
    func refusal(_ problem: Binding<String?>) -> some View {
        sheet(isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }) { AskCard(title: Text("That did not work"), note: Text(verbatim: problem.wrappedValue ?? ""), leave: "OK") { EmptyView() } answers: { EmptyView() } }
    }
}
