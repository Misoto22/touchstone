import SwiftUI

/// Whose model it is that makes pictures. One that nobody knows is told by what it makes.
struct PictureMaker: View {
    var model: StudioModel
    var size: CGFloat

    var body: some View {
        if let tech = Tech(model.name) { TechMark(tech: tech, size: size) } else { Image(systemName: model.use == .video ? "film" : "photo") }
    }
}
