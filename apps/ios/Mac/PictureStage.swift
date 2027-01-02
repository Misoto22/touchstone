import MisotoTheme
import SwiftUI

/// A picture by itself over the window. A click shows it as large as it is, where it had to be made smaller, and another one all of it.
struct PictureStage<Status: View>: View {
    var picture: CGImage?
    /// Of the whole picture, in pixels.
    var size: CGSize
    var name: Text
    @ViewBuilder var status: Status
    @State private var isWhole = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @Environment(\.misotoTheme) private var theme

    private static var most: CGSize { CGSize(width: 980, height: 680) }

    var body: some View {
        let real = CGSize(width: size.width / scale, height: size.height / scale)
        let share = min(Self.most.width / max(real.width, 1), Self.most.height / max(real.height, 1), 1)
        let fits = CGSize(width: real.width * share, height: real.height * share), shown = isWhole ? fits : real
        ScrollView([.horizontal, .vertical]) {
            Group { if let picture { Image(picture).resizable().interpolation(.high) } else { Color.clear } }
                .frame(width: shown.width, height: shown.height)
                .frame(minWidth: max(fits.width, 360), minHeight: max(fits.height, 220))
                .contentShape(.rect).onTapGesture { if share < 1 { isWhole.toggle() } }
                .accessibilityElement().accessibilityLabel(name).accessibilityAddTraits(.isImage)
        }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        .frame(width: max(fits.width, 360), height: max(fits.height, 220))
        .overlay(alignment: .bottom) { status.padding(12) }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }.buttonStyle(BarSign(size: 12)).keyboardShortcut(.cancelAction)
                .background(.regularMaterial, in: .rect(cornerRadius: 8, style: .continuous)).padding(10)
        }
        .misotoTheme(.touchstone).presentationBackground(Ground.panel)
    }
}
