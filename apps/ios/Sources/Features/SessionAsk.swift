import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What a session wants to know before it goes on: whether it may do something, which way to take, or whether its plan is right.
struct SessionAsk: View {
    var ask: TalkAsk
    /// How many more wait behind this one.
    var others: Int
    /// How tall the page is that it stands on.
    var page = CGFloat.infinity
    var send: (TalkVerdict) async throws -> Void
    /// By question: what was chosen.
    @State private var chosen: [String: Set<String>] = [:]
    @State private var words = ""
    @State private var place = 0
    /// Of the command, the plan or the answers to choose from.
    @State private var height: CGFloat = 0
    @State private var isSending = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch ask.kind {
            case .permission: permission
            case .plan: plan
            case .question: if ask.questions.indices.contains(place) { question(ask.questions[place]).id(place).transition(.push(from: .trailing)) }
            }
        }
        .padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading).clipped()
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous))
        .disabled(isSending).animation(Moves.room, value: place)
        .refusal($problem).accessibilityElement(children: .contain).accessibilityIdentifier("ask")
    }

    private func head(_ title: Text, _ symbol: String, end: Text? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Hue.amber.words)
            title.font(.app(.subheadline, .semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if isSending { Spinner(size: 16) } else if let end = end ?? (others > 0 ? Text("\(others) more") : nil) { end.font(.app(.caption)).monospacedDigit().foregroundStyle(theme.secondaryInk) }
        }
    }

    // MARK: May it do that?

    @ViewBuilder private var permission: some View {
        head(Text(ToolKind(ask.tool).question), ToolKind(ask.tool).symbol)
        if !ask.about.isEmpty { Text(verbatim: ask.about).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true) }
        if !ask.files.isEmpty {
            long {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ask.files, id: \.path) { file in
                        FileLine(file: file)
                        DiffLines(file: file, most: 120)
                        if file.isBinary { Text("Not shown as text").font(.app(.caption)).foregroundStyle(theme.secondaryInk).padding([.leading, .bottom], 12) }
                    }
                }
            }
            .background(theme.ink.opacity(0.035), in: .rect(cornerRadius: 10, style: .continuous)).clipShape(.rect(cornerRadius: 10, style: .continuous))
        } else if !ask.text.isEmpty {
            long { Text(verbatim: ask.text).font(.code(.caption)).foregroundStyle(theme.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                .background(theme.ink.opacity(0.045), in: .rect(cornerRadius: 10, style: .continuous))
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { refuse; Spacer(minLength: 0); remember; allow }
            VStack(spacing: 8) { allow.frame(maxWidth: .infinity); HStack(spacing: 8) { refuse; Spacer(minLength: 0); remember } }
        }
        .lineLimit(1)
    }

    private var allow: some View { Button("Allow") { answer(.init(ask: ask.id, allow: true)) }.buttonStyle(.prominent).answersToReturn().font(.app(.subheadline, .semibold)) }
    private var refuse: some View { Button("Don’t allow") { answer(.init(ask: ask.id, allow: false)) }.buttonStyle(.quiet).font(.app(.subheadline, .medium)) }
    @ViewBuilder private var remember: some View {
        if ask.canRemember { Button("Allow in this session") { answer(.init(ask: ask.id, allow: true, remember: true)) }.buttonStyle(.quiet).font(.app(.subheadline, .medium)) }
    }

    // MARK: Is the plan right?

    @ViewBuilder private var plan: some View {
        head(Text("Is this plan right?"), "checklist")
        long { Prose(ask.text).frame(maxWidth: .infinity, alignment: .leading) }
        other("What should be different?")
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Keep planning") { answer(.init(ask: ask.id, allow: false, words: words)) }.buttonStyle(.quiet).font(.app(.subheadline, .medium))
            Button("Go ahead") { answer(.init(ask: ask.id, allow: true)) }.buttonStyle(.prominent).answersToReturn().font(.app(.subheadline, .semibold)).disabled(!words.isEmpty)
        }
    }

    // MARK: Which way?

    @ViewBuilder
    private func question(_ it: TalkAskQuestion) -> some View {
        let all = ask.questions.count, isLast = place == all - 1
        head(it.header.isEmpty ? Text("A question") : Text(verbatim: it.header), "questionmark.bubble", end: all > 1 ? Text("\(place + 1) of \(all)") : nil)
        Text(verbatim: it.question).font(.app(.body)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
        long(beside: 262, most: .infinity) { VStack(spacing: 2) { ForEach(it.options, id: \.label) { option($0, of: it) } } }.padding(.horizontal, -8)
        other("Or in your own words")
        HStack(spacing: 8) {
            if place > 0 { Button("Back") { place -= 1 }.buttonStyle(.quiet).font(.app(.subheadline, .medium)) }
            Spacer(minLength: 0)
            Button(isLast ? "Send" : "Next") { onward(it) }.buttonStyle(.prominent).answersToReturn().font(.app(.subheadline, .semibold)).disabled(said(it).isEmpty)
        }
    }

    private func option(_ option: TalkAskOption, of it: TalkAskQuestion) -> some View {
        let isOn = chosen[it.question, default: []].contains(option.label)
        return Button {
            withAnimation(Moves.choice) {
                if it.isMultiple { chosen[it.question, default: []].formSymmetricDifference([option.label]) } else { chosen[it.question] = isOn ? [] : [option.label] }
                if !it.isMultiple { words = "" }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isOn ? (it.isMultiple ? "checkmark.square.fill" : "checkmark.circle.fill") : (it.isMultiple ? "square" : "circle"))
                    .foregroundStyle(isOn ? theme.accent : theme.colors.tertiaryInk).contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.label).font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
                    if !option.about.isEmpty { Text(verbatim: option.about).font(.app(.footnote)).foregroundStyle(theme.secondaryInk) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 7).frame(minHeight: Ground.touch)
            .background(isOn ? theme.accent.opacity(0.08) : .clear, in: .rect(cornerRadius: 10, style: .continuous)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func other(_ prompt: LocalizedStringResource) -> some View {
        TextField(text: $words, prompt: Text(prompt), axis: .vertical) { Text(prompt) }.textFieldStyle(.plain).font(.app(.subheadline)).lineLimit(1...4).focused($isWriting)
            .padding(.horizontal, 10).padding(.vertical, 8).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.hairline) }
            .onChange(of: words) { if !words.isEmpty, ask.questions.indices.contains(place), !ask.questions[place].isMultiple { chosen[ask.questions[place].question] = [] } }
    }

    /// No more of it than leaves the conversation in sight, and in a low pane than leaves room for the buttons and the field.
    /// - Parameter beside: What the rest of this and the field below take.
    private func long(beside: CGFloat = 260, most: CGFloat = 280, @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { content().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden().frame(height: min(height, most, max(page - beside, 72)))
    }

    /// In the order they were offered, and then the words.
    private func said(_ it: TalkAskQuestion) -> String {
        let own = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return (it.options.map(\.label).filter { chosen[it.question, default: []].contains($0) } + (own.isEmpty ? [] : [own])).joined(separator: ", ")
    }

    private func onward(_ it: TalkAskQuestion) {
        chosen[it.question] = [said(it)]
        words = ""
        guard place == ask.questions.count - 1 else { return place += 1 }
        answer(.init(ask: ask.id, allow: true, answers: chosen.mapValues { $0.joined(separator: ", ") }))
    }

    private func answer(_ verdict: TalkVerdict) {
        isSending = true
        Task {
            problem = await whyRefused { try await send(verdict) }
            isSending = false
        }
    }
}

extension TalkVerdict {
    init(ask: String, allow: Bool, words: String = "", remember: Bool = false) { self.init(ask: ask, allow: allow, answers: [:], words: words, remember: remember) }
    init(ask: String, allow: Bool, answers: [String: String]) { self.init(ask: ask, allow: allow, answers: answers, words: "", remember: false) }
}

extension ToolKind {
    /// Whether it may.
    fileprivate var question: LocalizedStringResource {
        switch self {
        case .run: "Run this command?"
        case .write: "Change this file?"
        case .read: "Read this?"
        case .web: "Open this page?"
        case .search, .agent, .plan, .other: "Allow this?"
        }
    }
}
