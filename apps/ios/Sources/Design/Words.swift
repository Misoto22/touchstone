import MisotoComponents
import SwiftUI

extension Step {
    var title: LocalizedStringResource {
        switch self {
        case .observe: "Look first"
        case .scout: LocalizedStringResource("role.scout", defaultValue: "Search")
        case .repair: "Fix"
        case .reproduce: "Prove"
        case .verify: "Checks"
        case .review: "Review"
        case .publish: "Publish"
        case .revisit: "Read replies"
        case .update: "Update"
        case .respond: "Answer"
        case .other: "Another step"
        }
    }

    var symbol: String {
        switch self {
        case .observe: "eye"
        case .scout: "magnifyingglass"
        case .repair: "hammer"
        case .reproduce: "testtube.2"
        case .verify: "checklist"
        case .review: "person.fill.checkmark"
        case .publish: "paperplane"
        case .revisit: "text.bubble"
        case .update: "arrow.up.circle"
        case .respond: "bubble.left"
        case .other: "circle.dashed"
        }
    }
}

extension Outcome {
    var title: LocalizedStringResource {
        switch self {
        case .proposed: "Ready to merge"
        case .waiting: "Waits for you"
        case .clean: "Nothing to fix"
        case .duplicate: "Known already"
        case .refuted: "Fix not proven"
        case .failed: "Checks failed"
        case .full: "Enough is waiting"
        case .paused: "Allowance used up"
        case .rehearsed: "Rehearsed"
        case .stopped: "Session stopped"
        case .inconclusive: "Nothing usable"
        case .blocked: "Setup failed"
        case .broken: "The project's own tests fail"
        case .closed: "Declined"
        case .stale: "Out of date"
        case .kept: "Kept as it is"
        case .superseded: "Replaced by a later run"
        case .forbidden: "Not allowed"
        case .error: "Something failed"
        case .interrupted: "Broken off"
        case .other: "Ended"
        }
    }

    var symbol: String {
        switch self {
        case .waiting: "hand.raised.fill"
        case .paused, .full: "pause.fill"
        case .clean, .proposed, .kept, .rehearsed: "checkmark"
        case .duplicate, .closed, .stale, .superseded, .other: "minus"
        default: "exclamationmark.triangle.fill"
        }
    }
}

/// What an agent is called and how it looks. One with a name of the owner's own keeps it.
struct AgentLook {
    var title: Text
    var symbol: String

    init(_ name: String) {
        (title, symbol) =
            switch name {
            case "audit": (Text("Audit"), "doc.text.magnifyingglass")
            case "security": (Text("Security"), "lock.shield")
            case "docs": (Text("Docs"), "book")
            case Run.request: (Text("Tasks"), "text.badge.checkmark")
            case "devops": (Text(verbatim: "DevOps"), "shippingbox")
            case Run.upgrade: (Text("Upgrades"), "arrow.up.circle")
            default: (Text(verbatim: name.prefix(1).uppercased() + name.dropFirst()), "sparkles")
            }
    }
}

struct AgentIcon: View {
    var name: String
    var size: CGFloat = 40

    var body: some View {
        let look = AgentLook(name)
        WorkIcon(symbol: look.symbol, tint: Hue.gray.tint, size: size)
    }
}

extension Run {
    /// What it is about, and until that is known who works on it.
    var subject: Text { title.isEmpty ? agent : Text(verbatim: title) }

    /// The program's own words say more only where something is left to do.
    var remark: String { outcome == .waiting || !fine || outcome == .kept || outcome == .rehearsed ? detail : "" }

    var agent: Text {
        let name = AgentLook(loop).title
        return if let follows { Text("\(name) on #\(String(follows))") } else { name }
    }

    var hue: Hue {
        guard let outcome else { return .blue }
        return switch outcome {
        case .waiting: .amber
        case .paused, .full: .gray
        default: !fine ? .red : outcome.symbol == "minus" ? .gray : .green
        }
    }

