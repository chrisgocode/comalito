import PhotosUI
import SwiftUI

/// Where a photo of a plate comes from.
enum PhotoSource { case camera, library }

/// The choices in a menu. Whatever holds the menu also needs `takesPhotos`.
struct PhotoChoices: View {
    @Binding var source: PhotoSource?

    var body: some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button("Take a photo", systemImage: "camera") { source = .camera }
        }
        // A PhotosPicker inside a menu never opens.
        Button("Choose a photo", systemImage: "photo") { source = .library }
    }
}

extension View {
    /// Opens the camera or the photo library, and hands over a way to read what was chosen.
    func takesPhotos(
        from source: Binding<PhotoSource?>,
        use: @escaping (@escaping () async throws -> Data?) -> Void
    ) -> some View { modifier(PhotoTaking(source: source, use: use)) }
}

private struct PhotoTaking: ViewModifier {
    @Binding var source: PhotoSource?
    var use: (@escaping () async throws -> Data?) -> Void
    @State private var picked: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: isOpen(.library), selection: $picked, matching: .images)
            .fullScreenCover(isPresented: isOpen(.camera)) { CameraView { data in use { data } }.ignoresSafeArea() }
            .onChange(of: picked) { _, item in
                guard let item else { return }
                // Cleared so the same photo can be chosen again.
                picked = nil
                use { try await item.loadTransferable(type: Data.self) }
            }
    }

    private func isOpen(_ kind: PhotoSource) -> Binding<Bool> {
        Binding(get: { source == kind }, set: { if !$0, source == kind { source = nil } })
    }
}

/// The system camera. SwiftUI has none of its own.
private struct CameraView: UIViewControllerRepresentable {
    var use: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(use: use, dismiss: dismiss) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let use: (Data) -> Void
        private let dismiss: DismissAction

        init(use: @escaping (Data) -> Void, dismiss: DismissAction) {
            self.use = use
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.95) {
                use(data)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { dismiss() }
    }
}
