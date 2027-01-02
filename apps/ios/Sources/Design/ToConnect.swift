import MisotoTheme
import SwiftUI

/// Something that could be shown here once its service is connected, and what to do for it.
struct ToConnect: View {
    /// Whose mark it has.
    var tech: String
    var symbol: String
    var title: LocalizedStringResource
    var words: LocalizedStringResource
    /// Where that is done, if it is on the web.
    var to: URL?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        if let to { Link(destination: to) { card }.buttonStyle(Pressable()) } else { card }
    }

    private var card: some View {
        HStack(alignment: .top, spacing: Space.gap) {
            TechIcon(name: tech, symbol: symbol)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.app(.callout, .semibold)).foregroundStyle(theme.ink)
                Text(words).font(.app(.subheadline)).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if to != nil { Chevron() }
        }
        .padding(Space.margin).card()
        .accessibilityElement(children: .combine)
    }
}
