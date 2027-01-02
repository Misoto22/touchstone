import MisotoComponents
import MisotoTheme
import SwiftUI

/// The simulators that are on, side by side. Only what they are is drawn: the screen itself is asked for on a simulator's own page.
struct SimulatorStrip: View {
    var title: LocalizedStringResource
    var simulators: [Simulator]
    var jobs: [Job]
    @State private var showsAll = false
    @Environment(\.misotoTheme) private var theme

    private static let most = 6

    var body: some View {
        if !simulators.isEmpty {
            // Those that something is done with come first.
            let order = simulators.filter { job(on: $0) != nil } + simulators.filter { job(on: $0) == nil }
            let isShort = order.count <= Self.most + 1
            VStack(alignment: .leading, spacing: Space.title) {
                SectionTitle(title: Text(title), note: isShort && Ground.saysOnlyMore ? nil : Text(simulators.count, format: .number))
                ScrollView(.horizontal) {
                    HStack(spacing: Space.gap) {
                        ForEach(isShort ? order : Array(order.prefix(Self.most))) { simulator in
                            NavigationLink(value: Place.simulator(simulator.udid)) { SimulatorCard(simulator: simulator, job: job(on: simulator)) }.buttonStyle(Pressable())
                        }
                        if !isShort {
                            Button { showsAll = true } label: {
                                VStack(spacing: 10) {
                                    Image(systemName: "square.grid.2x2").font(.system(size: 20, weight: .medium)).frame(width: 52, height: 52).background(theme.accent.opacity(0.1), in: .circle)
                                    Text("Show all \(order.count)").font(.app(.subheadline, .medium))
                                }
                                .foregroundStyle(theme.accent).frame(width: 148).frame(maxHeight: .infinity).card().contentShape(.rect)
                            }
                            .buttonStyle(Pressable())
                        }
                    }
                }
                .scrollIndicators(.hidden)
                // From edge to edge of the screen, so that it can be seen to go on.
                .contentMargins(.horizontal, Space.margin, for: .scrollContent).padding(.horizontal, -Space.margin)
            }
            .navigationDestination(isPresented: $showsAll) {
                AllOfThem(title: title, items: order, inset: Space.words, texts: { [$0.name, $0.platform, $0.version, $0.kind.title] }) { simulator in
                    NavigationLink(value: Place.simulator(simulator.udid)) { SimulatorRow(simulator: simulator, job: job(on: simulator)) }.buttonStyle(Pressable())
                }.opensAsPage()
            }
        }
    }

    private func job(on simulator: Simulator) -> Job? { jobs.last { $0.target == simulator.udid && $0.isGoing } }
}

/// One of them, with what is done with it on its glass.
private struct SimulatorCard: View {
    var simulator: Simulator
    var job: Job?
    @Environment(\.misotoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Device(simulator: simulator) {
                if let job {
                    VStack(spacing: 6) {
                        Image(systemName: job.activity.symbol).font(.system(size: 17, weight: .semibold))
                        if let share = job.share { Text(share, format: .percent.precision(.fractionLength(0))).font(.app(.caption, .semibold).monospacedDigit()).contentTransition(.numericText(value: share)) }
                    }
                    .foregroundStyle(.white).breathes()
                }
            }
            .frame(maxWidth: .infinity).frame(height: 148)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: simulator.name).font(.app(.subheadline, .semibold)).foregroundStyle(theme.ink)
                HStack(spacing: 5) {
                    Circle().fill((job == nil ? Hue.green : .blue).tint.ink).frame(width: 7, height: 7).accessibilityHidden(true)
                    if let job { Text(job.activity.title) } else { Text(verbatim: "\(simulator.platform) \(simulator.version)") }
                }
                .font(.app(.footnote)).foregroundStyle(theme.secondaryInk)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14).frame(width: 148).card()
        .contentShape(.rect).accessibilityElement(children: .combine)
    }
}

/// A simulator from the front: the real device where its picture is known, and else an outline of its kind.
struct Device<Glass: View>: View {
    var simulator: Simulator
    @ViewBuilder var glass: Glass
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let shell = simulator.shell, let picture = app.shells.picture(of: shell) {
                Housing(shell: shell, picture: picture) { lit }.transition(.opacity)
            } else { outline.transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: simulator.shell, initial: true) { _, shell in if let shell, let client = app.client { app.shells.want(shell, from: client) } }
        .accessibilityHidden(true)
    }

    private var lit: some View {
        LinearGradient(colors: [Color(red: 0.36, green: 0.30, blue: 0.78), Color(red: 0.55, green: 0.47, blue: 0.90), Color(red: 0.93, green: 0.72, blue: 0.80)], startPoint: .topLeading, endPoint: .bottomTrailing).overlay { glass }
    }

    private var outline: some View {
        GeometryReader { space in
            let kind = simulator.kind, height = min(space.size.height, space.size.width / kind.ratio), rim = max(height * 0.028, 2.5)
            let round = kind == .tv ? height * 0.05 : kind == .ipad ? height * 0.07 : kind == .watch ? height * 0.26 : kind == .vision ? height * 0.42 : height * 0.105
            let shape = RoundedRectangle(cornerRadius: round, style: .continuous)
            shape.fill(Color(white: 0.09))
                .overlay { lit.clipShape(.rect(cornerRadius: max(round - rim, 1), style: .continuous)).padding(rim) }
                .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
                .frame(width: height * kind.ratio, height: height).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension SimulatorKind {
    /// Of its front: how wide for each point of height.
    var ratio: CGFloat {
        switch self {
        case .iphone: 0.46
        case .ipad: 0.75
        case .tv, .vision: 16 / 9
        case .watch: 0.82
        case .other: 1
        }
    }
}
