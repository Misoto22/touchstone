import MisotoTheme
import SwiftUI
import UIKit

/// A picture by itself on the whole screen. Two fingers, or two taps, make it larger.
struct PictureStage<Status: View>: View {
    var picture: CGImage?
    /// Of the whole picture, in pixels.
    var size: CGSize
    var name: Text
    @ViewBuilder var status: Status
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black
            Zoomed(picture: picture, size: size).accessibilityElement().accessibilityLabel(name).accessibilityAddTraits(.isImage)
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) { status.padding(.bottom, 24) }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle).buttonStyle(.plain).padding(.trailing, 16)
        }
        .statusBarHidden().misotoTheme(.touchstone).environment(\.colorScheme, .dark)
    }
}

private struct Zoomed: UIViewRepresentable {
    var picture: CGImage?
    var size: CGSize

    func makeUIView(context _: Context) -> Glass { Glass() }

    func updateUIView(_ glass: Glass, context _: Context) { glass.show(picture, size) }

    final class Glass: UIScrollView, UIScrollViewDelegate {
        private let sheet = UIImageView()
        private var size = CGSize.zero
        private var laidOut = CGSize.zero

        init() {
            super.init(frame: .zero)
            (delegate, minimumZoomScale, contentInsetAdjustmentBehavior) = (self, 1, .never)
            (showsVerticalScrollIndicator, showsHorizontalScrollIndicator) = (false, false)
            addSubview(sheet)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tapTwice))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        /// The large one takes the place of the small one, however near it was looked at.
        func show(_ picture: CGImage?, _ size: CGSize) {
            if sheet.image?.cgImage !== picture { sheet.image = picture.map { UIImage(cgImage: $0) } }
            guard size != self.size else { return }
            (self.size, laidOut) = (size, .zero)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laidOut, size.width > 0, size.height > 0, bounds.width > 0 {
                laidOut = bounds.size
                zoomScale = 1
                let share = min(bounds.width / size.width, bounds.height / size.height)
                sheet.frame = CGRect(x: 0, y: 0, width: size.width * share, height: size.height * share)
                contentSize = sheet.frame.size
                // A tall one can at least be as wide as the screen.
                maximumZoomScale = max(4, bounds.width / sheet.frame.width * 2)
            }
            // In the middle, where it is smaller than the screen.
            let side = max(0, (bounds.width - contentSize.width) / 2), top = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: top, left: side, bottom: top, right: side)
        }

        func viewForZooming(in _: UIScrollView) -> UIView? { sheet }
        func scrollViewDidZoom(_: UIScrollView) { setNeedsLayout() }

        @objc private func tapTwice(_ tap: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled) }
            let to = max(2.5, bounds.width / max(sheet.frame.width, 1)), at = tap.location(in: sheet)
            let part = CGSize(width: bounds.width / to, height: bounds.height / to)
            zoom(to: CGRect(x: at.x - part.width / 2, y: at.y - part.height / 2, width: part.width, height: part.height), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}
