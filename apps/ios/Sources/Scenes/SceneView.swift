import MisotoComponents
import MisotoMotion
import MisotoTheme
import SwiftUI

/// A small moving picture of what is being done. Each kind of work has its own, so that it is known at a glance.
struct SceneView: View {
    var activity: Activity
    /// How far it is, where that is known. Scenes that have steps show it.
    var share: Double?
    /// What is round the field of the scene, over which it may reach.
    var margin = EdgeInsets()
    @State private var isInSight = true
    @ReduceMotion private var reduceMotion

    /// Scenes are drawn in a field of this size, and scaled to fit.
    static let field = CGSize(width: 320, height: 124)

    var body: some View {
        ZStack {
            Moving(activity: activity, share: share ?? -1, isStill: reduceMotion, isPaused: !isInSight, margin: margin)
                // One kind of work gives way to the next, and how far it is goes on evenly.
                .id(activity).transition(.opacity)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: activity).animation(reduceMotion ? nil : .smooth(duration: 0.9), value: share)
        .frame(height: Self.field.height + margin.top + margin.bottom).inSight($isInSight)
        .accessibilityHidden(true)
    }
}

private struct Moving: View, Animatable {
    var activity: Activity
    /// Below nothing where it is not known.
    var share: Double
    var isStill: Bool
    var isPaused: Bool
    var margin: EdgeInsets
    @Environment(\.misotoTheme) private var theme
    @Environment(\.self) private var around

    nonisolated var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        BenchView(activity: activity, share: share < 0 ? nil : share, inks: inks, isStill: isStill, isPaused: isPaused, margin: margin)
    }

    private var inks: Inks {
        func light(_ colour: Color) -> SIMD3<Float> {
            let seen = colour.resolve(in: around)
            return SIMD3(seen.linearRed, seen.linearGreen, seen.linearBlue)
        }
        let isDark = around.colorScheme == .dark, paper = light(theme.paper), ink = light(theme.ink), tint = light((activity.category == .development ? Hue.blue : .amber).tint.ink), good = light(Hue.green.tint.ink)
        // On dark paper what lies there is lighter than it, and on light paper it is white.
        func mixed(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ part: Float) -> SIMD3<Float> { a + (b - a) * part }
        let page = isDark ? mixed(paper, ink, 0.09) : SIMD3(repeating: 1)
        return Inks(
            page: page, pale: isDark ? mixed(paper, ink, 0.16) : mixed(page, ink, 0.17), line: mixed(page, ink, isDark ? 0.26 : 0.36), dark: isDark ? mixed(paper, ink, 0.03) : mixed(page, ink, 0.82),
            tint: tint, soft: mixed(page, tint, isDark ? 0.34 : 0.4), good: good, goodSoft: mixed(page, good, isDark ? 0.3 : 0.24), bad: light(Hue.red.tint.ink), shade: isDark ? 0.5 : 0.24)
    }
}
