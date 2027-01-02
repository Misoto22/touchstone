import MisotoMotion
import MisotoTheme
import SwiftUI

extension MannerMode {
    var title: LocalizedStringResource {
        switch self {
        case .plan: "Plan only"
        case .edits: "Edit files"
        case .auto: "Everything"
        }
    }

    var symbol: String {
        switch self {
        case .plan: "map"
        case .edits: "pencil"
        case .auto: "bolt"
        }
    }

    /// As the service or the program itself calls it.
    init(known name: String?) {
        switch name {
        case "plan", "read-only": self = .plan
        case "auto", "bypassPermissions", "danger-full-access", "full-access": self = .auto
        default: self = .edits
        }
    }
}

/// Where something is written or said to an agent: glass over the page, with what goes along, who works and how at its foot.
struct Composer<Chips: View>: View {
    var wording: Wording
    /// Where it will be read, for what can be put in there.
    var place: HintPlace?
    /// Nil where nothing can go along.
    var attachments: Attachments?
    /// Whether the agent may use Chrome. Nil where it cannot.
    var chrome: Binding<Bool>?
    /// What it has at hand. Nil where nothing of it can be chosen.
    var kit: KitChoice?
    var prompt: LocalizedStringResource
    /// An agent works now, and can be stopped.
    var stop: (() async -> Void)?
    /// It can go into what the agent does now, or be for afterwards.
    var canWait = false
    /// What was said here before, the latest first.
    var earlier: () -> [String] = { [] }
    /// Set from elsewhere: somebody wants to write here now.
    var begins: Binding<Bool>?
    /// Somebody is about to write here, and again whenever this is another one: what will hear it gets ready.
    var ready: Opening?
    var getReady: (Opening) async -> Void = { _ in }
    /// What is sent, and whether it is for afterwards.
    var send: (String, Bool) async -> Bool
    @ViewBuilder var chips: Chips
    @State private var isSending = false
    @State private var dictation = Dictation()
    @State private var isWriting = false
    @Environment(\.isOnPage) private var isOnPage
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    /// Of what stands over it: a conversation is narrower than a page.
    @Environment(\.fieldRoom) private var room

