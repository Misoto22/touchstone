import QuartzCore
import SwiftUI
import os

/// A scene as it is lit and drawn, on nothing: what is behind it is seen, with the shadow on it.
struct BenchView {
    var activity: Activity
    /// How far it is, where that is known.
    var share: Double?
    var inks: Inks
    /// It stands still, in the middle of the work and not in its first moment.
    var isStill: Bool
    var isPaused: Bool
    /// What is round the field, in which nothing stands but shadows and what flies may be.
    var margin: EdgeInsets

    /// Everything that a picture is made of. It is laid out and drawn elsewhere than where hands are answered.
    fileprivate struct Shot: Sendable {
        var activity: Activity
        var share: Double?
        var inks: Inks
        var margin: EdgeInsets
        var time: Double

        func laid() -> Bench { BenchView.laid(activity, inks: inks, time: time, share: share) }

        var eye: Eye {
            var eye = Eye()
            switch activity {
            case .testing: (eye.side, eye.above, eye.middle.y) = (-14, 42, 8)
            case .checking: (eye.side, eye.above, eye.middle.y) = (-12, 38, 8)
            case .scanning: (eye.side, eye.above, eye.middle.y) = (-14, 36, 12)
            case .proposing: (eye.side, eye.above, eye.middle.y) = (-12, 30, 20)
            case .deploying: (eye.side, eye.above, eye.middle, eye.far) = (-20, 24, SIMD3(4, 46, 0), 1.06)
            case .installing: (eye.side, eye.above, eye.middle) = (-14, 24, SIMD3(6, 36, 0))
            case .upgrading: (eye.side, eye.above, eye.middle.y) = (-16, 24, 40)
            case .starting: (eye.side, eye.above, eye.middle.y) = (-18, 18, 48)
            case .reading: (eye.side, eye.above, eye.middle) = (-14, 26, SIMD3(-10, 36, 0))
            case .writing: (eye.side, eye.above, eye.middle.y) = (-18, 26, 42)
            case .reviewing, .linting, .browsing, .talking: (eye.side, eye.above, eye.middle.y) = (-14, 20, 42)
            case .releasing: (eye.side, eye.above, eye.middle, eye.far) = (-16, 22, SIMD3(-8, 42, 0), 1.06)
            case .packing: (eye.side, eye.above, eye.middle.y) = (-22, 30, 32)
            case .building: (eye.side, eye.above, eye.middle) = (-14, 32, SIMD3(-10, 28, 0))
            }
            // Hardly moving, so that one sees round things.
            eye.side += 3 * sin(time * 0.45)
            return eye
        }
    }

    /// What lies there at one moment.
    nonisolated static func laid(_ activity: Activity, inks: Inks, time: Double, share: Double?) -> Bench {
        var bench = Bench(inks: inks, time: time, share: share)
        switch activity {
        case .reading: bench.reading()
        case .writing: bench.writing()
        case .testing: bench.testing()
        case .reviewing: bench.reviewing()
        case .talking: bench.talking()
        case .proposing: bench.proposing()
        case .checking: bench.checking()
        case .deploying: bench.deploying()
        case .upgrading: bench.upgrading()
        case .building: bench.building()
        case .starting: bench.starting()
        case .installing: bench.installing()
        case .linting: bench.linting()
        case .scanning: bench.scanning()
        case .packing: bench.packing()
        case .browsing: bench.browsing()
        case .releasing: bench.releasing()
        }
        return bench
    }

    @MainActor fileprivate func give(to stage: BenchLayerView) {
        stage.shot = Shot(activity: activity, share: share, inks: inks, margin: margin, time: 0)
        stage.isStill = isStill
        stage.isPaused = isPaused
        stage.settle()
    }
}

#if os(macOS)
    extension BenchView: NSViewRepresentable {
        func makeNSView(context: Context) -> BenchLayerView { BenchLayerView() }
        func updateNSView(_ view: BenchLayerView, context: Context) { give(to: view) }
        static func dismantleNSView(_ view: BenchLayerView, coordinator: ()) { view.stop() }
    }
    typealias BenchBase = NSView
