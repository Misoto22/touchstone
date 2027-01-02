import Foundation
@preconcurrency import UserNotifications

/// Notifications made on the phone: iOS wakes the app now and then, the app asks the computer how things stand, and tells
/// what is new. No push service, and nothing leaves the tailnet.
@MainActor
final class Notices: NSObject {
    static let refreshTask = "com.misoto22.touchstone.refresh"
    /// The owner turns them on in the settings.
    static let isOnKey = "notifies"
    private static let mutedKey = "muted"
    private static let toldKey = "told"
    private static let busyKey = "busy.talks"
    private static let askingKey = "notices.asking"
    private static let most = 3

    /// Opens the page of a project.
    var onOpen: (String) -> Void = { _ in }
    var onOpenTalk: (TalkKey) -> Void = { _ in }
    private let center = UNUserNotificationCenter.current()
    private let store: UserDefaults
    /// As it was set last.
    private var badge: Int?

    init(store: UserDefaults = .standard) { self.store = store }

    func start() { center.delegate = self }

    var isOn: Bool { store.bool(forKey: Self.isOnKey) }

    func tells(_ kind: News.Kind) -> Bool { !(store.stringArray(forKey: Self.mutedKey) ?? []).contains(kind.rawValue) }

    func tell(_ kind: News.Kind, _ isWanted: Bool) {
        let others = (store.stringArray(forKey: Self.mutedKey) ?? []).filter { $0 != kind.rawValue }
        store.set(isWanted ? others : others + [kind.rawValue], forKey: Self.mutedKey)
    }

    /// False where iOS, or the owner in its settings, does not allow it.
    func turnOn() async -> Bool {
        #if DEBUG
            if Fixture.says("notifications") {
                store.set(true, forKey: Self.isOnKey)
                return true
            }
        #endif
        let isAllowed = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        store.set(isAllowed, forKey: Self.isOnKey)
        return isAllowed
    }

    /// They were turned on here, and off again in the settings of iOS.
    func isSilenced() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return isOn && status == .denied
    }

    /// The app is in front, which shows all of it.
    func clear() { center.removeAllDeliveredNotifications() }

    func turnOff() {
        badge = nil
        store.set(false, forKey: Self.isOnKey)
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0)
    }

    /// The owner has it in front of them, or nobody does, and then the new part of it is told.
    func take(_ outlook: Outlook, isSeen: Bool) async {
        let told = store.stringArray(forKey: Self.toldKey), new = outlookNews(outlook: outlook, told: told).map(News.init)
        store.set(outlookTold(outlook: outlook, told: told), forKey: Self.toldKey)
        guard isOn else { return }
        let count = outlook.needing.count
        if count != badge { try? await center.setBadgeCount(count) }
        badge = count
        guard !isSeen else { return }
        let wanted = new.filter { tells($0.kind) }
        for (index, each) in wanted.prefix(Self.most).enumerated() {
            let content = UNMutableNotificationContent()
            if index == Self.most - 1, wanted.count > Self.most {
                // Of all projects, so that it only opens the app.
                content.title = "Touchstone"
                content.body = String(localized: "\(wanted.count - index) more things are new")
            } else {
                (content.title, content.body, content.threadIdentifier) = (each.project, each.words, each.project)
                content.userInfo = ["project": each.project]
            }
            content.sound = index == 0 ? .default : nil
            try? await center.add(UNNotificationRequest(identifier: each.id, content: content, trigger: nil))
        }
    }

    /// Tells of each session that was at work when somebody last looked, and is no longer.
    /// A muted one is followed as well, so that what it did in the meantime is not told later.
    func take(_ talks: [Talk], isSeen: Bool, isMuted: (TalkKey) -> Bool) async {
        func name(_ talk: Talk) -> String { [talk.machine, talk.provider, talk.id].joined(separator: "\n") }
        let before = Set(store.stringArray(forKey: Self.busyKey) ?? [])
        let ended = talks.filter { !$0.isBusy && before.contains(name($0)) && !isMuted($0.key) }
        // One whose machine does not answer now is still waited for.
        let known = Set(talks.map(name))
        store.set(Array(before.subtracting(known).union(talks.filter(\.isBusy).map(name))).sorted(), forKey: Self.busyKey)
        let asking = talks.filter(\.asks), told = Set(store.stringArray(forKey: Self.askingKey) ?? [])
        store.set(asking.map(name).sorted(), forKey: Self.askingKey)
        guard isOn, !isSeen, tells(.sessions) else { return }
        for talk in asking.filter({ !told.contains(name($0)) && !isMuted($0.key) }).prefix(Self.most) {
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (talk.name, String(localized: "Waits for your answer"), .default)
            content.userInfo = ["session": [talk.machine, talk.provider, talk.id]]
            try? await center.add(UNNotificationRequest(identifier: "ask \(name(talk))", content: content, trigger: nil))
        }
        for talk in ended.prefix(Self.most) {
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (talk.name, String(localized: "Finished in \(talk.project)"), .default)
            content.userInfo = ["session": [talk.machine, talk.provider, talk.id]]
            try? await center.add(UNNotificationRequest(identifier: "session \(name(talk))", content: content, trigger: nil))
        }
    }

    func forget() {
        store.removeObject(forKey: Self.busyKey)
        store.removeObject(forKey: Self.askingKey)
        store.removeObject(forKey: Self.toldKey)
        turnOff()
    }

}

extension Notices: UNUserNotificationCenterDelegate {
    /// Not the async form: that one answers iOS on another thread, where the app would end.
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void
    ) {
        if let parts = response.notification.request.content.userInfo["session"] as? [String], parts.count == 3 {
            MainActor.assumeIsolated { onOpenTalk(.init(machine: parts[0], provider: parts[1], id: parts[2])) }
        }
        if let project = response.notification.request.content.userInfo["project"] as? String { MainActor.assumeIsolated { onOpen(project) } }
        done()
    }
}
