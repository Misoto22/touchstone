import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The forms that the rules have for folders and names.
enum NameForm: CaseIterable {
    case single, several, worktree, branch, commit, pull, session

    var path: WritableKeyPath<Rules, String> {
        switch self {
        case .single: \.single
        case .several: \.several
        case .worktree: \.worktree
        case .branch: \.branch
        case .commit: \.commit
        case .pull: \.pull
        case .session: \.session
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .single: "Project with one repository"
        case .several: "Project with several"
        case .worktree: "Worktree"
        case .branch: "Branch"
        case .commit: "Commit"
        case .pull: "Pull request"
        case .session: "Session"
        }
    }

    var symbol: String {
        switch self {
        case .single: "folder"
        case .several: "folder.badge.plus"
        case .worktree: "square.on.square.dashed"
        case .branch: "arrow.triangle.branch"
        case .commit: "smallcircle.filled.circle"
        case .pull: "arrow.triangle.pull"
        case .session: "bubble.left.and.bubble.right"
        }
    }

    /// What may stand in it. The service refuses the rest.
    var parts: [NamePart] {
        switch self {
        case .single, .several: [.root, .project, .repo]
        case .worktree: [.root, .checkout, .project, .repo, .type, .scope, .topic]
        case .branch: [.type, .scope, .topic, .repo]
        case .commit, .pull: [.type, .scope, .subject]
        case .session: [.date, .type, .subject]
        }
    }

    /// What has to stand in it, or two things would meet in one place.
    var needed: [NamePart] {
        switch self {
        case .single, .several: [.repo]
        case .worktree: [.repo, .topic]
        case .branch: [.topic]
        case .commit, .pull: [.subject]
        case .session: [.type, .subject]
        }
    }
}

/// A part of a name that is another one each time.
enum NamePart: String, CaseIterable {
    case root, checkout, project, repo, type, scope, topic, subject, date

    var title: LocalizedStringResource {
        switch self {
        case .root: "Code folder"
        case .checkout: "Main checkout"
        case .project: "Project"
        case .repo: "Repository"
        case .type: "Type"
        case .scope: "Scope"
        case .topic: "Topic"
        case .subject: "What was done"
        case .date: "Date"
        }
    }

    func example(in form: NameForm) -> String {
        // A session has a category where a commit has a type.
        if form == .session, self == .type { "TWEAK" } else { Rules.example("{\(rawValue)}") }
    }
}

/// How a name would come out, with the parts in colour that are others each time.
struct FormExample: View {
    var form: NameForm
    var text: String
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Text(rulesPieces(form: text).reduce(into: AttributedString()) { whole, piece in
            var words = AttributedString(piece.part.map { NamePart(rawValue: $0)?.example(in: form) ?? "{\($0)}" } ?? piece.text)
            words.foregroundColor = piece.part.map { NamePart(rawValue: $0) == nil ? Hue.red.words : theme.accent } ?? theme.secondaryInk
            whole += words
        })
    }
}

/// One form: how it comes out, how it is put together, and the parts that can be put in with a tap.
struct NameFormPage: View {
    var form: NameForm
    @Binding var rules: Rules
    @State private var selection: TextSelection?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private var text: Binding<String> { $rules[dynamicMember: form.path] }
    private var named: Set<String> { Set(rulesPieces(form: text.wrappedValue).compactMap(\.part)) }
    private var usual: String? { app.conventions.value?.usual[keyPath: form.path] }

    var body: some View {
        Page(name: Text(form.title), refresh: {}) {
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Looks like this"))
                FormExample(form: form, text: text.wrappedValue).font(.code(.title3, .medium)).contentTransition(.opacity).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Space.margin).card()
            }
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text("Put together from"))
                VStack(alignment: .leading, spacing: Space.gap) {
                    TextField(text: text, selection: $selection, axis: .vertical) { Text(form.title) }
                        .font(.code(.callout)).foregroundStyle(theme.ink).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 32)
                    if let trouble { Sign(trouble, "exclamationmark.triangle", .amber).font(.app(.footnote)) }
                    Between()
                        .padding(.horizontal, -Space.margin)
                    FlowLine(spacing: 8) { ForEach(form.parts, id: \.self) { chip($0) } }
                }
                .padding(Space.margin).card()
            }
            if let usual, usual != text.wrappedValue {
                Button("Back to the usual form", systemImage: "arrow.uturn.backward") { change(usual) }
                    .font(.app(.subheadline, .medium)).buttonStyle(.quiet).buttonBorderShape(.capsule).frame(maxWidth: .infinity)
            }
        }
        .named(Text(form.title))
        .animation(Moves.choice, value: text.wrappedValue)
    }

    /// Why the service would refuse it.
    private var trouble: Text? {
        if let odd = named.sorted().first(where: { name in !form.parts.contains { $0.rawValue == name } }) { return Text("There is no part called \(odd) here") }
        if let missing = form.needed.first(where: { !named.contains($0.rawValue) }) { return Text("\(String(localized: missing.title)) has to be in it") }
        return nil
    }

    private func chip(_ part: NamePart) -> some View {
        let isIn = named.contains(part.rawValue)
        return Button { isIn ? change(text.wrappedValue.replacing("{\(part.rawValue)}", with: "")) : put(part) } label: {
            HStack(spacing: 5) {
                Image(systemName: isIn ? "checkmark" : "plus").font(.app(.caption2, .bold)).contentTransition(.symbolEffect(.replace))
                Text(part.title)
            }
            .font(.app(.subheadline, .medium)).foregroundStyle(isIn ? theme.accent : theme.secondaryInk)
            .padding(.horizontal, 12).frame(minHeight: 36).background(isIn ? theme.accent.opacity(0.12) : theme.ink.opacity(0.05), in: .capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isIn ? .isSelected : []).accessibilityHint(Text(verbatim: part.example(in: form)))
    }

    /// Where the cursor is, or else at the end.
    private func put(_ part: NamePart) {
        var words = text.wrappedValue
        let end = words.endIndex
        var place = end..<end
        if case .selection(let range) = selection?.indices, range.upperBound <= end { place = range }
        words.replaceSubrange(place, with: "{\(part.rawValue)}")
        change(words)
    }

    /// The cursor was in the words as they were.
    private func change(_ words: String) { (selection, text.wrappedValue) = (nil, words) }
}
