import SwiftUI
import Photos
import PhotosUI

/// Explicit replacement for iOS's once-per-launch limited-library reminder. This does not ask
/// for broader permission and does not import, delete or rewrite any existing photo metadata.
struct LimitedPhotoAccessPicker: UIViewControllerRepresentable {
    var onComplete: () -> Void

    final class Controller: UIViewController {
        var onComplete: (() -> Void)?
        private var didPresent = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !didPresent else { return }
            didPresent = true
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited else {
                onComplete?()
                return
            }
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) { [weak self] _ in
                Task { @MainActor in self?.onComplete?() }
            }
        }
    }

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onComplete = onComplete
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onComplete = onComplete
    }
}