#else
    extension BenchView: UIViewRepresentable {
        func makeUIView(context: Context) -> BenchLayerView { BenchLayerView() }
        func updateUIView(_ view: BenchLayerView, context: Context) { give(to: view) }
        static func dismantleUIView(_ view: BenchLayerView, coordinator: ()) { view.stop() }
    }
    typealias BenchBase = UIView
#endif

/// Shows the pictures, as often as the screen can.
final class BenchLayerView: BenchBase {
    fileprivate var shot: BenchView.Shot?
    fileprivate var isStill = false
    fileprivate var isPaused = false
    private var link: CADisplayLink?
    private let easel = Easel()

    /// Where one scene is drawn: one picture at a time, and none is begun while the last is not done.
    private final class Easel: @unchecked Sendable {
        let layer = CAMetalLayer()
        private let kept = BenchPainter.Room()
        private let isBusy = OSAllocatedUnfairLock(initialState: false)
        private static let queue = DispatchQueue(label: "scenes", qos: .userInteractive, attributes: .concurrent)

        init() {
            layer.device = BenchPainter.shared?.device
            (layer.pixelFormat, layer.isOpaque, layer.framebufferOnly, layer.maximumDrawableCount) = (BenchPainter.format, false, true, 3)
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            layer.allowsNextDrawableTimeout = true
        }

        func draw(_ shot: BenchView.Shot) {
            guard let painter = BenchPainter.shared, layer.drawableSize.width > 1, layer.drawableSize.height > 1 else { return }
            let isFree = isBusy.withLock { busy in
                defer { busy = true }
                return !busy
            }
            guard isFree else { return }
            Self.queue.async { [self] in
                autoreleasepool {
                    guard let drawable = layer.nextDrawable() else { return isBusy.withLock { $0 = false } }
                    let bench = shot.laid(), size = layer.drawableSize, pieces = bench.ordered
                    // The whole field is always seen, however wide or narrow the place for it is.
                    let scale = layer.contentsScale, margin = shot.margin, room = SIMD2(Double(size.width / scale), Double(size.height / scale))
                    let fit = min((room.y - margin.top - margin.bottom) / SceneView.field.height, room.x / SceneView.field.width)
                    var eye = shot.eye
                    eye.lower = (margin.top - margin.bottom) / room.y
                    painter.draw(
                        pieces, opaque: pieces.firstIndex { $0.colour.w < 1 } ?? pieces.count, shade: shot.inks.shade, eye: eye, field: room / fit, into: drawable.texture, of: kept
                    ) { buffer in
                        buffer.present(drawable)
                        buffer.addCompletedHandler { [isBusy] _ in isBusy.withLock { $0 = false } }
                    }
                }
            }
        }
    }

    init() {
        super.init(frame: .zero)
        #if os(macOS)
            wantsLayer = true
            layer?.addSublayer(easel.layer)
        #else
            layer.addSublayer(easel.layer)
            isUserInteractionEnabled = false
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
        override func layout() {
            super.layout()
            fit(window?.backingScaleFactor ?? 2)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(isCovered), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
            settle()
        }
        /// Behind other windows nobody sees it.
        @objc private func isCovered() { settle() }
        private var isSeen: Bool { window?.occlusionState.contains(.visible) == true }
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            fit(window?.backingScaleFactor ?? 2)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #else
        override func layoutSubviews() {
            super.layoutSubviews()
            fit(window?.screen.scale ?? 3)
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            settle()
        }
        private var isSeen: Bool { window != nil }
    #endif

    private func fit(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        easel.layer.frame = bounds
        easel.layer.contentsScale = scale
        easel.layer.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        CATransaction.commit()
        draw()
    }

    /// Goes on, or rests.
    fileprivate func settle() {
        let moves = isSeen && !isStill && !isPaused
        if moves, link == nil {
            #if os(macOS)
                let link = displayLink(target: self, selector: #selector(tick))
            #else
                let link = CADisplayLink(target: self, selector: #selector(tick))
            #endif
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 144, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !moves {
            stop()
        }
        if !moves { draw() }
    }

    fileprivate func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() { draw() }

    private func draw() {
        guard var shot, window != nil else { return }
        shot.time = isStill ? 1.3 : Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
        easel.draw(shot)
    }
}
