import MisotoComponents
import MisotoTheme
import SwiftUI

/// With which other sessions the agent of this one speaks, the latest first.
struct MailPage: View {
    var key: TalkKey
    @Environment(AppModel.self) private var app

    var body: some View {
        let mails = app.mails[key] ?? Loaded()
        Page(name: Text("Conversations"), refresh: { await app.readMail(of: key) }) {
            if let known = mails.value {
                if known.threads.isEmpty {
                    EmptyScene(
                        "Nothing was written yet", systemImage: "bubble.left.and.text.bubble.right",
                        description: known.isOn ? Text("Tell this agent to ask another session of the project, and it stands here.") : Text("Agents may not write to each other. This is turned on in the settings of Touchstone on your computer."))
                } else {
                    RowSection("In this project", note: Text(known.threads.count, format: .number)) { ForEach(known.threads, id: \.pair) { MailLine(key: key, thread: $0) } }
                }
            } else { Pending(trouble: mails.trouble) }
        }
        .animation(Moves.news, value: mails.value?.threads.map(\.pair))
        .follows(.mail(talk: key))
    }
}

/// One other session, and what was written last.
private struct MailLine: View {
    var key: TalkKey
    var thread: MailThread
    @Environment(AppModel.self) private var app
    @State private var problem: String?

    var body: some View {
        let last = thread.letters.last
        NavigationLink(value: Place.mailThread(key, thread.pair)) {
            Row(title: Text(verbatim: thread.name), way: .on) {
                TalkTile(name: thread.project)
            } detail: {
                HStack(spacing: 5) {
                    if let last {
                        Image(systemName: last.isSent ? "arrow.up.right" : "arrow.down.left").imageScale(.small).accessibilityLabel(last.isSent ? Text("Sent") : Text("Received"))
                        Text(verbatim: last.text.replacing(/\s+/, with: " ")).oneLine()
                    }
                }
            } end: {
                if thread.isStopped { mark("nosign", .gray, "Stopped") } else if last?.state == .held { mark("hand.raised", .amber, "Waits for you") } else if let last {
                    Text(verbatim: ago(last.at, at: app.mails[key]?.at ?? .now)).font(.app(.footnote)).fontWeight(.regular).foregroundStyle(.secondary)
                }
            } under: {
            }
            .animation(Moves.choice, value: thread.isStopped)
        }
        .buttonStyle(Pressable())
        .menuAtPointer { StopMailButton(key: key, thread: thread, problem: $problem) }
        .refusal($problem)
    }

    private func mark(_ symbol: String, _ hue: Hue, _ words: LocalizedStringResource) -> some View {
        Image(systemName: symbol).foregroundStyle(hue.words).accessibilityLabel(Text(words)).transition(.blurReplace)
    }
}

/// All that two sessions wrote to each other.
struct MailThreadPage: View {
    var key: TalkKey
    var pair: String
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var problem: String?

    var body: some View {
        let mails = app.mails[key] ?? Loaded(), thread = mails.value?.threads.first { $0.pair == pair }
        Page(name: thread.map { Text(verbatim: $0.name) } ?? Text("Conversations"), refresh: { await app.readMail(of: key) }) {
            if let thread {
                head(thread)
                VStack(spacing: 24) {
                    ForEach(thread.letters, id: \.number) { MailCard(mail: thread.mail($0), text: $0.text, at: $0.at, opens: false).transition(.blurReplace) }
                }
                .animation(Moves.news, value: thread.letters.last?.number)
            } else { Pending(trouble: mails.trouble) }
        }
        // It begins where it goes on.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .follows(.mail(talk: key))
        .refusal($problem)
    }

    private func head(_ thread: MailThread) -> some View {
        HStack(spacing: Space.gap) {
            NavigationLink(value: Place.session(thread.key)) {
                HStack(spacing: Space.gap) {
                    TalkTile(name: thread.project)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: thread.name).font(.app(.callout, .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                        HStack(spacing: 5) {
                            if let machine = app.control.value?.machines.first(where: { $0.id == thread.machine }) { SystemMark(kind: machine.kind, size: 12) }
                            Text(verbatim: thread.project).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }
                    }
                    Chevron()
                }
                .contentShape(.rect)
            }
            .buttonStyle(Pressable()).accessibilityHint(Text("Opens that session"))
            Spacer(minLength: 0)
            StopMailButton(key: key, thread: thread, problem: $problem).buttonStyle(.quiet).font(.app(.footnote, .medium))
                .animation(Moves.choice, value: thread.isStopped)
        }
    }
}

/// Lets nothing more through between two sessions, or lets them write again.
private struct StopMailButton: View {
    var key: TalkKey
    var thread: MailThread
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(thread.isStopped ? "Let them write again" : "Stop them", systemImage: thread.isStopped ? "arrow.uturn.backward" : "nosign") {
            Task {
                problem = await whyRefused { try await app.client?.perform(.stopMail(pair: thread.pair, isStopped: !thread.isStopped)) }
                await app.readMail(of: key)
            }
        }
    }
}

extension MailThread {
    fileprivate var key: TalkKey { .init(machine: machine, provider: provider, id: session) }

    fileprivate func mail(_ letter: MailLetter) -> Mail {
        Mail(number: letter.number, way: letter.way, isSent: letter.isSent, state: letter.state, name: name, project: project, machine: machine, provider: provider, session: session)
    }
}
