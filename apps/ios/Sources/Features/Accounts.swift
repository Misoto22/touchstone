import MisotoComponents
import MisotoTheme
import SwiftUI

/// The accounts of a provider on this machine: what each has used, which one works, and one more.
struct AccountSection: View {
    var provider: Provider
    var here: ProviderThere
    @Environment(AppModel.self) private var app
    @State private var naming: Naming?
    @State private var problem: String?

    var body: some View {
        RowSection("Accounts") {
            ForEach(provider.accounts) { account in
                Row(title: Text(verbatim: account.title), endsInControl: true) { WorkIcon(symbol: "person.crop.circle", tint: Hue.gray.tint, size: Space.icon) } detail: {
                    if account.isSignedIn == false { Sign(Text("Signed out"), "person.slash", .amber) } else if !account.plan.isEmpty { Text(verbatim: account.plan).oneLine() }
                } end: {
                    HStack(spacing: 4) {
                        if let used = account.windows.filter(\.model.isEmpty).map(\.used).max() { EndUse(share: used).padding(.trailing, 12) }
                        Group {
                            if account.isSignedIn == false { Button("Sign in") { signIn(account) } } else if account.isOn { Text(LocalizedStringResource("account.used", defaultValue: "In use")).font(.app(.footnote)) } else { Button("Use") { use(account.id) } }
                        }
                        .buttonStyle(.quiet).font(.app(.footnote, .medium)).frame(minWidth: 68)
                        Menu { Button("Rename", systemImage: "pencil") { naming = Naming(account: account.id, name: account.isNamed ? account.name : "") } } label: { MoreMark() }.accessibilityLabel(Text("More"))
                    }
                } under: {}
            }
            Button { naming = Naming(account: nil, name: "") } label: {
                Row(title: Text("Add an account")) { WorkIcon(symbol: "plus", tint: Hue.gray.tint, size: Space.icon) } detail: {} end: {} under: {}
            }
            .buttonStyle(Pressable())
        }
        .naming($naming) { account, name in
            if let account {
                try await app.client?.perform(.nameAccount(provider: provider.id, machine: here.machine, account: account, name: name))
            } else if let added = try await app.client?.perform(.addAccount(name: name)).id {
                try await app.client?.perform(.program(machine: here.machine, provider: provider.id, deed: .signIn, account: added))
                await app.readControl()
            }
            await app.readProviders()
        }
        .refusal($problem)
    }

    private func use(_ account: String) {
        Task {
            problem = await whyRefused { try await app.client?.perform(.useAccount(provider: provider.id, account: account)) }
            await app.readProviders()
        }
    }

    private func signIn(_ account: ProviderAccount) {
        Task {
            problem = await whyRefused { try await app.client?.perform(.program(machine: here.machine, provider: provider.id, deed: .signIn, account: account.id)) }
            await app.readControl()
        }
    }
}

/// Opens what else can be done with a line. On the Mac its dots end where the line ends.
struct MoreMark: View {
    static let width = Ground.isTable ? 28 : Ground.touch
    @Environment(\.misotoTheme) private var theme
    var body: some View { Image(systemName: "ellipsis").foregroundStyle(theme.secondaryInk).frame(width: Self.width, height: Ground.touch, alignment: Ground.isTable ? .trailing : .center).contentShape(.rect) }
}

extension ProviderAccount {
    var isNamed: Bool { name != id }
    /// The one that is there without any setting has no name until its owner gives it one.
    var title: String { !isNamed && id == "default" ? String(localized: "Main") : name }
}

/// The name of the login on one machine, for any provider.
struct AccountRow: View {
    var provider: String
    var there: ProviderThere
    @Environment(AppModel.self) private var app
    @Environment(\.misotoTheme) private var theme
    @State private var naming: Naming?

    private var name: String { there.accountName ?? "" }

    var body: some View {
        Button { naming = Naming(account: there.account ?? "default", name: name) } label: {
            HStack(spacing: 8) {
                Text("Account").foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                (name.isEmpty ? Text("Give it a name") : Text(verbatim: name)).lineLimit(1)
                Image(systemName: "pencil").imageScale(.small).accessibilityHidden(true)
            }
            .font(.app(.callout)).foregroundStyle(theme.secondaryInk)
            .padding(.horizontal, Space.margin).frame(minHeight: Ground.plain).contentShape(.rect)
        }
        .buttonStyle(Pressable()).card()
        .naming($naming) { account, name in
            try await app.client?.perform(.nameAccount(provider: provider, machine: there.machine, account: account ?? "default", name: name))
            await app.readProviders()
        }
    }
}

/// What is being named: an account, or one that is to be added.
struct Naming: Identifiable {
    var account: String?
    var name: String
    var id: String { account ?? "" }
}

private struct NamingAlert: ViewModifier {
    @Binding var naming: Naming?
    var save: (String?, String) async throws -> Void
    @State private var name = ""
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: naming?.id) { name = naming?.name ?? "" }
            .asksFor(
                naming?.account == nil ? Text("Add an account") : Text("Name of the account"), isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } },
                note: naming?.account == nil ? Text("You sign in on the page of the provider. Nothing of it is kept here.") : Text("Only you see this name.")
            ) { TextField("Work, private …", text: $name) } answers: {
                let account = naming?.account, wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
                Button(account == nil ? "Add and sign in" : "Save") { Task { problem = await whyRefused { try await save(account, wanted) } } }
                    .disabled(account == nil && wanted.isEmpty)
            }
            .refusal($problem)
    }
}

extension View {
    fileprivate func naming(_ naming: Binding<Naming?>, save: @escaping (String?, String) async throws -> Void) -> some View { modifier(NamingAlert(naming: naming, save: save)) }
}
