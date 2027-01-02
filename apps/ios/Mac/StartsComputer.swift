import MisotoFoundation
import SwiftUI

/// Where this Mac is itself the computer that does not answer, it can be told to.
struct StartsComputer: View {
    @Environment(AppModel.self) private var app
    @Environment(Panel.self) private var panel: Panel?

    var body: some View {
        if let panel, panel.serve != nil, let own = panel.sharing.flatMap({ ServerAddress.url(from: $0.address) }), own.host() == app.client?.server.host() {
            Act("Start the service", symbol: "power") {
                try await panel.restart("serve")
                await app.lookAgain()
            }
            .buttonStyle(.quiet).buttonBorderShape(.capsule)
        }
    }
}