    /// How long it will take still, or has taken where nobody knows.
    func time(at now: Date) -> String {
        if let end = clock(at: now).end { return String(localized: "about \(length(max(end.timeIntervalSince(now), 1))) left") }
        return String(localized: "for \(length(now.timeIntervalSince(started)))")
    }

    /// What the model has its hands on, as far as the run says.
    var doing: Text? {
        guard isRunning, !tool.isEmpty else { return nil }
        return target.isEmpty ? Text(verbatim: tool) : Text(verbatim: "\(tool) \(target)")
    }
}

extension WorkflowState {
    var title: LocalizedStringResource {
        switch self {
        case .queued: "Queued"
        case .running: "Running"
        case .passed: "Passed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .unstarted: "No machine took it"
        case .other: "Ended"
        }
    }

    var symbol: String {
        switch self {
        case .queued: "clock"
        case .running: "arrow.triangle.2.circlepath"
        case .passed: "checkmark"
        case .failed, .unstarted: "xmark"
        case .cancelled, .other: "minus"
        }
    }

    var hue: Hue {
        switch self {
        case .queued, .running: .blue
        case .passed: .green
        case .failed, .unstarted: .red
        case .cancelled, .other: .gray
        }
    }
}

extension ChangeChecks {
    /// Nothing where there is nothing to say.
    var title: LocalizedStringResource? {
        switch self {
        case .passed: "Checks passed"
        case .failed: "Checks failed"
        case .running: "Checks running"
        case .none, .other: nil
        }
    }

    var hue: Hue {
        switch self {
        case .passed: .green
        case .failed: .red
        case .running: .blue
        case .none, .other: .gray
        }
    }
}

extension DevelopmentAlertSeverity {
    var title: LocalizedStringResource {
        switch self {
        case .low: "Low"
        case .moderate: "Moderate"
        case .high: "High"
        case .critical: "Critical"
        case .other: "Unknown"
        }
    }

    var hue: Hue {
        switch self {
        case .high, .critical: .red
        case .moderate: .amber
        case .low, .other: .gray
        }
    }
}

extension Allowance {
    var symbol: String { name == "five_hour" ? "clock" : "calendar" }

    var title: LocalizedStringResource {
        switch name {
        case "five_hour": "Five hours"
        case "seven_day": "Seven days"
        default: "\(name.replacing("_", with: " "))"
        }
    }

    /// Within a sentence.
    var span: LocalizedStringResource {
        switch name {
        case "five_hour": "five hours"
        case "seven_day": "seven days"
        default: title
        }
    }
}

extension ProviderWindow {
    /// The one model that it is for, or nothing where it holds for all.
    var model: String { name.drop { $0 != "," }.dropFirst().trimmingCharacters(in: .whitespaces) }

    /// As the service names it: "Week", "5 hours", "Week, Opus".
    var title: LocalizedStringResource {
        switch (name.prefix { $0 != "," }, model) {
        case ("Week", ""): LocalizedStringResource("window.week", defaultValue: "Week")
        case ("Week", _): LocalizedStringResource("window.week.model", defaultValue: "Week, \(model)")
        case ("5 hours", ""): "5 hours"
        default: "\(name)"
        }
    }
}

/// How long something took: "1m 18s".
func length(_ seconds: Double) -> String {
    seconds < 1 ? String(localized: "under 1s") : Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
}

/// The clock today, the day with it before that, by the service's clock.
func moment(_ date: Date, at now: Date) -> String {
    Calendar.current.isDate(date, inSameDayAs: now)
        ? date.formatted(.dateTime.hour().minute())
        : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
}

/// How long ago, by the service's clock: "3 days ago".
func ago(_ date: Date, at now: Date) -> String {
    let style = Date.AnchoredRelativeFormatStyle(anchor: min(date, now), presentation: .named, unitsStyle: .abbreviated)
    return now.timeIntervalSince(date) < 60 ? String(localized: "just now") : style.format(now)
}

func short(_ count: Int) -> String { count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
