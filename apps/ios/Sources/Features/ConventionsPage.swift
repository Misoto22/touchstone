import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// How work is named and where it is put, what agents are told besides, and what is enforced: for all projects, or for one.
struct ConventionsPage: View {
    var project: String?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var side = Side.form
    @State private var rules: Rules?
    @State private var problem: String?

    enum Side: CaseIterable { case form, told, checks, strays }

    private var conventions: Conventions? { app.conventions.value }
    private var kept: Rules? { project.flatMap { conventions?.projects[$0] } ?? conventions?.common }
    private var isChanged: Bool { rules != nil && rules != kept }

    var body: some View {
        SidePages(
            selection: $side,
            choices: [
                .init(value: .form, name: "Names", symbol: "textformat"), .init(value: .told, name: "Prompts", symbol: "text.quote"),
                .init(value: .checks, name: "Checks", symbol: "checkmark.shield"), .init(value: .strays, name: "Differs", symbol: "exclamationmark.triangle"),
            ], refresh: app.readConventions
        ) { side in
            LoadedContent(loaded: app.conventions) { conventions, _ in
                if let kept {
                    let now = Binding { rules ?? kept } set: { rules = $0 }
                    if let project { Whose(project: project, hasOwn: conventions.projects[project] != nil) { try await keep(nil) } }
                    switch side {
                    case .form: RulePaths(rules: now)
                    case .told: RuleWords(rules: now)
                    case .checks: RuleChecks(rules: now)
                    case .strays: Strays(strays: conventions.strays.filter { project == nil || $0.project == project }, namesProject: project == nil)
                    }
                }
            }
        }
        .named("Conventions")
        .toolbar {
            if isChanged {
                BarItem { Act("Keep", symbol: "checkmark") { try await keep(rules) }.buttonStyle(.glassProminent).tint(theme.accent) }
            }
        }
        .task { await app.readConventions() }
    }

    private func keep(_ rules: Rules?) async throws {
        try await app.client?.perform(.keepRules(project: project ?? "", rules: rules))
        await app.readConventions()
        self.rules = nil
    }
}

/// Whether a project has its own, and a way back.
private struct Whose: View {
    var project: String
    var hasOwn: Bool
    var giveUp: () async throws -> Void
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        HStack(spacing: Space.gap) {
            TalkTile(name: project)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: project).font(.app(.headline)).foregroundStyle(theme.ink)
                Text(hasOwn ? "Has its own rules" : "Follows the rules of all projects").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
            }
            Spacer(minLength: 0)
            if hasOwn { Act("As all", symbol: "arrow.uturn.backward", question: "Give up this project's own rules?") { try await giveUp() }.font(.app(.footnote, .semibold)).buttonStyle(.quiet).buttonBorderShape(.capsule) }
        }
    }
}

