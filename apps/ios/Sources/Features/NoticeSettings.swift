import MisotoMotion
import MisotoTheme
import SwiftUI

/// Whether this phone tells what is new, and of what.
struct NoticeSettings: View {
    var notices: Notices
    @AppStorage(Notices.isOnKey) private var isOn = false
    @State private var isRefused = false
    @State private var wanted: Set<News.Kind> = []
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding { isOn } set: { turn($0) }) { SettingLabel("Notifications", "bell.badge.fill", .red) }
                if isRefused {
                    Button("Allow notifications in Settings", systemImage: "arrow.up.forward.app") {
                        if let url = SystemSettings.notifications { openURL(url) }
                    }
                }
            } footer: {
                Text("With the app closed, iOS decides when it may look, so these can come late.")
            }
            if isOn {
                Section("Tell me about") {
                    ForEach(News.Kind.allCases, id: \.self) { kind in
                        Toggle(isOn: Binding { wanted.contains(kind) } set: { isWanted in
                            notices.tell(kind, isWanted)
                            if isWanted { wanted.insert(kind) } else { wanted.remove(kind) }
                        }) { SettingLabel(kind.title, kind.symbol, kind.hue) }
                    }
                }
            }
        }
        .animation(Moves.news, value: isOn).animation(Moves.news, value: isRefused)
        .font(.app(.body)).scrollContentBackground(.hidden).sheetGround().navigationTitle("Notifications").toolbarTitleDisplayMode(.inline)
        .onAppear { wanted = Set(News.Kind.allCases.filter(notices.tells)) }
        // Again after a visit to the settings of iOS.
        .task(id: phase) { if isOn { isRefused = await notices.isSilenced() } }
    }

    private func turn(_ on: Bool) {
        guard on else { return notices.turnOff() }
        Task { isRefused = await !notices.turnOn() }
    }
}

extension News.Kind {
    var title: LocalizedStringResource {
        switch self {
        case .sessions: "Sessions that are done"
        case .waiting: "Pull requests that wait for me"
        case .failing: "Failing workflows"
        case .holes: "Security holes"
        case .finished: "Finished tasks"
        }
    }

    var symbol: String { switch self { case .sessions: "bubble.left.and.bubble.right.fill"; case .waiting: "hand.raised.fill"; case .failing: "xmark.octagon.fill"; case .holes: "lock.shield.fill"; case .finished: "checkmark.circle.fill" } }
    var hue: Hue { switch self { case .sessions: .blue; case .waiting: .amber; case .failing: .red; case .holes: .red; case .finished: .green } }
}
