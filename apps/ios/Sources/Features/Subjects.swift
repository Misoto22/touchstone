import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// What an agent looks for in a project, each with how much of the code was read for it. Any can be turned off, and new ones added.
struct Subjects: View {
    var agent: String
    var places: [Repository]
    @State private var asksFor: Repository?

    var body: some View {
        ForEach(places) { place in
            if let subjects = place.agents.first(where: { $0.name == agent })?.subjects, !subjects.isEmpty {
                let on = subjects.count(where: \.isOn)
                RowSection(places.count > 1 ? "Looks for, in \(place.name)" : "Looks for", note: Text("\(on) of \(subjects.count) on"), inset: 0) {
                    ForEach(subjects) { SubjectRow(subject: $0, agent: agent, place: place, isLast: on == 1) }
                    if place.takesTasks {
                        Button { asksFor = place } label: {
                            Label("Add something to look for", systemImage: "plus").font(.app(.subheadline, .medium))
                                .padding(.horizontal, Space.margin).frame(maxWidth: .infinity, minHeight: Ground.plain, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $asksFor) { NewSubject(agent: agent, place: $0).asSheet() }
    }
}

private struct SubjectRow: View {
    var subject: RepositorySubject
    var agent: String
    var place: Repository
    /// The only one that is on: an agent that looks for nothing is no agent.
    var isLast: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var isOpen = false
    /// What was asked for, until the computer has answered.
    @State private var wanted: Bool?
    @State private var problem: String?

    var body: some View {
        let isOn = wanted ?? subject.isOn, share = subject.total > 0 ? Double(subject.searched) / Double(subject.total) : 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button { withAnimation(Moves.room) { isOpen.toggle() } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(subject.title)).font(.app(.callout, .semibold)).foregroundStyle(isOn ? theme.ink : theme.secondaryInk)
                        Text("\(subject.searched) of \(subject.total) files").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                Toggle(isOn: Binding { isOn } set: { turn($0) }) { Text(verbatim: subject.title) }.labelsHidden().disabled(!place.takesTasks || (isOn && isLast)).tint(Hue.green.tint.ink)
            }
            if isOn { ShareBar(share: share, hue: .blue) }
            if isOpen {
                Text(LocalizedStringKey(subject.focus)).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                if subject.isOwn {
                    Act("Remove", symbol: "trash", role: .destructive, question: "Remove this from what is looked for?") {
                        try await app.change(.removeSubject(repository: place.repository, agent: agent, subject: subject.id))
                    }
                    .font(.app(.footnote, .semibold)).buttonStyle(.quiet).buttonBorderShape(.capsule).controlSize(.small)
                }
            }
        }
        .padding(.horizontal, Space.margin).padding(.vertical, 12)
        .refusal($problem)
        .sensoryFeedback(.selection, trigger: isOn)
    }

    private func turn(_ isOn: Bool) {
        wanted = isOn
        Task {
            problem = await whyRefused { try await app.change(.turnSubject(repository: place.repository, agent: agent, subject: subject.id, isOn: isOn)) }
            wanted = nil
        }
    }
}

private struct NewSubject: View {
    var agent: String
    var place: Repository
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.misotoTheme) private var theme
    @State private var title = ""
    @State private var focus = ""
    @State private var problem: String?
    @State private var isSending = false

    var body: some View {
        NavigationStack {
            SheetPage(Text("Something to look for"), leaves: .cancel, spacing: 18) {
                TextField("Name", text: $title, prompt: Text("For example: Time zones")).font(.app(.body)).writing()
                TextField("What to look for", text: $focus, prompt: Text("What goes wrong, and where it usually is"), axis: .vertical).lineLimit(4...).font(.app(.body)).writing()
                Text("The agent reads the code for this too, in its turn with the others.").font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            } action: {
                Button("Add", systemImage: "checkmark") {
                    isSending = true
                    Task {
                        problem = await whyRefused { try await app.change(.addSubject(repository: place.repository, agent: agent, title: title, focus: focus)) }
                        isSending = false
                        if problem == nil { dismiss() }
                    }
                }
                .disabled(title.isEmpty || focus.isEmpty || isSending)
            }
            .refusal($problem)
        }
        .presentationDetents([.medium, .large])
    }
}
