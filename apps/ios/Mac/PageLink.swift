import SwiftUI

/// The link of SwiftUI, in whose place it stands. With Command down, the page that it leads to opens beside this one.
struct NavigationLink<Link: View>: View {
    private var link: Link
    var body: some View { link }

    init<Words: View>(value: Place, @ViewBuilder label: () -> Words) where Link == ModifiedContent<SwiftUI::NavigationLink<Words, Never>, OpensBeside> {
        link = SwiftUI::NavigationLink(value: value, label: label).modifier(OpensBeside(place: value))
    }

    /// Leads to something else than a page of the app.
    @_disfavoredOverload
    init<Value: Hashable, Words: View>(value: Value, @ViewBuilder label: () -> Words) where Link == SwiftUI::NavigationLink<Words, Never> {
        link = SwiftUI::NavigationLink(value: value, label: label)
    }

    init<Words: View, Page: View>(@ViewBuilder destination: () -> Page, @ViewBuilder label: () -> Words) where Link == SwiftUI::NavigationLink<Words, Page> {
        link = SwiftUI::NavigationLink(destination: destination, label: label)
    }
}

/// Before the link itself hears of the press, so that its own pages stay as they are.
struct OpensBeside: ViewModifier {
    var place: Place
    @Environment(\.way) private var way
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.highPriorityGesture(
            TapGesture().modifiers(.command).onEnded {
                app.makeRoom()
                app.open(beside: place)
            }, isEnabled: way.pane != nil)
            .modifier(Carries(key: talk))
    }

    private var talk: TalkKey? { if case .session(let key) = place { key } else { nil } }
}
