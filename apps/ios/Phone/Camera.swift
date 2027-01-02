import SwiftUI
import UIKit

/// Takes a photo that goes along with what is said.
struct Camera: UIViewControllerRepresentable {
    static var isThere: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// The photo, as a file would have it.
    var take: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        (camera.sourceType, camera.delegate) = (.camera, context.coordinator)
        return camera
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(take: take) { dismiss() } }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var take: (Data) -> Void
        var close: () -> Void

        init(take: @escaping (Data) -> Void, close: @escaping () -> Void) { (self.take, self.close) = (take, close) }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let picture = info[.originalImage] as? UIImage, let data = picture.jpegData(compressionQuality: 0.95) { take(data) }
            close()
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) { close() }
    }
}
