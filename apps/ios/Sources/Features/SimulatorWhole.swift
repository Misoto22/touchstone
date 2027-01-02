import MisotoMotion
import MisotoTheme
import SwiftUI

/// A simulator and nothing else. What can be done besides touching it is in a bar at the edge, which goes away by itself and
/// comes back with a tap on what is left of it.
struct SimulatorWhole: View {
    var simulator: Simulator
    @State private var problem: String?
    @State private var showsBar = true
    /// Counts what was done with the bar, for each time it stays a little longer.
    @State private var uses = 0
    @State private var asksForText = false
    @State private var text = ""
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SimulatorScreen(simulator: simulator, problem: $problem, turnsToFit: Ground.turnsToFit).ignoresSafeArea()
        }
        .overlay(alignment: .trailing) { if showsBar { bar.transition(.move(edge: .trailing).combined(with: .opacity)) } else { handle.transition(.opacity) } }
        .statusBarHidden().persistentSystemOverlays(.hidden).defersSystemGestures(on: .all)
        .environment(\.colorScheme, .dark)
        .refusal($problem)
        .asksFor(Text("Text or a web address"), isPresented: $asksForText) {
            TextField("Text or a web address", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
        } answers: {
            Button("Send") {
                let isAddress = text.contains("://") && URL(string: text) != nil
                tell(isAddress ? .init(action: "visit", url: text) : .init(action: "type", text: text))
                text = ""
            }
        }
        .task(id: uses) {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation(Moves.room) { showsBar = false } }
        }
    }

    private var bar: some View {
        VStack(spacing: 4) {
            button("Close", "arrow.down.right.and.arrow.up.left") { dismiss() }
            if simulator.canBeTouched {
                button("Home", "house") { tell(.init(action: "press", button: "home")) }
                button("Rotate", "rotate.right") { tell(.init(action: "press", button: "turn")) }
                button("Write", "keyboard") { asksForText = true }
            } else if simulator.platform == "tvOS" {
                ForEach([("Up", "chevron.up", "up"), ("Left", "chevron.left", "left"), ("Select", "circle.inset.filled", "select"), ("Right", "chevron.right", "right"), ("Down", "chevron.down", "down"), ("Menu", "arrow.uturn.backward", "menu")] as [(LocalizedStringResource, String, String)], id: \.2) { each in
                    button(each.0, each.1) { tell(.init(action: "press", button: each.2)) }
                }
            }
        }
        .padding(4).glassEffect(.regular.interactive(), in: .capsule).padding(.trailing, 8)
    }

    /// Thin, so that it covers next to nothing.
    private var handle: some View {
        Button {
            uses += 1
            withAnimation(Moves.room) { showsBar = true }
        } label: {
            Capsule().fill(.white.opacity(0.55)).frame(width: 5, height: 56).shadow(color: .black.opacity(0.5), radius: 2).frame(width: 20, height: 76, alignment: .center).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Show the controls")
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, _ act: @escaping () -> Void) -> some View {
        Button {
            uses += 1
            act()
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(Text(title))
    }

    private func tell(_ wish: SimulatorWish) { Task { problem = await whyRefused { try await app.client?.perform(.tellSimulator(simulator: simulator.udid, wish: wish)) } } }
}
