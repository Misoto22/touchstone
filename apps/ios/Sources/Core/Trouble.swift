import Foundation

/// How each kind of trouble is told: what happened and what to do.
extension Trouble {
    init(_ error: any Error) {
        self = switch error {
        case let trouble as Trouble: trouble
        case let error as URLError where [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(error.code): .Offline
        default: .Away
        }
    }

    /// It passes by itself, and the app keeps looking for when it does.
    var isConnection: Bool { self == .Offline || self == .Away }

    var symbol: String {
        switch self {
        case .Offline: "wifi.slash"
        case .Told: "exclamationmark.bubble"
        default: "desktopcomputer.trianglebadge.exclamationmark"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .Offline: "You're offline"
        case .Away: "Your computer does not answer"
        case .Unnamed: "Not reached through Tailscale"
        case .Refused: "This account may not look"
        case .Stranger: "No Touchstone at this address"
        case .Mismatch: "App and computer have different versions"
        case .Told: "This cannot be shown"
        case .Fault: "Touchstone could not read this"
        }
    }

    var advice: LocalizedStringResource {
        switch self {
        case .Offline: "This loads by itself as soon as you have a connection."
        case .Away: "It may be asleep, or Touchstone does not run on it. This loads by itself when it answers."
        case .Unnamed: "Use the address that tailscale serve shows, which says who is asking."
        case .Refused: "Run touchstone setup again on that computer, or start touchstone serve with --allow and your Tailscale login."
        case .Stranger: "Something else answered there. Check the address in the settings."
        case .Mismatch: "Update Touchstone on both, and start touchstone serve again."
        case .Told(let problem): "\(problem)"
        case .Fault: "What went wrong is in the log of touchstone serve."
        }
    }
}
