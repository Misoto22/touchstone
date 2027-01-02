import Foundation
import SwiftUI

extension Automation: Identifiable {}
extension AutomationRun: Identifiable {
    /// Where its session is, once there is one.
    var talk: TalkKey? { session.isEmpty ? nil : TalkKey(machine: machine, provider: provider, id: session) }
    var isOpen: Bool { [.checking, .handing, .waiting].contains(state) }
}

extension Automation {
    /// The last time that it did something, or that it should have: a time with nothing to do says nothing about how it is.
    var latest: AutomationRun? { runs.first { ![.nothing, .skipped, .withdrawn].contains($0.state) } }
    var plan: AutomationPlan { AutomationPlan(name: name, when: when, machine: machine, wish: wish, condition: condition) }
    /// The last part of where it works.
    var spot: String { (wish.repository.isEmpty ? wish.folder : wish.repository).split(separator: "/").last.map(String.init) ?? "" }
}

extension AutomationWhen {
    /// In the words that somebody would use.
    var words: Text {
        switch kind {
        case .hourly: minute == 0 ? Text("Every hour") : Text("Every hour at \(minute, format: .number.precision(.integerLength(2))) past")
        case .daily: Text("Every day at \(time)")
        case .weekdays: Text("Weekdays at \(time)")
        case .weekly: Text("Every \(Self.name(of: day)) at \(time)")
        case .cron: Text(verbatim: cron).font(.code(.footnote))
        case .failure: Text("When CI or CD fails, \(most) times a day at most")
        }
    }

    var time: String { Self.clock(hour, minute) }

    static func clock(_ hour: Int, _ minute: Int) -> String {
        let day = Calendar.current.startOfDay(for: .now)
        // Not on the night on which the clocks are changed.
        return (Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day).formatted(.dateTime.hour().minute())
    }

    /// Monday is 1, and the calendar begins with Sunday.
    static func name(of day: Int) -> String { Calendar.current.standaloneWeekdaySymbols[day % 7] }
}

extension AutomationWhenKind {
    var title: LocalizedStringResource {
        switch self {
        case .hourly: "Every hour"
        case .daily: "Every day"
        case .weekdays: "Weekdays"
        case .weekly: "Every week"
        case .cron: "Cron"
        case .failure: "When CI fails"
        }
    }
}

/// When something will be: the clock today, and the day with it after that.
func coming(_ date: Date, at now: Date) -> String {
    let calendar = Calendar.current, clock = date.formatted(.dateTime.hour().minute())
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    return switch days {
    case ...0: clock
    case 1: String(localized: "Tomorrow \(clock)")
    case 2..<7: date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    default: date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

extension AutomationRunState {
    var title: LocalizedStringResource {
        switch self {
        case .checking: "Looks whether there is something to do"
        case .handing: "Begins now"
        case .waiting: "Waits for its machine"
        case .begun: "Session begun"
        case .nothing: "Nothing to do"
        case .skipped: "Left out"
        case .missed: "Missed while the computer was off"
        case .failed: "Did not begin"
        case .unsure: "May have begun. Look on the machine."
        case .withdrawn: "Called off"
        case .other: "Ended"
        }
    }

    var symbol: String {
        switch self {
        case .checking: "magnifyingglass"
        case .handing: "arrow.up"
        case .waiting: "clock"
        case .begun: "checkmark"
        case .nothing: "moon.zzz"
        case .skipped: "forward.end"
        case .missed: "powersleep"
        case .failed: "exclamationmark.triangle"
        case .unsure: "questionmark"
        case .withdrawn, .other: "minus"
        }
    }

    var hue: Hue {
        switch self {
        case .checking, .handing: .blue
        case .waiting, .missed, .unsure: .amber
        case .begun: .green
        case .failed: .red
        case .nothing, .skipped, .withdrawn, .other: .gray
        }
    }
}

/// Something worth doing again and again, for who does not know yet what.
enum StartingPoint: String, CaseIterable, Identifiable {
    case issues, checks, packages, notes

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .issues: "Morning round"
        case .checks: "Keep CI green"
        case .packages: "Packages up to date"
        case .notes: "Notes of the week"
        }
    }

    var symbol: String {
        switch self {
        case .issues: "sun.horizon"
        case .checks: "checklist"
        case .packages: "shippingbox"
        case .notes: "doc.text"
        }
    }

    var text: LocalizedStringResource {
        switch self {
        case .issues: "Read the issues and comments since yesterday. Say what matters most, and fix what is small and clear."
        case .checks: "CI or a deployment of this project failed. Find out why and fix the cause."
        case .packages: "Bring the dependencies up to date, one after the other. Run the tests after each, leave out what breaks them, and say what changed."
        case .notes: "Read what was merged this week and write short release notes for the people who use this."
        }
    }

    var when: AutomationWhen {
        switch self {
        case .issues: AutomationWhen(kind: .weekdays, hour: 9, minute: 0, day: 1, cron: "", most: 3)
        case .checks: AutomationWhen(kind: .failure, hour: 9, minute: 0, day: 1, cron: "", most: 3)
        case .packages: AutomationWhen(kind: .weekly, hour: 8, minute: 0, day: 1, cron: "", most: 3)
        case .notes: AutomationWhen(kind: .weekly, hour: 17, minute: 0, day: 5, cron: "", most: 3)
        }
    }

    var condition: String { "" }
    var mode: MannerMode { self == .notes ? .plan : self == .checks ? .auto : .edits }
    /// What its commits mostly are, where the project knows that word.
    var type: String { self == .packages ? "chore" : "fix" }
    /// What only reads needs no branch.
    var isApart: Bool { self != .notes }
}
