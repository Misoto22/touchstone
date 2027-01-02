import SwiftUI
import UIKit

/// The screen of a Mac under the fingers. One finger is for the Mac: a tap is a click, two are a double click, moving scrolls, and one
/// that rests is a click with the other button, or takes hold of what is there once it moves. Two fingers are for the picture: they move
/// it and make it larger. Where `pinchesThere`, they make what is on the Mac larger instead. Tapping with two is the other button too.
struct MacGlass: UIViewRepresentable {
    var film: MacFilm
    /// Of its pictures.
    var size: CGSize?
    var pinchesThere = false
    var tell: (MacScreenWish) -> Void
    /// How many times as large as it fits.
    var zoomed: (CGFloat) -> Void

    func makeUIView(context: Context) -> Glass { Glass(film.layer) }

    func updateUIView(_ glass: Glass, context: Context) {
        (glass.tell, glass.zoomed) = (tell, zoomed)
        glass.show(size)
        glass.turn(pinchesThere)
    }

    final class Glass: UIScrollView, UIScrollViewDelegate {
        var tell: (MacScreenWish) -> Void = { _ in }
        var zoomed: (CGFloat) -> Void = { _ in }
        private let picture = UIView()
        private let film: CALayer
        private var size = CGSize.zero
        private let mark = UIView(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
        /// Where a finger that rests came down, and whether it has taken hold of what is there.
        private var start: [Double] = []
        private var holds = false
        private var told = Date.distantPast
        private var laidOut = CGSize.zero
        private let spread = UIPinchGestureRecognizer()

        init(_ film: CALayer) {
            self.film = film
            super.init(frame: .zero)
            (delegate, minimumZoomScale, maximumZoomScale) = (self, 1, 6)
            (showsVerticalScrollIndicator, showsHorizontalScrollIndicator, contentInsetAdjustmentBehavior, bouncesZoom) = (false, false, .never, true)
            (panGestureRecognizer.minimumNumberOfTouches, panGestureRecognizer.maximumNumberOfTouches) = (2, 2)
            picture.isUserInteractionEnabled = true
            picture.layer.addSublayer(film)
            addSubview(picture)
            (mark.backgroundColor, mark.alpha, mark.isUserInteractionEnabled) = (.systemBlue.withAlphaComponent(0.5), 0, false)
            mark.layer.cornerRadius = 14
            addSubview(mark)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tapTwice)), once = UITapGestureRecognizer(target: self, action: #selector(tap))
            twice.numberOfTapsRequired = 2
            once.require(toFail: twice)
            let rest = UILongPressGestureRecognizer(target: self, action: #selector(rest))
            rest.minimumPressDuration = 0.35
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
            scroll.maximumNumberOfTouches = 1
            let both = UITapGestureRecognizer(target: self, action: #selector(tapWithTwo))
            both.numberOfTouchesRequired = 2
            spread.addTarget(self, action: #selector(pinch))
            spread.isEnabled = false
            for each in [twice, once, rest, scroll, both, spread] { picture.addGestureRecognizer(each) }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        func show(_ new: CGSize?) {
            guard let new, new != size else { return }
            // As large as before where only the sharpness has changed.
            let isOther = size.height == 0 || abs(new.width / new.height - size.width / size.height) > 0.01
            size = new
            if isOther { laidOut = .zero; setNeedsLayout() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laidOut, size.width > 0, bounds.width > 0 {
                laidOut = bounds.size
                zoomScale = 1
                let share = min(bounds.width / size.width, bounds.height / size.height)
                picture.frame = CGRect(x: 0, y: 0, width: size.width * share, height: size.height * share)
                contentSize = picture.frame.size
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                film.frame = picture.bounds
                CATransaction.commit()
            }
            // In the middle while there is room around it.
            contentInset = UIEdgeInsets(top: max((bounds.height - picture.frame.height) / 2, 0), left: max((bounds.width - picture.frame.width) / 2, 0), bottom: 0, right: 0)
        }

        func viewForZooming(in _: UIScrollView) -> UIView? { picture }
        func scrollViewDidEndZooming(_: UIScrollView, with _: UIView?, atScale scale: CGFloat) { zoomed(scale) }

        private func place(_ gesture: UIGestureRecognizer) -> [Double] {
            let at = gesture.location(in: picture), room = picture.bounds.size
            return [min(max(at.x / max(room.width, 1), 0), 1), min(max(at.y / max(room.height, 1), 0), 1)]
        }

        private func show(_ gesture: UIGestureRecognizer, stays: Bool) {
            mark.center = gesture.location(in: self)
            mark.alpha = 1
            if !stays { UIView.animate(withDuration: 0.4) { self.mark.alpha = 0 } }
        }

        @objc private func tap(_ gesture: UIGestureRecognizer) { click(gesture, 1) }
        @objc private func tapTwice(_ gesture: UIGestureRecognizer) { click(gesture, 2) }

        private func click(_ gesture: UIGestureRecognizer, _ count: Int) {
            show(gesture, stays: false)
            tell(.init(act: "click", at: place(gesture), count: count))
        }

        @objc private func rest(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                (start, holds) = (place(gesture), false)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                show(gesture, stays: true)
            case .changed:
                let now = place(gesture)
                show(gesture, stays: true)
                if !holds, hypot(now[0] - start[0], now[1] - start[1]) * zoomScale > 0.015 {
                    holds = true
                    tell(.init(act: "down", at: start))
                }
                guard holds, Date.now.timeIntervalSince(told) > 0.015 else { return }
                told = .now
                tell(.init(act: "move", at: now))
            case .ended:
                show(gesture, stays: false)
                tell(holds ? .init(act: "up", at: place(gesture)) : .init(act: "click", at: start, side: "right"))
            default:
                show(gesture, stays: false)
                if holds { tell(.init(act: "up", at: place(gesture))) }
            }
        }

        /// Who makes things larger when two fingers part: the picture here, or the app in front there.
        func turn(_ isThere: Bool) {
            guard spread.isEnabled != isThere else { return }
            spread.isEnabled = isThere
            pinchGestureRecognizer?.isEnabled = !isThere
        }

        @objc private func tapWithTwo(_ gesture: UIGestureRecognizer) {
            show(gesture, stays: false)
            tell(.init(act: "click", at: place(gesture), side: "right"))
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            // macOS lets no program pinch, so this is what the menu of nearly every app has for it.
            guard gesture.scale > 1.2 || gesture.scale < 1 / 1.2 else { return }
            tell(.init(act: "press", button: gesture.scale > 1 ? "=" : "-", with: ["command"]))
            gesture.scale = 1
            UISelectionFeedbackGenerator().selectionChanged()
        }

        /// What is there follows the finger as a list does here, and rolls on when it leaves.
        @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
            let room = picture.bounds.size
            guard room.width > 0, room.height > 0 else { return }
            let phase: String
            switch gesture.state {
            case .began: (phase, start) = ("began", place(gesture))
            case .changed:
                // The rest of the way is not lost: it comes with the next one.
                guard Date.now.timeIntervalSince(told) > 0.015 else { return }
                phase = "changed"
            case .ended, .cancelled: phase = "ended"
            default: return
            }
            told = .now
            let moved = gesture.translation(in: picture), pace = gesture.velocity(in: picture)
            gesture.setTranslation(.zero, in: picture)
            var wish = MacScreenWish(act: "scroll", at: start, by: [Self.held(moved.x / room.width, 2), Self.held(moved.y / room.height, 2)], phase: phase)
            if gesture.state == .ended { wish.speed = [Self.held(pace.x / room.width, 40), Self.held(pace.y / room.height, 40)] }
            tell(wish)
        }

        private static func held(_ share: CGFloat, _ most: CGFloat) -> Double { min(max(share, -most), most) }
    }
}
