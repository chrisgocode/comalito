import ComalitoKit
import PhotosUI
import SwiftUI
import VisionKit

/// Brings in a recipe from a page on the web, and shows the quicker way: the share button.
struct LinkView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var link: URL? { RecipeSource.link(in: text) }

    var body: some View {
        AddSheet(title: "Save a recipe from the web") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Link", text: $text, prompt: .hint("Link"), axis: .vertical)
                    .type(.body).tint(Color.live)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lineLimit(1...3)
                    .focused($isTyping)
                    .padding(14)
                    .background(Color.fill, in: .rect(cornerRadius: 10))
                PasteButton(payloadType: String.self) { found in text = found.first ?? "" }
                    .buttonBorderShape(.capsule).tint(Color.action)
                Text(
                    model.usesServer
                        ? "Any site, or a video on TikTok, Instagram or YouTube. Your iPhone reads the page. Comal’s server gets its words only if the recipe isn’t written out."
                        : "Any site, or a video on TikTok, Instagram or YouTube. Your iPhone reads the page itself."
                )
                .type(.supporting).foregroundStyle(Color.secondaryInk)
            }
            if Inbox.shared != nil {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle("Without copying links")
                    NumberedLine(1, "Tap Share in the app you’re in.")
                    NumberedLine(2, "Choose Comal. The first time, it may be under More.")
                }
            }
        } action: {
            Button("Get the recipe") { if let link { model.add(.link(link)) } }
                .buttonStyle(.primary).disabled(link == nil)
        }
    }
}

/// Reads a recipe on paper, on screen or in a video.
struct PhotosView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var isChoosing = false
    @State private var isScanning = false
    @State private var isLoading = false

    var body: some View {
        AddSheet(title: "Read a recipe from photos or a video") {
            Text("A recipe card, a page of a cookbook, a screenshot, or a cooking video you saved.")
                .type(.body)
            Text(
                model.usesServer
                    ? "Up to \(Library.photosPerMemo) photos make one recipe. Your iPhone reads them. Comal’s server gets only the words, not the photos."
                    : "Up to \(Library.photosPerMemo) photos make one recipe. Your iPhone reads them, and they don’t leave it."
            )
            .type(.supporting).foregroundStyle(Color.secondaryInk)
        } action: {
            VStack(spacing: 8) {
                if VNDocumentCameraViewController.isSupported {
                    Button("Take photos") { isScanning = true }.buttonStyle(.primary)
                    Button("Choose from your library") { isChoosing = true }.buttonStyle(.secondaryFill)
                } else {
                    Button("Choose from your library") { isChoosing = true }.buttonStyle(.primary)
                }
            }
            .disabled(isLoading)
        }
        .overlay { if isLoading { ProgressView().controlSize(.large) } }
        .photosPicker(
            isPresented: $isChoosing,
            selection: $picked,
            maxSelectionCount: Library.photosPerMemo,
            selectionBehavior: .ordered,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: picked) { if !picked.isEmpty { load() } }
        .fullScreenCover(isPresented: $isScanning) {
            PaperCamera { pages in
                isScanning = false
                if !pages.isEmpty { model.add(.photo, photos: Array(pages.prefix(Library.photosPerMemo))) }
            }
            .ignoresSafeArea()
        }
    }

    private func load() {
        let items = picked
        picked = []
        isLoading = true
        Task {
            defer { isLoading = false }
            // One video, or photos. A mix is about the video.
            if let video = items.first(where: { $0.supportedContentTypes.contains { $0.conforms(to: .movie) } }) {
                if let file = try? await video.loadTransferable(type: PickedVideo.self) {
                    return await model.importVideo(file.url)
                }
            } else {
                var photos: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) { photos.append(data) }
                }
                if photos.count == items.count { return model.add(.photo, photos: photos) }
            }
            model.problem = "That couldn’t be opened. If it’s in iCloud, check your connection and try again."
        }
    }
}

private struct PickedVideo: Transferable {
    var url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // The original is only there until this returns.
            let copy = FileManager.default.temporaryDirectory
                .appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

/// The system's camera for paper. It finds the edges and flattens each page.
private struct PaperCamera: UIViewControllerRepresentable {
    var done: ([Data]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: VNDocumentCameraViewController, context: Context) {
        context.coordinator.done = done
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        var done: ([Data]) -> Void

        init(done: @escaping ([Data]) -> Void) { self.done = done }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            done((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.85) })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: any Error
        ) { done([]) }
    }
}

/// A sheet that brings something in: what it does, and one button.
struct AddSheet<Content: View, Action: View>: View {
    var title: LocalizedStringKey
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text(title).type(.screenTitle).accessibilityAddTraits(.isHeader)
                    content
                }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaBar(edge: .bottom) { action.padding(.horizontal, Space.margin).padding(.bottom, 4) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
    }
}

struct NumberedLine: View {
    var number: Int
    var text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").type(.amount).frame(minWidth: 26, alignment: .leading)
            Text(text).type(.body)
        }
    }
}
