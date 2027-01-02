import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What a session changed, file by file. A note on a line goes back to the agent, together with the others.
struct ChangesPage: View {
    var key: TalkKey
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        let review = app.review(of: key)
        Page(name: Text("Changes"), refresh: { await review.read(app.client) }) {
            if let changes = review.changes {
                head(changes, review)
                if changes.files.isEmpty {
                    EmptyScene("Nothing is different", systemImage: "checkmark.circle", description: changes.branch.isEmpty ? Text("The folder of this session is not a repository.") : Text("All of it is committed, and the same as before."))
                } else {
                    VStack(alignment: .leading, spacing: Space.gap) { ForEach(changes.files, id: \.path) { ChangedFile(file: $0, review: review) } }
                    if changes.more > 0 { Text("\(changes.more) more files are not shown").font(.app(.footnote)).foregroundStyle(theme.secondaryInk).frame(maxWidth: .infinity) }
                }
            } else { Pending(trouble: review.trouble) }
        }
        .opensFiles(of: .session(talk: key))
        .atFoot { if !review.notes.isEmpty { foot(review).transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(Moves.room, value: review.notes.isEmpty)
        .keepsReading(every: { app.talks.value?.sessions.first { $0.key == key }?.isRunning == true ? 5 : 30 }) { await review.read(app.client) }
    }

    private func head(_ changes: Changes, _ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if !changes.branch.isEmpty {
                    Label { Text(verbatim: changes.base.isEmpty ? changes.branch : "\(changes.branch) → \(changes.base)").lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "arrow.triangle.branch") }
                        .labelIconToTitleSpacing(6).font(.code(.footnote)).foregroundStyle(theme.secondaryInk)
                }
                Spacer(minLength: 0)
                Text("\(changes.files.count + changes.more) files").foregroundStyle(theme.secondaryInk)
                Counted(added: review.added, removed: review.removed)
            }
            .font(.app(.footnote, .medium))
            if !changes.base.isEmpty || review.isLast {
                Pills(selection: Binding { review.isLast } set: { isLast in
                    review.isLast = isLast
                    Task { await review.read(app.client) }
                }, choices: [.init(value: false, name: Text("Whole branch")), .init(value: true, name: Text("Not committed"))]) {
                    Image(systemName: $0 ? "pencil.line" : "arrow.triangle.branch").imageScale(.small)
                }
            }
        }
    }

    private func foot(_ review: Review) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble").foregroundStyle(theme.accent)
            Text("\(review.notes.count) notes").font(.app(.subheadline, .medium)).foregroundStyle(theme.ink).contentTransition(.numericText())
            Spacer(minLength: 0)
            Act("Send to the agent", symbol: "arrow.up") {
                try await review.send(app.client, as: app.talks.value?.sessions.first { $0.key == key })
                await app.readTalks()
                // Back to where it is taken up.
                app.leave(.changes(key), of: way)
            }
            .buttonStyle(.prominent).font(.app(.subheadline, .semibold))
        }
        .padding(.leading, Space.margin).padding(.trailing, 10).padding(.vertical, 8).frame(minHeight: 52)
        .floats(in: .rect(cornerRadius: Ground.composer, style: .continuous))
        .frame(maxWidth: 560).padding(.horizontal, Space.gap).padding(.bottom, 8)
    }
}

/// Lines that came and lines that went.
struct Counted: View {
    var added: Int
    var removed: Int

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(Hue.green.words) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(Hue.red.words) }
        }
        .monospacedDigit().contentTransition(.numericText()).fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel(Text("\(added) lines added, \(removed) removed"))
    }
}

/// Above the field of a session: how much it changed, and the way there.
struct ChangesLink: View {
    var review: Review
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Button { app.showChanges(of: review.key, from: way) } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.forwardslash.minus").foregroundStyle(theme.secondaryInk).frame(width: 16)
                Text("\(review.changes?.files.count ?? 0) files").foregroundStyle(theme.ink)
                Counted(added: review.added, removed: review.removed)
                if !review.notes.isEmpty { Label { Text(review.notes.count, format: .number) } icon: { Image(systemName: "text.bubble") }.labelIconToTitleSpacing(3).foregroundStyle(theme.accent) }
                Image(systemName: "chevron.right").font(.app(.caption2, .semibold)).foregroundStyle(theme.colors.tertiaryInk)
            }
            .font(.app(.footnote, .medium)).padding(.horizontal, 12).frame(height: 32)
            .floats(in: .capsule).frame(minHeight: Ground.touch).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier("changes")
    }
}
