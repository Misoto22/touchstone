import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

extension View {
    /// What is asked beside this session: a question next to it, and a second model over it.
    func asksBeside(_ reader: SessionReader) -> some View { modifier(AsksBeside(reader: reader)) }
}

private struct AsksBeside: ViewModifier {
    var reader: SessionReader
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .beside(isShown(.question)) { if let aside = app.aside { SideQuestion(aside: aside, reader: reader) } }
            .sheet(isPresented: isShown(.second)) { if let aside = app.aside { SecondAnswer(aside: aside, first: reader).asWideSheet() } }
            .background {
                Button("Ask on the side") { if app.aside == nil { app.ask(beside: reader.key, .question) } else { app.dropAside() } }
                    .keyboardShortcut(";", modifiers: .command).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    private func isShown(_ kind: Aside.Kind) -> Binding<Bool> {
        Binding { app.aside?.kind == kind && app.aside?.of == reader.key } set: { if !$0, app.aside?.kind == kind { app.dropAside() } }
    }
}

/// A question that the session does not hear, and its answer.
private struct SideQuestion: View {
    var aside: Aside
    /// Of the session it is about.
    var reader: SessionReader
    @State private var wording = Wording()
    @State private var begins = true
    @State private var problem: String?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("On the side").font(.app(.callout, .semibold)).foregroundStyle(theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if aside.hasAnswer { KeepAside(problem: $problem).transition(.opacity.combined(with: .scale(scale: 0.9))) }
                Button("Throw away", systemImage: "xmark") { app.dropAside() }
                    .labelStyle(.iconOnly).font(.app(.footnote, .semibold)).foregroundStyle(theme.secondaryInk).frame(width: 32, height: 32).contentShape(.rect).buttonStyle(.plain)
            }
            .padding(.leading, Space.margin).padding(.trailing, 8).padding(.top, 10)
            .animation(Moves.choice, value: aside.hasAnswer)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if aside.question.isEmpty { hint } else {
                        Bubble(text: aside.question)
                        Answer(aside: aside)
                    }
                }
                .padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.bottom, for: .sizeChanges).scrollDismissesKeyboard(.interactively)
            Composer(wording: wording, prompt: aside.question.isEmpty ? "Ask without changing the session" : "Ask further", stop: aside.reader?.isRunning == true ? { await halt() } : nil, begins: $begins, send: send) {}
        }
        .refusal($problem)
    }

    private var hint: some View {
        Text("A copy of the session answers. It changes no file, and the session goes on as if nothing was asked.")
            .font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
    }

    /// What is being asked is there at once. Refused, it comes back to the field.
    private func send(_ words: String, later _: Bool) async -> Bool {
        problem = await aside.ask(words, as: reader.session, app.client)
        return problem == nil
    }

    private func halt() async {
        guard let key = aside.reader?.key else { return }
        problem = await whyRefused { try await app.client?.perform(.halt(talk: key)) }
    }
}

/// What the copy says, for as long as it does.
private struct Answer: View {
    var aside: Aside
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let passages = aside.passages, isWriting = aside.reader?.flowing.isOn == true
            if let reader = aside.reader { ForEach(passages) { PassageView(passage: $0, isLatest: aside.isWorking && $0.id == passages.last?.id, reader: reader).transition(.opacity) } }
            if let flowing = aside.reader?.flowing, flowing.isOn { FlowingProse(flowing: flowing) }
            if let sent = aside.reader?.sent { Bubble(text: sent.text).opacity(0.6) }
            if let reader = aside.reader, let ask = reader.asks.first {
                SessionAsk(ask: ask, others: reader.asks.count - 1) { verdict in
                    try await app.client?.perform(.decide(talk: reader.key, verdict: verdict))
                    reader.answered(ask)
                }
                .id(ask.id)
            } else if aside.isWorking { Working(use: isWriting ? nil : aside.reader?.use, isWriting: isWriting, since: aside.reader?.asked.flatMap { passages.isEmpty ? nil : $0 }).transition(.opacity) }
            if let problem = aside.reader?.problem, !problem.isEmpty { Sign(Text(verbatim: problem), "exclamationmark.triangle", .red).font(.app(.footnote)) }
        }
        .animation(Moves.news, value: aside.passages.last?.id).animation(Moves.choice, value: aside.isWorking)
        .task(id: aside.reader?.key) { await aside.reader?.follow(app.client, isBusy: { aside.isWorking }) { aside.find() } }
        .environment(\.talkKey, aside.reader?.key)
    }
}

/// Goes on with it as a session of its own.
private struct KeepAside: View {
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Keep it", systemImage: "tray.and.arrow.down") { Task { problem = await app.keepAside() } }
            .buttonStyle(.quiet).controlSize(.small).accessibilityHint(Text("Makes it a session of its own"))
    }
}

/// The last question, answered by the model of the session and by another one.
private struct SecondAnswer: View {
    var aside: Aside
    var first: SessionReader
    @State private var problem: String?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var providers: [Provider] { app.providers.value ?? [] }
    private var own: Choice { Choice(provider: first.key.provider, name: first.session?.model ?? "", effort: "") }

    var body: some View {
        NavigationStack {
            SheetPage(Text("Ask another model"), leaves: .close) {
                if let question = first.lastQuestion, !question.isEmpty { Bubble(text: question) }
                let layout = Ground.namesOnPage ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.section)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.section))
                layout {
                    column(own) {
                        ForEach(first.lastAnswer) { PassageView(passage: $0, isLatest: false, reader: first) }
                        if first.isRunning { Working(use: first.use, isWriting: false, since: first.asked) }
                    }
                    if let choice = aside.choice {
                        column(choice) { Answer(aside: aside) }.transition(.opacity)
                    } else { others.transition(.opacity) }
                }
            } action: {
                if aside.hasAnswer { Button("Keep it") { Task { problem = await app.keepAside() } } }
            }
        }
        .refusal($problem)
        .task { if app.providers.value == nil { await app.readProviders() } }
    }

    private func column(_ choice: Choice, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if let tech = Tech(choice.provider) { TechMark(tech: tech, size: 18) }
                Text(verbatim: choice.title(in: providers)).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
            }
            .frame(height: 24)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Who else can answer on this machine. A tap asks.
    private var others: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Who else?").font(.app(.callout, .semibold)).foregroundStyle(theme.ink).frame(height: 24)
            if providers.isEmpty { Pending(trouble: app.providers.trouble) } else {
                VStack(spacing: 0) {
                    ForEach(offers) { offer in
                        Button { Task { problem = await aside.ask(offer.choice, again: first.lastQuestion ?? "", app.client) } } label: {
                            Row(title: Text(verbatim: offer.title)) { TechIcon(name: offer.choice.provider, symbol: "cpu", size: Ground.sign) } detail: {} end: {} under: {}
                        }
                        .buttonStyle(Pressable())
                    }
                }
                .rows()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private struct Offer: Identifiable {
        var choice: Choice
        var title: String
        var id: String { "\(choice.provider) \(choice.name)" }
    }

    private var offers: [Offer] {
        let place = app.talks.value?.environments.first { $0.machine == first.key.machine }
        return providers.filter { provider in place?.programs.contains { $0.id == provider.id && $0.isInstalled && $0.isSignedIn } == true }
            .flatMap { provider in provider.models.map { Offer(choice: Choice(provider: provider.id, name: $0.name, effort: ""), title: $0.title) } }
            .filter { $0.choice.provider != own.provider || $0.choice.name != own.name }
    }
}
