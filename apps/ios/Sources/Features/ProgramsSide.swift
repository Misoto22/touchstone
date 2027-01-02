import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// The programs of the providers on one machine: whether they are there and signed in, what is left, and who works as a rule.
struct Programs: View {
    var machine: Machine
    @Environment(AppModel.self) private var app

    var body: some View {
        LoadedContent(loaded: app.providers) { providers, _ in
            ForEach(app.control.value?.jobs.filter { $0.target.hasPrefix("\(machine.id)/") && $0.isGoing } ?? []) { ProgramJob(job: $0) }
            if let usual = app.talks.value?.environments.first(where: { $0.machine == machine.id })?.usual { UsualModel(machine: machine.id, usual: usual, providers: providers) }
            RowSection("Programs") {
                ForEach(providers) { provider in
                    if let there = provider.environments?.first(where: { $0.machine == machine.id }) {
                        NavigationLink(value: Place.program(provider.id, on: machine.id)) { ProgramRow(provider: provider, there: there) }.buttonStyle(Pressable())
                    }
                }
                LocalLine(machine: machine.id)
            }
        }
        .follows(.locals, .studios)
        .task {
            await app.readProviders()
            await app.readTalks()
        }
    }
}

extension ProviderThere {
    var sign: Sign {
        if !problem.isEmpty, isInstalled != false, isSignedIn != false { return Sign(Text(verbatim: problem), "exclamationmark.triangle", .amber) }
        if isInstalled == false { return Sign(Text("Not installed"), "circle.dashed", .gray) }
        if isSignedIn == false { return Sign(Text("Signed out"), "person.slash", .amber) }
        if isSignedIn == true { return Sign(plan.isEmpty ? Text("Signed in") : Text(verbatim: plan), "checkmark.circle", .green) }
        return Sign(Text("Not asked yet"), "clock", .gray)
    }
}

private struct ProgramRow: View {
    var provider: Provider
    var there: ProviderThere

    var body: some View {
        Row(title: Text(verbatim: provider.name), way: .on) { ProviderIcon(id: provider.id) } detail: { there.sign } end: {
            if let most = there.windows.max(by: { $0.used < $1.used }) { EndUse(share: most.used) }
        } under: {}
    }
}

/// An install or a sign-in that goes on. Where it waits for a page, the page and its code.
struct ProgramJob: View {
    var job: Job
    /// Not where it stands in one already.
    var isCard = true
    @State private var answer = ""
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: Space.gap) {
                ProviderIcon(id: job.target.split(separator: "/").last.map(String.init) ?? "")
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: job.title).font(.app(.headline)).foregroundStyle(theme.ink)
                    Text(job.question != nil ? "Waits for you" : job.ok == false ? "Failed" : "Goes on").font(.app(.subheadline)).foregroundStyle(theme.secondaryInk)
                }
                Spacer(minLength: 0)
                if job.isGoing { Act("Stop", symbol: "stop.fill") { try await app.command(.stop(job: job.id)) }.labelStyle(.iconOnly).buttonStyle(.quiet).buttonBorderShape(.circle).controlSize(.small) }
            }
            if job.isGoing, let question = job.question {
                if !question.code.isEmpty {
                    HStack { Text(verbatim: question.code).font(.code(.title2, .semibold)).foregroundStyle(theme.ink).textSelection(.enabled); Spacer(); Button("Copy", systemImage: "doc.on.doc") { Clipboard.put(question.code) }.labelStyle(.iconOnly) }
                }
                if let url = URL(string: question.url), url.scheme == "https" {
                    Link(destination: url) { Label("Open \(url.host() ?? "")", systemImage: "safari").font(.app(.callout, .semibold)).frame(maxWidth: Ground.namesOnPage ? nil : .infinity, minHeight: Ground.namesOnPage ? nil : 44) }.buttonStyle(.prominent).tint(theme.accent).foregroundStyle(theme.colors.onAccent)
                }
                if question.wantsAnswer {
                    HStack {
                        TextField("The code from that page", text: $answer).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                        Act("Send", symbol: "arrow.up") {
                            let code = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                            try await app.command(.answer(job: job.id, text: code))
                            answer = ""
                        }
                        .labelStyle(.iconOnly).buttonStyle(.prominent).buttonBorderShape(.circle).tint(theme.accent).disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .font(.app(.callout)).padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 48).background(theme.ink.opacity(0.05), in: .capsule)
                }
            } else if !job.detail.isEmpty {
                Text(verbatim: job.detail).font(.code(.caption)).foregroundStyle(job.ok == false ? Hue.red.words : theme.secondaryInk).lineLimit(4).textSelection(.enabled)
            }
        }
        .padding(Space.margin).modifier(CardIf(isCard: isCard))
    }
}

private struct CardIf: ViewModifier {
    var isCard: Bool
    func body(content: Content) -> some View { if isCard { content.card() } else { content } }
}

/// Who works on this machine where nothing else was chosen.
private struct UsualModel: View {
    var machine: String
    var usual: Manner
    var providers: [Provider]
    @State private var wanted: Manner?
    @State private var problem: String?
    @Environment(AppModel.self) private var app

    var body: some View {
        let now = wanted ?? usual, provider = providers.first { $0.id == now.provider }, model = provider?.models.first { $0.name == now.name }
        RowSection("Works as a rule", inset: 0) {
            ChoiceLine(title: "Provider", words: ProviderLook.name(now.provider), tech: now.provider, selection: part(\.provider) { $0.name = ""; $0.effort = "" }) { ForEach(["claude", "codex"], id: \.self) { Text(verbatim: ProviderLook.name($0)).tag($0) } }
            ChoiceLine(title: "Model", words: now.name.isEmpty ? String(localized: "As usual") : model?.title ?? now.name, selection: part(\.name) { $0.effort = "" }) {
                Text("As usual").tag("")
                ForEach(provider?.models ?? []) { Text(verbatim: $0.title).tag($0.name) }
            }
            if let efforts = model?.efforts, !efforts.isEmpty {
                ChoiceLine(title: "Effort", words: now.effort.isEmpty ? String(localized: "As usual") : now.effort, selection: part(\.effort)) { Text("As usual").tag(""); ForEach(efforts, id: \.self) { Text(verbatim: $0).tag($0) } }
            }
            ChoiceLine(title: "May do", words: String(localized: now.mode.title), selection: part(\.mode)) { ForEach(MannerMode.allCases, id: \.self) { Text($0.title).tag($0) } }
        }
        .refusal($problem)
    }

    private func part<Value: Hashable>(_ path: WritableKeyPath<Manner, Value>, then: ((inout Manner) -> Void)? = nil) -> Binding<Value> {
        Binding { (wanted ?? usual)[keyPath: path] } set: { value in
            var next = wanted ?? usual
            next[keyPath: path] = value
            then?(&next)
            wanted = next
            Task {
                problem = await whyRefused { try await app.client?.perform(.setUsual(machine: machine, manner: next)) }
                await app.readTalks()
                wanted = nil
            }
        }
    }
}
