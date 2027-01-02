import SwiftUI

/// What lies behind a page: plain paper.
struct Backdrop: View {
    @Environment(\.isSheet) private var isSheet
    var body: some View { if !isSheet { Ground.paper.ignoresSafeArea() } }
}
