import SwiftUI

/// A button for something the computer does. It waits for the answer, and says so when it was refused.
struct Act: View {
    var title: LocalizedStringResource
    var symbol: String
    var role: ButtonRole?
    /// Asked before it is done, where it cannot be undone.
    var question: LocalizedStringResource?
    var action: () async throws -> Void
    @State private var isSending = false
    @State private var asks = false
    @State private var problem: String?

    init(_ title: LocalizedStringResource, symbol: String, role: ButtonRole? = nil, question: LocalizedStringResource? = nil, action: @escaping () async throws -> Void) {
        (self.title, self.symbol, self.role, self.question, self.action) = (title, symbol, role, question, action)
    }

    var body: some View {
        Button(role: role) { if question == nil { send() } else { asks = true } } label: {
            Label { Text(title) } icon: {
                // In the place of the symbol, so that nothing beside it moves.
                Image(systemName: symbol).opacity(isSending ? 0 : 1).overlay { if isSending { Spinner(size: 18) } }
            }
        }
        .disabled(isSending)
        .confirms(question.map { Text($0) } ?? Text(verbatim: ""), isPresented: $asks) {
            Button(role: role) { send() } label: { Text(title) }
        }
        .refusal($problem)
    }

    private func send() {
        isSending = true
        Task {
            defer { isSending = false }
            problem = await whyRefused(action)
        }
    }
}

/// Does it, and says why it was not done. Nil: it was.
@MainActor
func whyRefused(_ action: () async throws -> Void) async -> String? {
    do {
        try await action()
        return nil
    } catch Trouble.Told(let problem) {
        return problem.prefix(1).uppercased() + problem.dropFirst()
    } catch { return String(localized: "The computer did not answer.") }
}
