import MisotoTheme
import SwiftUI

/// A project that does not exist yet: a new repository at GitHub. Its first session begins right after.
struct ProjectForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var name = ""
    @State private var about = ""
    /// Nil: where most of the others are.
    @State private var owner: String?
    @State private var isPrivate = true
    @FocusState private var isNaming: Bool

    var body: some View {
        let owners = owners, owner = owner ?? owners.first ?? ""
        DraftForm(title: "New project", action: "Create", symbol: "plus", canSend: !slug.isEmpty) {
            guard let made = try await app.client?.perform(.foundProject(name: slug, owner: owner, description: about.trimmingCharacters(in: .whitespacesAndNewlines), isPrivate: isPrivate)).id else { return }
            app.begins(in: made)
            await app.readProjects()
        } content: {
            VStack(spacing: 0) {
                line("Name") { TextField("my-project", text: $name).focused($isNaming).textInputAutocapitalization(.never).autocorrectionDisabled() }
                Between()
                line("Description") { TextField("One sentence, if you like", text: $about) }
                if owners.count > 1 {
                    Between()
                    ChoiceLine(title: "Owner", words: owner, selection: Binding { owner } set: { self.owner = $0 }) { ForEach(owners, id: \.self) { Text(verbatim: $0).tag($0) } }
                }
                Between()
                ChoiceLine(title: "Who can see it", words: String(localized: isPrivate ? "Only you" : "Everybody"), selection: $isPrivate) {
                    Label("Only you", systemImage: "lock").tag(true)
                    Label("Everybody", systemImage: "globe").tag(false)
                }
            }
            .rows()
            // Always there, so that nothing moves with the first letter.
            Label { Text(verbatim: slug.isEmpty ? "github.com/\(owner)" : "github.com/\(owner)/\(slug)").lineLimit(1).truncationMode(.middle) } icon: { if let tech = Tech("github") { TechMark(tech: tech, size: 14) } }
                .font(.app(.footnote)).foregroundStyle(theme.secondaryInk).padding(.horizontal, Ground.isTable ? 0 : Space.margin)
        }
        .onAppear { isNaming = true }
    }

    private func line(_ title: LocalizedStringResource, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(theme.secondaryInk)
            field().multilineTextAlignment(.trailing).fontWeight(.semibold)
        }
        .font(.app(.callout)).padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).accessibilityElement(children: .combine)
    }

    /// As GitHub takes it: a space and everything else that is no letter, number, dot or line becomes a line.
    private var slug: String {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/[^A-Za-z0-9_.\-]+/, with: "-").trimmingCharacters(in: ["-", "."])
        return String(words.prefix(100))
    }

    /// Those with the most projects first.
    private var owners: [String] {
        let all = (app.projects.value ?? []).flatMap(\.repositories).compactMap { $0.repository.split(separator: "/").first.map(String.init) }
        return Dictionary(grouping: all) { $0 }.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
    }
}
