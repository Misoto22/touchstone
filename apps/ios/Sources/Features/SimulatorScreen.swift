import MisotoComponents
import MisotoTheme
import SwiftUI

/// The screen of a simulator as it is now, in its device where that is known, as large as there is room. A finger on it is a finger there, where the system takes one.
struct SimulatorScreen: View {
    var simulator: Simulator
    @Binding var problem: String?
    /// Lies on its side where that shows more of it.
    var turnsToFit = false
    @State private var picture: CGImage?
    /// Where the finger has been, as shares of the screen, and when.
    @State private var trail: [(at: CGPoint, time: Date)] = []
    @State private var looks = 0
    /// How often in a row it did not say what is on it.
    @State private var misses = 0
    /// Points that the picture is wide, as it is drawn.
    @State private var width: CGFloat = 0
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale
    @Environment(\.misotoTheme) private var theme

    /// As many points as the service takes.
    private static let most = 200
    /// Pixels across, as the service gives.
    private static let widest: CGFloat = 1400

    /// The device around it, and whether that lies on its side. Not where only the screen matters.
    private var around: (shell: Shell, picture: CGImage, isAcross: Bool)? {
        guard !turnsToFit, let shell = simulator.shell, let drawn = app.shells.picture(of: shell) else { return nil }
        guard let picture else { return (shell, drawn, false) }
        return shell.lies(CGSize(width: picture.width, height: picture.height)).map { (shell, drawn, $0) }
    }

    private var ratio: CGFloat { picture.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? simulator.kind.ratio }

    var body: some View {
        Group {
            if turnsToFit {
                GeometryReader { space in
                    let isAcross = (ratio > 1) != (space.size.width > space.size.height), room = isAcross ? CGSize(width: space.size.height, height: space.size.width) : space.size
                    let width = min(room.width, room.height * ratio)
                    screen.frame(width: width, height: width / ratio).rotationEffect(.degrees(isAcross ? 90 : 0)).position(x: space.size.width / 2, y: space.size.height / 2)
                }
            } else if let around {
                Housing(shell: around.shell, picture: around.picture, isAcross: around.isAcross) { live }.whole().transition(.opacity)
            } else { screen.aspectRatio(ratio, contentMode: .fit).whole().transition(.opacity) }
        }
        .onChange(of: simulator.shell, initial: true) { _, shell in if let shell, let client = app.client { app.shells.want(shell, from: client) } }
        .task(id: phase.isInSight) {
            guard phase.isInSight else { return }
            while !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .milliseconds(looks > 0 ? 120 : 700))
                looks = max(looks - 1, 0)
            }
        }
    }

    private var screen: some View {
        // As round as the glass of the real one.
        let shape = RoundedRectangle(cornerRadius: simulator.kind == .tv ? 10 : width * (ratio > 1 ? 0.05 : simulator.kind == .iphone ? 0.13 : 0.04), style: .continuous)
        return live.clipShape(shape).overlay { shape.strokeBorder(theme.hairline) }
    }

    private var live: some View {
        Group { if let picture { Image(picture).resizable() } else { theme.colors.surface.overlay { if misses > 3 { Sign(Text("Its screen does not answer"), "wifi.exclamationmark", .amber).font(.app(.subheadline)).padding(Space.margin) } else { Spinner() } } } }
            .overlay(alignment: .top) {
                if picture != nil, misses > 3 { Sign(Text("Not live"), "wifi.exclamationmark", .amber).font(.app(.footnote, .medium)).padding(.horizontal, 12).padding(.vertical, 6).background(theme.colors.surface, in: .capsule).padding(.top, 56) }
            }
            .overlay { GeometryReader { space in if simulator.canBeTouched, picture != nil { glass(space.size) } } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityElement().accessibilityLabel(Text("The screen of \(simulator.name)")).accessibilityAddTraits(.updatesFrequently)
    }

    private func look() async {
        let pixels = Int(min(max(width * scale, 400), Self.widest))
        guard let data = try? await app.client?.picture(.picture(simulator: simulator.udid, width: pixels)), let new = Pixels.read(data) else {
            misses += 1
            return
        }
        (picture, misses) = (new, 0)
    }

    private func glass(_ size: CGSize) -> some View {
        Color.clear.contentShape(.rect)
            .overlay(alignment: .topLeading) {
                if let last = trail.last {
                    Circle().fill(theme.accent.opacity(0.35)).frame(width: 36, height: 36)
                        .offset(x: last.at.x * size.width - 18, y: last.at.y * size.height - 18).allowsHitTesting(false)
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { trail.append((CGPoint(x: min(max($0.location.x / size.width, 0), 1), y: min(max($0.location.y / size.height, 0), 1)), $0.time)) }
                    .onEnded { _ in send() })
    }

    private func send() {
        guard let first = trail.first else { return }
        // Every so many, and always the last.
        let step = max(1, Int((Double(trail.count) / Double(Self.most - 1)).rounded(.up)))
        let kept = trail.enumerated().filter { $0.offset % step == 0 || $0.offset == trail.count - 1 }.map(\.element)
        let path = kept.map { [$0.at.x, $0.at.y, $0.time.timeIntervalSince(first.time)] }
        trail = []
        Task {
            problem = await whyRefused { try await app.client?.perform(.tellSimulator(simulator: simulator.udid, wish: .init(action: "touch", path: path))) }
            // What came of it is looked at closely for a moment.
            looks = 10
        }
    }
}

extension View {
    /// Never taller than the page shows at once.
    fileprivate func whole() -> some View { frame(maxWidth: .infinity).containerRelativeFrame(.vertical) { room, _ in max(room - Ground.belowDevice, 320) } }
}

extension Simulator {
    var canBeTouched: Bool { platform == "iOS" }
}
