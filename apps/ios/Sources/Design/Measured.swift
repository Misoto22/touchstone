import SwiftUI

extension View {
    /// Lets tests and screenshots see how a page is built: `-measure` tells how tall it is, `-grid` draws the lines that all stands
    /// on, and `-bottom` opens it at its end. Nothing in a release.
    func measured() -> some View {
        #if DEBUG
            modifier(Measured())
        #else
            self
        #endif
    }
}

#if DEBUG
    private struct Measured: ViewModifier {
        private static let arguments = Set(CommandLine.arguments)
        @State private var height = 0
        @State private var room = 1

        func body(content: Content) -> some View {
            content
                .defaultScrollAnchor(Self.arguments.contains("-bottom") ? .bottom : .top)
                .onScrollGeometryChange(for: [Int].self) { [Int($0.contentSize.height), Int($0.containerSize.height)] } action: {
                    (height, room) = ($1[0], max($1[1], 1))
                }
                .overlay(alignment: .leading) {
                    if Self.arguments.contains("-measure") {
                        Text(verbatim: "\(height) \(room)").font(.system(size: 4)).opacity(0.02).accessibilityIdentifier("height")
                    }
                }
                .overlay {
                    if Self.arguments.contains("-grid") {
                        HStack(spacing: 0) {
                            line.padding(.leading, Space.margin)
                            line.padding(.leading, Space.margin - 1)
                            Spacer()
                            line.padding(.trailing, Space.margin - 1)
                            line.padding(.trailing, Space.margin)
                        }
                        .ignoresSafeArea().allowsHitTesting(false)
                    }
                }
        }

        private var line: some View { Color.pink.frame(width: 1) }
    }
#endif