private struct RulePaths: View {
    @Binding var rules: Rules
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        RowSection("Folders") {
            line(.single)
            line(.several)
            line(.worktree)
        }
        if !rules.session.isEmpty {
            RowSection("Sessions") {
                line(.session)
                NavigationLink { SessionKindsPage(rules: $rules).opensAsPage() } label: {
                    Row(title: Text("Categories"), way: .on) { WorkIcon(symbol: "tag", tint: Hue.gray.tint, size: Space.icon) } detail: {
                        Text(rules.named ? "\(rules.kinds.count) categories · named automatically" : "\(rules.kinds.count) categories").oneLine()
                    } end: {} under: {}
                }
                .buttonStyle(Pressable())
                Row(title: Text("Archive when merged"), endsInControl: true) { WorkIcon(symbol: "archivebox", tint: (rules.stowed ? Hue.green : .gray).tint, size: Space.icon) } detail: {
                    Text("An hour after its pull request, unless somebody writes")
                } end: {
                    Toggle(isOn: $rules.stowed) { Text("Archive when merged") }.labelsHidden().tint(theme.accent)
                } under: {}
            }
        }
        RowSection("Names") {
            line(.branch)
            line(.commit)
            line(.pull)
            NavigationLink { RuleDetails(rules: $rules).opensAsPage() } label: {
                Row(title: Text("Types, scope, length"), way: .on) { WorkIcon(symbol: "slider.horizontal.3", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    Text("\(rules.types.count) types · up to \(rules.longest) characters").oneLine()
                } end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
    }

    /// What it is for, and how one would look. How it is put together is a page further.
    private func line(_ form: NameForm) -> some View {
        NavigationLink { NameFormPage(form: form, rules: $rules).opensAsPage() } label: {
            Row(title: Text(form.title), way: .on) { WorkIcon(symbol: form.symbol, tint: Hue.gray.tint, size: Space.icon) } detail: {
                FormExample(form: form, text: rules[keyPath: form.path]).font(.code(.footnote)).lineLimit(2)
            } end: {} under: {}
        }
        .buttonStyle(Pressable())
    }
}

private struct RuleDetails: View {
    @Binding var rules: Rules
    @State private var type = ""
    @State private var section = ""
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Page(name: Text("Details"), refresh: {}) {
            RowSection("Every name", inset: 0) {
                ChoiceLine(title: "Scope", words: rules.scope == .required ? String(localized: "Required") : String(localized: "If there is one"), selection: $rules.scope) { Text("Required").tag(RulesScope.required); Text("If there is one").tag(RulesScope.optional) }
                Stepper(value: $rules.longest, in: 40...120, step: 4) { HStack { Text("Longest").foregroundStyle(theme.secondaryInk); Spacer(); Text(rules.longest, format: .number).font(.app(.callout, .semibold)).monospacedDigit() }.font(.app(.callout)) }.padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
                HStack { Text("Language").foregroundStyle(theme.secondaryInk); TextField("Language", text: $rules.language).multilineTextAlignment(.trailing) }.font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain)
            }
            Words(title: "Types", words: $rules.types, new: $type)
            Words(title: "Sections of a pull request", words: $rules.sections, new: $section)
        }
        .named("Details")
    }
}

/// A few words that can be taken away and added to.
private struct Words: View {
    var title: LocalizedStringResource
    @Binding var words: [String]
    @Binding var new: String
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text(title))
            VStack(alignment: .leading, spacing: 12) {
                if !words.isEmpty {
                    FlowLine(spacing: 8) {
                        ForEach(words, id: \.self) { word in
                            Button { withAnimation(Moves.room) { words.removeAll { $0 == word } } } label: {
                                HStack(spacing: 5) { Text(verbatim: word); Image(systemName: "xmark").font(.app(.caption2, .bold)).foregroundStyle(theme.secondaryInk) }.font(.app(.subheadline, .medium)).foregroundStyle(theme.ink)
                                    .padding(.horizontal, 12).frame(minHeight: 34).background(theme.ink.opacity(0.06), in: .capsule)
                            }
                            .buttonStyle(.plain).accessibilityLabel(Text("Take away \(word)"))
                        }
                    }
                }
                HStack {
                    TextField("Another one", text: $new).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(add)
                    Button("Add", systemImage: "plus", action: add).labelStyle(.iconOnly).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .font(.app(.callout)).frame(minHeight: 36)
            }
            .padding(Space.margin).card()
        }
    }

    private func add() {
        let word = new.trimmingCharacters(in: .whitespaces)
        if !word.isEmpty, !words.contains(word) { withAnimation(Moves.room) { words.append(word) } }
        new = ""
    }
}

/// What agents are told besides their own instructions: all of them, and each kind.
private struct RuleWords: View {
    @Binding var rules: Rules

    private struct Kind: Identifiable {
        var id: String
        var title: LocalizedStringResource
        var detail: LocalizedStringResource
        var symbol: String
        var path: WritableKeyPath<Rules, String>
    }

    private static let kinds: [Kind] = [
        .init(id: "all", title: "All agents", detail: "In every session and every run", symbol: "person.3", path: \.more),
        .init(id: "author", title: "Author", detail: "Who writes the change", symbol: "hammer", path: \.roles.author),
        .init(id: "reviewer", title: "Reviewer", detail: "Who reads it before it goes out", symbol: "person.fill.checkmark", path: \.roles.reviewer),
        .init(id: "scout", title: "Scout", detail: "Who looks for what is wrong", symbol: "magnifyingglass", path: \.roles.scout),
        .init(id: "steward", title: "Steward", detail: "Who looks after the sessions", symbol: "list.bullet.clipboard", path: \.roles.steward),
    ]

