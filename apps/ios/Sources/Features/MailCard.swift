import MisotoTheme
import SwiftUI

/// What the agents of two sessions wrote to each other, as it stands in one of them. Quiet and as wide as the page, so that nobody
/// takes it for words of the owner.
struct MailCard: View {
    var mail: Mail
    var text: String
    var at: Date?
    /// It stands among other things, and a tap on its head opens the other session. Not on the page of these two, where all is mail.
    var opens = true
    @State private var isOpen = false
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @Environment(\.talkKey) private var talk

    var body: some View {
        // What was on its way when this was read goes on without a word in the conversation.
        let known = mail.state.isOpen ? talk.flatMap { app.mails[$0]?.value }?.letter(mail.number)?.state : nil, state = known ?? mail.state
        let isLong = text.count > 420
        VStack(alignment: .leading, spacing: 8) {
            if opens, !mail.session.isEmpty {
                Button { app.paths[app.tab, default: []].append(.session(mail.key)) } label: { head(state, leads: true) }
                    .buttonStyle(Pressable()).accessibilityHint(Text("Opens that session"))
            } else { head(state, leads: false) }
            Group {
                if isLong, !isOpen { Text(verbatim: text).font(.app(.body)).foregroundStyle(theme.ink).lineLimit(6) } else { Prose(text) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isLong { Button(isOpen ? "Less" : "More") { withAnimation(Moves.room) { isOpen.toggle() } }.font(.app(.footnote, .semibold)).tint(theme.accent) }
            if let sign = state.sign { sign.font(.app(.footnote)).transition(.blurReplace) }
        }
        .padding(.horizontal, opens ? 14 : 0).padding(.vertical, opens ? 11 : 0)
        .overlay { if opens { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.hairline) } }
        .animation(Moves.news, value: state)
        .follows(talk.map { mail.state.isOpen ? [.mail(talk: $0)] : [] } ?? [])
    }

    private func head(_ state: MailState, leads: Bool) -> some View {
        HStack(spacing: 8) {
            if opens { TalkTile(name: mail.project, size: 18) } else { Image(systemName: mail.isSent ? "arrow.up.right" : "arrow.down.left").imageScale(.small).foregroundStyle(theme.secondaryInk).accessibilityHidden(true) }
            (mail.isSent ? Text("To \(mail.name)") : Text("From \(mail.name)")).font(.app(.footnote, .semibold)).foregroundStyle(theme.secondaryInk).lineLimit(1)
            Spacer(minLength: 0)
            if let at { Text(verbatim: moment(at, at: app.talks.at)).font(.app(.caption).monospacedDigit()).foregroundStyle(theme.colors.tertiaryInk).fixedSize() }
            if leads { Chevron() }
        }
        .frame(minHeight: 22).contentShape(.rect)
    }
}

extension Mail {
    var key: TalkKey { .init(machine: machine, provider: provider, id: session) }
}

extension Mails {
    func letter(_ number: Int) -> MailLetter? { threads.lazy.compactMap { $0.letters.last { $0.number == number } }.first }
}

extension MailState {
    /// It can still become something else by itself.
    var isOpen: Bool { self == .waiting || self == .held || self == .going }

    /// Nil where all is as it should be.
    var sign: Sign? {
        switch self {
        case .waiting: Sign(Text("Waits for its turn"), "clock", .amber)
        case .held: Sign(Text("Waits for a word from you in one of the two"), "hand.raised", .amber)
        case .going: Sign(Text("Going in"), "arrow.up.circle", .blue)
        case .unsure: Sign(Text("It may have gone in"), "questionmark.circle", .amber)
        case .failed: Sign(Text("Did not go in"), "exclamationmark.triangle", .red)
        case .stopped: Sign(Text("You stopped it"), "nosign", .gray)
        case .ended: Sign(Text("Waited for too long"), "clock.badge.xmark", .gray)
        case .delivered, .other: nil
        }
    }
}
