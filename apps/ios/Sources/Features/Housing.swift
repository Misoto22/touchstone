import SwiftUI

/// A real device from the front, with what is on its screen behind the glass.
struct Housing<Glass: View>: View {
    var shell: Shell
    var picture: CGImage
    /// Lies on its side, with the top to the left.
    var isAcross = false
    @ViewBuilder var glass: Glass
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let place = shell.screen(isAcross: isAcross)
        Image(decorative: picture, scale: 1, orientation: isAcross ? .left : .up).resizable().interpolation(.high)
            // Black on black, it is told by the light on its edge.
            .shadow(color: .white.opacity(scheme == .dark ? 0.55 : 0), radius: 0.6)
            .allowsHitTesting(false)
            .background {
                GeometryReader { space in
                    // A little less round than it is, so that the rim covers the edge.
                    let side = (isAcross ? space.size.height * place.height : space.size.width * place.width)
                    glass.frame(width: space.size.width * place.width, height: space.size.height * place.height)
                        .clipShape(.rect(cornerRadius: side * shell.round * 0.9, style: .continuous))
                        .offset(x: space.size.width * place.minX, y: space.size.height * place.minY)
                }
            }
            .aspectRatio(isAcross ? 1 / shell.ratio : shell.ratio, contentMode: .fit)
    }
}

extension Shell {
    /// Where the screen is, as shares of the picture.
    func screen(isAcross: Bool) -> CGRect {
        isAcross ? CGRect(x: y, y: 1 - x - width, width: height, height: width) : CGRect(x: x, y: y, width: width, height: height)
    }

    /// How a picture of the screen lies in it: upright, across, or not at all, as with the inner screen of a phone that folds.
    func lies(_ picture: CGSize) -> Bool? {
        let own = ratio * width / height, its = picture.width / max(picture.height, 1)
        return if abs(its / own - 1) < 0.04 { false } else if abs(its * own - 1) < 0.04 { true } else { nil }
    }
}
