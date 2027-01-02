import MisotoMotion
import SwiftUI

/// The goldfields over the top of a page: by day in light mode, at dusk in dark mode. Decoration only.
struct Cover: View {
    var picture: ImageResource = .headframe
    var height: CGFloat = 196
    @ReduceMotion private var reduceMotion
    @State private var isAtRest = false

    var body: some View {
        Color.clear
            .frame(height: height)
            // On a wide page the sky goes first.
            .overlay(alignment: .bottom) {
                Image(picture).resizable().scaledToFill()
                    .scaleEffect(isAtRest || reduceMotion ? 1 : 1.07)
                    .onAppear { withAnimation(.smooth(duration: 1.6)) { isAtRest = true } }
            }
            .clipped()
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            // Pulled down, it stretches to stay at the top; scrolled up, it falls behind a little.
            .visualEffect { content, page in
                let y = page.frame(in: .global).minY
                return content
                    .scaleEffect(1 + max(0, y) / page.size.height, anchor: .bottom)
                    .offset(y: min(0, y) * -0.3)
            }
            .accessibilityHidden(true)
    }
}
