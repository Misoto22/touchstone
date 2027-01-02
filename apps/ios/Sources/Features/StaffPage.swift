import MisotoComponents
import MisotoTheme
import SwiftUI

/// Who does what in one repository. What is chosen here stands above the project's own settings until it is taken back.
struct StaffPage: View {
    var repository: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let place = (app.projects.value ?? []).flatMap(\.repositories).first { $0.repository == repository }
        Page(name: Ground.isTable ? Text("Models") : Text(verbatim: place?.name ?? repository), refresh: app.readProjects) {
            LoadedContent(loaded: app.providers) { providers, _ in
                if let place, let staff = place.models {
                    Head(title: Text(verbatim: place.name), detail: Text("Provider, model and effort for each role")) { ProjectTile(place, size: 56) }
                    ForEach(Staff.Role.allCases) { role in
                        RoleCard(role: role, choice: staff[role], isOwn: staff.chosen?.contains(role.rawValue) == true, providers: providers) { choice in
                            try await app.change(.giveRole(repository: repository, role: role.rawValue, choice: choice))
                        }
                    }
                } else if app.projects.value == nil { Pending(trouble: app.projects.trouble) } else { Gone() }
            }
        }
        .task {
            if app.providers.value == nil { await app.readProviders() }
            if app.projects.value == nil { await app.readProjects() }
        }
    }
}

private struct RoleCard: View {
    var role: Staff.Role
    var choice: Choice?
    /// It was chosen from the app.
    var isOwn: Bool
    var providers: [Provider]
    var give: (Choice?) async throws -> Void
    @State private var isSending = false
    @State private var problem: String?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if let choice { ProviderIcon(id: choice.provider) } else { WorkIcon(symbol: role.symbol, tint: Hue.gray.tint, size: 40) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(role.title).font(.app(.headline)).foregroundStyle(theme.ink)
                    Text(role.purpose).font(.app(.footnote)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if isSending { Spinner(size: 20) }
            }
            .padding(Space.margin)
            let provider = providers.first { $0.id == choice?.provider }, model = provider?.models.first { $0.name == choice?.name }
            line
            ChoiceLine(title: "Provider", words: choice.map { provider?.name ?? ProviderLook.name($0.provider) } ?? String(localized: "Nobody"), tech: choice?.provider ?? "", selection: Binding { choice?.provider ?? "" } set: { change(to: $0) }) {
                if choice == nil { Text("Nobody").tag("") }
                ForEach(providers.filter { !$0.models.isEmpty || $0.id == choice?.provider }) { Marked($0.name, by: $0.id).tag($0.id) }
            }
            if let choice {
                line
                ChoiceLine(title: "Model", words: model?.title ?? (choice.name.isEmpty ? String(localized: "Its own default") : choice.name), selection: Binding { choice.name } set: { name in
                    let efforts = provider?.models.first { $0.name == name }?.efforts ?? []
                    send(Choice(provider: choice.provider, name: name, effort: efforts.contains(choice.effort) ? choice.effort : ""))
                }) {
                    Text("Its own default").tag("")
                    ForEach(provider?.models ?? []) { Text(verbatim: $0.title).tag($0.name) }
                }
                let efforts = model?.efforts ?? []
                if !efforts.isEmpty {
                    line
                    ChoiceLine(title: "Effort", words: choice.effort.isEmpty ? String(localized: "Its own default") : choice.effort, selection: Binding { choice.effort } set: { send(Choice(provider: choice.provider, name: choice.name, effort: $0)) }) {
                        Text("Its own default").tag("")
                        ForEach(efforts, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                }
            }
            if isOwn {
                line
                Button { send(nil) } label: { Text("Back to the project's settings").font(.app(.subheadline, .medium)).padding(.horizontal, Space.margin).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(theme.accent)
            }
        }
        .rows().disabled(isSending)
        .refusal($problem)
    }

    private var line: some View { Between() }

    private func change(to id: String) {
        guard let provider = providers.first(where: { $0.id == id }), id != choice?.provider else { return }
        send(Choice(provider: id, name: provider.models.first?.name ?? "", effort: ""))
    }

    private func send(_ choice: Choice?) {
        isSending = true
        Task {
            defer { isSending = false }
            problem = await whyRefused { try await give(choice) }
        }
    }
}

extension Staff.Role {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .author: "Author"
        case .reviewer: "Reviewer"
        case .scout: "Scout"
        case .spare: "Spare"
        }
    }

    fileprivate var purpose: LocalizedStringResource {
        switch self {
        case .author: "Writes the code and the tests"
        case .reviewer: "Reviews each PR before it is opened"
        case .scout: "Reads the code and looks for problems"
        case .spare: "Takes over when the author's quota is used up"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .author: "pencil.line"
        case .reviewer: "checkmark.seal"
        case .scout: "magnifyingglass"
        case .spare: "person.badge.clock"
        }
    }
}
