import MisotoMotion
import MisotoTheme
import SwiftUI

/// How full the session is, and what can be done with it.
struct SessionMenu: View {
    var talk: Talk
    var reader: SessionReader
    @Binding var problem: String?
    @Environment(\.way) private var way
    var find: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var showsActivity = false
    @State private var isNaming = false
    @State private var name = ""
    @State private var shared: SharedFile?

    var body: some View {
        let used = talk.context ?? 0, room = talk.room ?? 0
        Menu {
            if used > 0 {
                Section { Text(room > 0 ? "\(short(used)) of \(short(room)) tokens in memory" : "\(short(used)) tokens in memory") }
            }
            Section {
                Button("Find in this session", systemImage: "magnifyingglass") { find() }
                Button("Changes", systemImage: "plus.forwardslash.minus") { app.showChanges(of: talk.key, from: way) }
                Button("Files", systemImage: "folder") { app.showFiles(of: .session(talk: talk.key), from: way) }
                if app.control.value?.reach?.talk == true { Button("Conversations", systemImage: "bubble.left.and.text.bubble.right") { app[way].append(.mail(talk.key)) } }
                Button("Activity", systemImage: "square.on.square.dashed") { showsActivity = true }
            }
            OpenApart(talk: talk, isOpen: true)
            Section {
                Button("Ask on the side", systemImage: "text.bubble") { app.ask(beside: talk.key, .question) }
                Button("Ask another model", systemImage: "rectangle.split.2x1") { app.ask(beside: talk.key, .second) }
                    .disabled(reader.lastQuestion == nil)
            }
            Section {
                PinButton(talk: talk, problem: $problem)
                SeenButton(talk: talk, isOpen: true)
                MuteButton(talk: talk)
                Button("Rename", systemImage: "pencil") { (name, isNaming) = (talk.name, true) }
                NameAgainButton(talk: talk, problem: $problem)
                SessionKindPicker(talk: talk, problem: $problem)
                Button("Share", systemImage: "square.and.arrow.up") { Task { await share() } }
            }
            Section { ArchiveButton(talk: talk, problem: $problem) }
        } label: {
            if used > 0, room > 0 {
                let share = min(Double(used) / Double(room), 1)
                Text((share * 100).rounded(), format: .number.precision(.fractionLength(0))).font(.app(.caption2, .semibold, most: 1.1).monospacedDigit())
                    .frame(width: 28, height: 28)
                    .background { Circle().stroke(theme.ink.opacity(0.12), lineWidth: 3) }
                    .overlay { Circle().trim(from: 0, to: share).stroke(share > 0.8 ? Hue.amber.tint.ink : Hue.blue.tint.ink, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
                    .animation(Moves.news, value: share)
                    .accessibilityLabel(Text("Memory")).accessibilityValue(Text(share, format: .percent.precision(.fractionLength(0))))
            } else { Image(systemName: "ellipsis").accessibilityLabel(Text("More")) }
        }
        .menuOrder(.fixed).accessibilityIdentifier("session menu")
        .task { if app.conventions.value == nil { await app.readConventions() } }
        .sheet(isPresented: $showsActivity) { SessionActivity(reader: reader).asSheet() }
        .shares($shared)
        .asksFor(Text("Rename"), isPresented: $isNaming, note: Text("Left empty, it gets its own name back.")) { TextField("Name", text: $name) } answers: {
            Button("Save") { Task { problem = await app.label(talk, name: name == talk.givenName ? "" : name) } }
        }
    }

    /// All of it, also what nobody has scrolled back to.
    private func share() async {
        await reader.readAll(app.client)
        let text = (["# \(talk.name)"] + reader.passages.compactMap(\.written)).joined(separator: "\n\n")
        let plain = talk.name.replacing(/[\/:\\]/, with: "-").prefix(60)
        let file = URL.temporaryDirectory.appending(path: "\(plain).md")
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            shared = SharedFile(url: file)
        } catch { problem = error.localizedDescription }
    }
}

/// Keeps a session at the top of the list.
struct PinButton: View {
    var talk: Talk
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let isPinned = talk.isPinned == true
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { Task { problem = await app.label(talk, isPinned: !isPinned) } }
    }
}

/// Names a session by the rules of its project, from what it was about at last.
struct NameAgainButton: View {
    var talk: Talk
    @Binding var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Retitle", systemImage: "wand.and.sparkles") { Task { problem = await app.nameAgain(talk) } }.disabled(app.naming.contains(talk.key))
    }
}

extension Passage {
    /// For reading elsewhere. What was only done is left out.
    fileprivate var written: String? {
        switch self {
        case .asked(_, let text, _, let files, let images):
            "**\(String(localized: "You"))**\n\n" + (Array(repeating: "_\(String(localized: "Image"))_", count: images.shown.count + images.hidden) + [text] + files.map { "`\($0)`" }).filter { !$0.isEmpty }.joined(separator: "\n\n")
        case .said(_, let text): text
        case .mail(_, let mail, let text, _): "**\(mail.isSent ? String(localized: "To \(mail.name)") : String(localized: "From \(mail.name)"))**\n\n" + text
        case .did, .note: nil
        }
    }
}
