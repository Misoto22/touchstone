import SwiftUI

/// A test needs an app to belong to. It is never opened.
@main
struct Host: App {
    var body: some Scene { WindowGroup { Color.clear } }
}
