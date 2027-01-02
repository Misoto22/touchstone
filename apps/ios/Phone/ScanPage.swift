import AVFoundation
import MisotoMotion
import MisotoTheme
import SwiftUI
import VisionKit

/// Looks for the code that `touchstone setup` shows on the computer.
struct ScanPage: View {
    var found: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var mayLook: Bool?
    @State private var isAnother = false
    @State private var hasFound = false

    /// A simulator has no camera for it.
    static var isPossible: Bool { DataScannerViewController.isSupported }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if mayLook == true {
                Scanner { text in
                    guard !hasFound else { return }
                    guard let address = ComputerLink.address(in: text) else { return isAnother = true }
                    (hasFound, isAnother) = (true, false)
                    found(address)
                    dismiss()
                }
                .ignoresSafeArea().accessibilityLabel(Text("Camera"))
            } else if mayLook == false {
                EmptyScene {
                    Label { Text("The camera is switched off") } icon: { Image(systemName: "camera") }
                } words: { Text("Allow it in the settings of iOS, or type the address.") } actions: {
                    Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.borderedProminent)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if mayLook == true {
                Label { Text(isAnother ? "This is another code" : "Point it at the code on your computer") } icon: { Image(systemName: isAnother ? "exclamationmark.triangle" : "qrcode.viewfinder").contentTransition(.symbolEffect(.replace)) }
                    .font(.app(.subheadline, .medium)).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12).glassEffect().padding(.bottom, 28)
                    .animation(Moves.choice, value: isAnother)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).font(.body.weight(.medium)).foregroundStyle(.white)
                .frame(width: 44, height: 44).contentShape(.circle).glassEffect(.regular.interactive(), in: .circle).buttonStyle(.plain).padding(Space.margin)
        }
        .environment(\.colorScheme, .dark).misotoTheme(.touchstone)
        .sensoryFeedback(.success, trigger: hasFound)
        // Again after the settings of iOS were open.
        .task(id: phase) { if phase == .active, mayLook != true { mayLook = await AVCaptureDevice.requestAccess(for: .video) } }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    var read: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isGuidanceEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.read = read
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    func makeCoordinator() -> Coordinator { Coordinator(read: read) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var read: (String) -> Void

        init(read: @escaping (String) -> Void) { self.read = read }

        func dataScanner(_: DataScannerViewController, didAdd items: [RecognizedItem], allItems _: [RecognizedItem]) {
            for case .barcode(let code) in items { if let text = code.payloadStringValue { read(text) } }
        }
    }
}