    var body: some View {
        RowSection("Told besides") {
            ForEach(Self.kinds) { kind in
                let words = rules[keyPath: kind.path]
                NavigationLink { PromptPage(title: kind.title, detail: kind.detail, text: $rules[dynamicMember: kind.path]).opensAsPage() } label: {
                    Row(title: Text(kind.title), way: .on) { WorkIcon(symbol: kind.symbol, tint: (words.isEmpty ? Hue.gray : .blue).tint, size: Space.icon) } detail: { (words.isEmpty ? Text(kind.detail) : Text(verbatim: words)).lineLimit(2) } end: {} under: {}
                }
                .buttonStyle(Pressable())
            }
        }
    }
}

private struct PromptPage: View {
    var title: LocalizedStringResource
    var detail: LocalizedStringResource
    @Binding var text: String
    @FocusState private var isWriting: Bool
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Page(name: Text(title), refresh: {}) {
            Text(detail).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
            TextField("Write it as you would say it", text: $text, axis: .vertical).font(.app(.body)).foregroundStyle(theme.ink).lineLimit(10...).focused($isWriting).padding(Space.margin).card()
        }
        .named(Text(title)).onAppear { isWriting = text.isEmpty }
    }
}

/// What a session is stopped from, whatever it was told.
private struct RuleChecks: View {
    @Binding var rules: Rules
    @State private var path = ""
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        RowSection("Stopped at once", note: Text("Claude only")) {
            line("Names that do not fit", "Branches, commits, pull requests", "textformat", $rules.checks.form)
            line("Work on the main branch", "No commit and no push there", "arrow.triangle.branch", $rules.checks.main)
            line("What loses work", "Force push, hard reset, clean", "trash.slash", $rules.checks.lost)
            line("Secrets in files", "Keys, tokens, passwords", "key.slash", $rules.checks.secrets)
        }
        Words(title: "Paths nobody changes", words: $rules.checks.closed, new: $path)
        VStack(alignment: .leading, spacing: Space.title) {
            SectionTitle(title: Text("Has to pass before it ends"))
            TextField("Such as: make check", text: $rules.checks.beforeEnd).font(.code(.callout)).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal, Space.margin).frame(minHeight: 52).card()
        }
    }

    private func line(_ title: LocalizedStringResource, _ detail: LocalizedStringResource, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        Row(title: Text(title), endsInControl: true) { WorkIcon(symbol: symbol, tint: (isOn.wrappedValue ? Hue.green : .gray).tint, size: Space.icon) } detail: { Text(detail).oneLine() } end: {
            Toggle(isOn: isOn) { Text(title) }.labelsHidden().tint(theme.accent)
        } under: {}
    }
}

/// What is not as the rules want it.
private struct Strays: View {
    var strays: [ConventionsStray]
    var namesProject: Bool

    var body: some View {
        if strays.isEmpty { EmptyScene("All is as it should be", systemImage: "checkmark.seal") }
        group("Folders elsewhere", "folder", strays.filter { $0.kind == .checkout })
        group("Pull requests", "arrow.triangle.pull", strays.filter { $0.kind == .pull })
        group("Commits", "smallcircle.filled.circle", strays.filter { $0.kind == .commit })
    }

    private func group(_ title: LocalizedStringResource, _ symbol: String, _ strays: [ConventionsStray]) -> some View {
        ShortSection(title, items: strays, most: 3, texts: { [$0.project, $0.what] }) { stray in
            Row(title: Text(verbatim: stray.what), lines: 2) {
                if namesProject { TalkTile(name: stray.project) } else { WorkIcon(symbol: symbol, tint: Hue.amber.tint, size: Space.icon) }
            } detail: {
                switch stray.why {
                case .place: Text(verbatim: "→ \(stray.wanted)").lineLimit(2)
                case .length: Text("Too long")
                case .form, .other: Text("Not in the form")
                }
            } end: {} under: {}
        }
    }
}
