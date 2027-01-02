import MisotoTheme
import SwiftUI

/// Has a session looked at, or to be looked at again.
struct SeenButton: View {
    var talk: Talk
    /// Its page is there.
    var isOpen = false
    @Environment(AppModel.self) private var app

    var body: some View {
        if !talk.isBusy, talk.isArchived != true {
            let isUnread = app.seenTalks.isUnread(talk)
            Button(isUnread ? "Mark as read" : "Mark as unread", systemImage: isUnread ? "checkmark.circle" : "circle.inset.filled") {
                if isUnread { app.seenTalks.see(talk.key) } else { app.seenTalks.mark(unread: talk, isOpen: isOpen || app.isOpen(talk.key)) }
            }
        }
    }
}

/// Nothing is told of a muted session, and no dot asks for a look at it.
struct MuteButton: View {
    var talk: Talk
    @Environment(AppModel.self) private var app

    var body: some View {
        let isMuted = app.seenTalks.isMuted(talk.key)
        Button(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "bell" : "bell.slash") { app.seenTalks.mute(talk.key, !isMuted) }
    }
}

struct MutedSign: View {
    @Environment(\.misotoTheme) private var theme
    var body: some View { Image(systemName: "bell.slash").font(.system(size: 11)).foregroundStyle(theme.colors.tertiaryInk).accessibilityLabel(Text("Muted")) }
}
