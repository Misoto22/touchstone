import MisotoComponents
import MisotoTheme
import SwiftUI

/// One provider's program on one machine: the way until it can work there, and then its account, its quotas and what can be done.
struct ProgramPage: View {
    var machineID: String
    var id: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Page(name: Text(verbatim: ProviderLook.name(id)), refresh: app.readProviders) {
            LoadedContent(loaded: app.providers) { providers, _ in
                if app.control.value == nil { Pending(trouble: app.control.trouble) } else if let machine = app.control.value?.machines.first(where: { $0.id == machineID }),
                    let provider = providers.first(where: { $0.id == id }), let there = provider.environments?.first(where: { $0.machine == machineID })
                {
                    content(provider, there, on: machine)
                } else { EmptyScene("This is no longer listed", systemImage: "sparkles") }
            }
        }
        .named(Text(verbatim: ProviderLook.name(id)))
        .follows(.control)
        .follows(.providers)
    }

    @ViewBuilder
    private func content(_ provider: Provider, _ there: ProviderThere, on machine: Machine) -> some View {
        let jobs = app.control.value?.jobs.filter { $0.target == "\(machine.id)/\(id)" } ?? []
        let job = jobs.first { $0.isGoing } ?? jobs.first { $0.ok == false }
        HStack(spacing: 14) {
            ProviderIcon(id: id, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: provider.name).font(.app(.title2))
                HStack(spacing: 6) {
                    SystemMark(kind: machine.kind)
                    Text(verbatim: machine.name)
                    Text(verbatim: "·").accessibilityHidden(true)
                    there.sign
                }
                .font(.app(.subheadline, .medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        if there.isInstalled == nil, there.problem.isEmpty { Pending() } else if there.isInstalled == false || there.isSignedIn == false {
            WayIn(machine: machine, id: id, there: there, job: job)
        } else {
            if let job { ProgramJob(job: job) }
            if there.isSignedIn == true { AccountRow(provider: id, there: there) }
            if !there.windows.isEmpty {
                VStack(alignment: .leading, spacing: 16) { ForEach(Array(there.windows.enumerated()), id: \.offset) { _, window in WindowLine(window: window) } }.padding(Space.margin).card()
            }
            VStack(spacing: 0) {
                if there.isSignedIn != true {
                    deed("Sign in", "person.crop.circle.badge.plus", .signIn)
                    Between()
                }
                deed("Update", "arrow.up.circle", .update)
                if there.isSignedIn == true {
                    Between()
                    deed("Sign out", "rectangle.portrait.and.arrow.right", .signOut, question: "Sign out on \(machine.name)? Agents there stop working with it.")
                }
            }
            .rows().disabled(job?.isGoing == true)
        }
        let others = (provider.environments ?? []).filter { $0.machine != machine.id }
        if !others.isEmpty {
            RowSection("On your other machines") {
                ForEach(others) { other in
                    if let place = app.control.value?.machines.first(where: { $0.id == other.machine }) {
                        NavigationLink(value: Place.program(id, on: place.id)) {
                            Row(title: Text(verbatim: other.name), way: .on) { MachineIcon(machine: place) } detail: { other.sign } end: {
                                if let most = other.windows.max(by: { $0.used < $1.used }) { EndUse(share: most.used) }
                            } under: {}
                        }
                        .buttonStyle(Pressable())
                    }
                }
            }
        }
    }

    private func deed(_ title: LocalizedStringResource, _ symbol: String, _ deed: ProgramDeed, question: LocalizedStringResource? = nil) -> some View {
        Act(title, symbol: symbol, role: deed == .signOut ? .destructive : nil, question: question) { try await app.command(.program(machine: machineID, provider: id, deed: deed, account: "default")) }
            .font(.app(.callout, .medium)).foregroundStyle(deed == .signOut ? Hue.red.words : Hue.blue.words)
            .frame(maxWidth: .infinity, minHeight: Ground.plain, alignment: .leading).padding(.horizontal, Space.margin).contentShape(.rect)
            .buttonStyle(Pressable())
    }
}

/// What is left to do until it can work here, one step after the other, each with what it means.
private struct WayIn: View {
    var machine: Machine
    var id: String
    var there: ProviderThere
    /// What goes on, or what failed last.
    var job: Job?
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme

    private enum Step: Int, CaseIterable { case install, signIn, work }
    private static let mark: CGFloat = 30
    private var now: Step { there.isInstalled == false ? .install : .signIn }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Step.allCases, id: \.self) { step in
                HStack(alignment: .top, spacing: Space.gap) {
                    VStack(spacing: 4) {
                        mark(step)
                        if step != .work { Capsule().fill(step.rawValue < now.rawValue ? Hue.green.tint.ink : theme.hairline).frame(width: 2).frame(minHeight: 14, maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(step)).font(.app(.callout, .semibold)).foregroundStyle(step.rawValue > now.rawValue ? theme.secondaryInk : theme.ink)
                        Text(words(step)).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        if step == now { action.padding(.top, 10) }
                    }
                    .padding(.top, 4).padding(.bottom, step == .work ? 0 : 20)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.margin).card()
    }

    @ViewBuilder
    private var action: some View {
        if let job { ProgramJob(job: job, isCard: false).padding(.bottom, job.isGoing ? 0 : 10) }
        if job?.isGoing != true {
            Act(now == .install ? "Install" : "Sign in", symbol: now == .install ? "arrow.down.circle" : "safari") { try await app.command(.program(machine: machine.id, provider: id, deed: now == .install ? .install : .signIn, account: "default")) }
                .font(.app(.subheadline, .semibold)).buttonStyle(.prominent).buttonBorderShape(.capsule).tint(theme.accent).foregroundStyle(theme.colors.onAccent)
        }
    }

    private func mark(_ step: Step) -> some View {
        let isDone = step.rawValue < now.rawValue, hue: Hue = isDone ? .green : step == now ? .blue : .gray
        return Image(systemName: isDone ? "checkmark" : step == .install ? "arrow.down" : step == .signIn ? "person" : "sparkles")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(hue.words).frame(width: Self.mark, height: Self.mark).background(hue.tint.soft, in: .circle).accessibilityHidden(true)
    }

    private func title(_ step: Step) -> LocalizedStringResource {
        switch step {
        case .install: step.rawValue < now.rawValue ? "Installed" : "Install on \(machine.name)"
        case .signIn: "Sign in with your subscription"
        case .work: "Ready to work"
        }
    }

    private func words(_ step: Step) -> LocalizedStringResource {
        switch step {
        case .install: "With the installer that the provider itself publishes."
        case .signIn: "On the provider's own page in your browser. Touchstone never sees your password."
        case .work: "Agents and sessions can run on this machine, and its quota shows up here."
        }
    }
}