    private var isListening: Bool { dictation.state != .off }
    private var hasSomething: Bool { wording.hasWords || !wording.pasted.isEmpty || attachments?.items.isEmpty == false || isListening }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let attachments, !attachments.items.isEmpty { AttachmentStrip(attachments: attachments).padding(.trailing, 8).transition(.opacity) }
            PastedStrip(wording: wording).padding(.trailing, 8)
            if isListening { HeardWords(before: wording.text, heard: dictation.words).padding(.trailing, 8) } else {
                WordsField(wording: wording, prompt: prompt, isWriting: $isWriting, press: press)
                    .task(id: isWriting ? ready : nil) {
                        // Not for each of those that are only passed on the way to another.
                        guard isWriting, let ready, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
                        await getReady(ready)
                    }
            }
            HStack(spacing: 4) {
                if isListening { listening.transition(.opacity) } else { writing.transition(.opacity) }
                EndButton(wording: wording, attachments: attachments, isListening: isListening, canWait: canWait, stop: stop, isSending: $isSending) { go(later: $0) }
            }
            .padding(.leading, -8)
        }
        .padding(.leading, Space.margin).padding([.trailing, .bottom], 8).padding(.top, 14)
        .hinted(wording.hints, isAbove: !isOnPage) { take($0) }
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous))
        .hintedBeside(wording.hints, isAbove: !isOnPage) { take($0) }
        .padding(.horizontal, Space.field).padding(.bottom, 8)
        .frame(maxWidth: isOnPage ? .infinity : room)
        .animation(Moves.room, value: isListening)
        .sensoryFeedback(.impact(weight: .light), trigger: isListening)
        .refusal(Binding { dictation.problem ?? attachments?.problem } set: { _ in dictation.problem = nil; attachments?.problem = nil })
        // With keys at hand one can write at once. A keyboard of glass would cover what one came to read.
        .onAppear { if Keyboard.isReal, !isOnPage { isWriting = true } }
        // Whether the computer can hear.
        .task { if app.control.value == nil { await app.readControl() } }
        // It is known before the first letter that asks for it.
        .task(id: place) {
            let source = place.map(app.hintSource)
            (wording.hints.source, wording.hints.client) = (source, app.client)
            await source?.prepare(app.client)
        }
        .onDisappear {
            dictation.cancel()
            wording.hints.leave()
        }
        .onChange(of: begins?.wrappedValue, initial: true) {
            guard let begins, begins.wrappedValue else { return }
            (isWriting, begins.wrappedValue) = (true, false)
        }
    }

    @ViewBuilder
    private var writing: some View {
        if let attachments { AttachMenu(attachments: attachments, chrome: chrome, kit: kit) }
        ScrollView(.horizontal) { HStack(spacing: 6) {
                if let chrome, chrome.wrappedValue {
                    Button { withAnimation(Moves.choice) { chrome.wrappedValue = false } } label: {
                        ChipFace(words: Text(Image(systemName: "xmark")).font(.app(.caption2, .semibold)).foregroundStyle(theme.secondaryInk)) { if let tech = Tech("chrome") { TechMark(tech: tech) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text("Without Chrome")).transition(.scale.combined(with: .opacity))
                }
                chips
            } }.scrollIndicators(.never)
        if app.control.value?.hears == true {
            Button {
                isWriting = false
                Task { await dictation.begin(app.client) }
            } label: { RoundMark(symbol: "mic") }
            .buttonStyle(.plain).accessibilityLabel(Text("Speak")).accessibilityIdentifier("speak")
        }
    }

    @ViewBuilder
    private var listening: some View {
        Button { dictation.cancel() } label: { RoundMark(symbol: "xmark") }.buttonStyle(.plain).accessibilityLabel(Text("Discard what was said"))
        Waveform(levels: dictation.levels, last: dictation.lastLevel).padding(.horizontal, 6)
        // Stopped it is text like any other, and speaking again goes on behind it.
        Button { Task { await take() } } label: { RoundMark(symbol: "pause.fill") }
            .buttonStyle(.plain).disabled(dictation.state == .finishing).accessibilityLabel(Text("Pause")).accessibilityIdentifier("pause")
    }

    private func go(later: Bool = false) {
        guard hasSomething, !isSending else { return }
        isSending = true
        Task { await pass(later: later); isSending = false }
    }

    private func take(_ hint: Hint) {
        wording.take(hint)
        isWriting = true
    }

    /// Keys that mean something else here than in any field.
    private func press(_ key: WritingKey) -> Bool {
        let hints = wording.hints
        switch key {
        case .up, .down:
            guard hints.shown.isEmpty else { hints.move(key == .up ? -1 : 1); return true }
            return wording.recall(key == .up ? 1 : -1, of: earlier)
        case .enter, .tab:
            guard let chosen = hints.chosen, !(key == .enter && hints.isWritten) else {
                if key == .enter { go() }
                return key == .enter
            }
            take(chosen)
        case .escape:
            guard !hints.shown.isEmpty else { return false }
            hints.close()
        case .enterLater:
            guard canWait else { return false }
            go(later: true)
        case .paste(let text):
            guard text.utf8.count > Wording.long, text.count > Wording.long else { return false }
            wording.add(text)
        }
        return true
    }

    private func pass(later: Bool = false) async {
        if isListening { await take() }
        while attachments?.isGoing == true { try? await Task.sleep(for: .milliseconds(100)) }
        let words = wording.takeOut()
        guard words != nil || attachments?.given.isEmpty == false else { return }
        if await send(words ?? "", later) {
            wording.wasTaken()
            attachments?.clear()
            // A keyboard of glass covers what is said now.
            if !Keyboard.isReal { isWriting = false }
        } else { wording.comesBack() }
    }

    /// Puts what was said behind what was written.
    private func take() async {
        let heard = await dictation.finish()
        guard !heard.isEmpty else { return }
        let text = wording.text
        wording.put(text.isEmpty ? heard : text + (text.last?.isWhitespace == true ? "" : " ") + heard)
    }
}

/// Sends, or stops where there is nothing to send. By itself, because it is another one with the first letter.
private struct EndButton: View {
    var wording: Wording
    var attachments: Attachments?
    var isListening: Bool
    var canWait: Bool
    var stop: (() async -> Void)?
    @Binding var isSending: Bool
    /// True: for afterwards.
    var go: (Bool) -> Void
    @Environment(\.misotoTheme) private var theme

    private var hasSomething: Bool { wording.hasWords || !wording.pasted.isEmpty || attachments?.items.isEmpty == false || isListening }

    var body: some View {
        let stops = !hasSomething && stop != nil, isIdle = !hasSomething && stop == nil
        let button = Button {
            guard stops, let stop else { return go(false) }
            isSending = true
            Task { await stop(); isSending = false }
        } label: {
            Image(systemName: stops ? "stop.fill" : "arrow.up").font(.system(size: Ground.button * 0.44, weight: Ground.strong)).foregroundStyle(isIdle ? theme.ink.opacity(0.4) : theme.colors.onAccent).contentTransition(.symbolEffect(.replace)).opacity(isSending ? 0 : 1)
                .overlay { if isSending { Spinner(size: 20, colour: theme.colors.onAccent) } }
                .frame(width: Ground.button, height: Ground.button).background(isIdle ? theme.ink.opacity(0.07) : theme.accent, in: .rect(cornerRadius: Ground.corner, style: .continuous))
                .frame(width: Ground.reach, height: Ground.reach).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(isSending || (!hasSomething && !stops)).accessibilityLabel(stops ? Text("Stop") : Text("Send"))
        .animation(Moves.choice, value: hasSomething)
        if canWait {
            button.menuAtPointer {
                Button("Into this turn", systemImage: "arrow.up") { go(false) }.disabled(!hasSomething)
                Button { go(true) } label: { Label { Text("\(Text("After this turn"))\(Text(verbatim: Keyboard.isReal ? "  ⌥↩" : "").foregroundStyle(theme.secondaryInk))") } icon: { Image(systemName: "clock") } }.disabled(!hasSomething)
            }
        } else { button }
    }
}

/// A key that a field asks about before it does what it always does.
enum WritingKey: Equatable { case up, down, enter, enterLater, tab, escape, paste(String) }

/// A choice at the foot of a composer: its mark, what is chosen, and the others behind it.
struct Chip<Mark: View, Options: View>: View {
    var title: LocalizedStringResource
    /// Empty: the mark alone.
    var words: Text?
    @ViewBuilder var mark: Mark
    @ViewBuilder var options: Options

    var body: some View {
        Menu { options } label: { ChipFace(words: words) { mark } }.accessibilityLabel(Text(title))
    }
}

struct ChipFace<Mark: View>: View {
    var words: Text?
    @ViewBuilder var mark: Mark
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            // One slot for all marks, so that the words after them stand alike.
            if Ground.isTable { mark.font(.system(size: 13)).frame(width: 16, height: 16) } else { mark.imageScale(.small) }
            words?.lineLimit(1).contentTransition(.opacity)
        }
        .font(.app(.footnote, .semibold)).foregroundStyle(theme.ink)
        .padding(.horizontal, Ground.isTable ? 8 : 11).frame(minHeight: Ground.button).background(theme.ink.opacity(Ground.press), in: .rect(cornerRadius: Ground.corner, style: .continuous))
        .frame(minHeight: Ground.reach).contentShape(.rect)
    }
}

/// What the agent may do by itself.
struct ModeChip: View {
    @Binding var mode: MannerMode

    var body: some View {
        Chip(title: "What it may do", words: Ground.isTable ? Text(mode.title) : nil) { Image(systemName: mode.symbol) } options: {
            Picker("What it may do", selection: $mode) { ForEach(MannerMode.allCases, id: \.self) { mode in Label { Text(mode.title) } icon: { Image(systemName: mode.symbol) }.tag(mode) } }
        }
    }
}
