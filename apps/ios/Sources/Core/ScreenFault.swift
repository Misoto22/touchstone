import Foundation

/// Why the screen of a Mac is not shown or cannot be used. The code is the same in every language, for asking somebody about it.
/// From 101 the way there, from 200 the Mac, where the service says which, from 301 what macOS allows.
enum ScreenFault: Equatable {
    case offline, away, refused
    case mac(Int, String)
    case unseen, untouched, locked, stopped

    init(_ error: (any Error)?, status: Int?) {
        self = switch (error, status) {
        case (_, 401?), (_, 403?): .refused
        case (let error as URLError, _) where Trouble(error) == .Offline: .offline
        default: .away
        }
    }

    var code: Int {
        switch self {
        case .offline: 101
        case .away: 102
        case .refused: 103
        case .mac(let code, _): code
        case .unseen: 301
        case .untouched: 302
        case .locked: 303
        case .stopped: 304
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .offline: Trouble.Offline.title
        case .away: Trouble.Away.title
        case .refused: Trouble.Refused.title
        case .mac(201, _): "Nobody is signed in there"
        case .mac(202, _): "Only a Mac can show its screen"
        case .mac: "The screen cannot be shown"
        case .unseen: "Screen Recording is not allowed"
        case .untouched: "Accessibility is not allowed"
        case .locked: "The computer is locked"
        case .stopped: "The Mac stopped showing its screen"
        }
    }

    var advice: LocalizedStringResource {
        switch self {
        case .offline: Trouble.Offline.advice
        case .away: Trouble.Away.advice
        case .refused: Trouble.Refused.advice
        case .mac(201, _): "After a restart a Mac waits for its password. Sign in there once."
        case .mac(202, _): "Use the terminal for this one."
        case .mac(203, _): "Check that the other computer still reaches this Mac over SSH."
        case .mac(204, _): "Install Xcode on the computer that runs Touchstone, and open it once."
        case .mac(_, let problem): "\(problem)"
        case .unseen, .untouched: "Turn on “Touchstone Screen” there, in System Settings, Privacy & Security."
        case .locked: "Unlock it there, and its screen shows up here."
        case .stopped: "It starts again by itself."
        }
    }
}
