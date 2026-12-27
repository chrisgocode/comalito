import ComalitoKit
import Foundation
import UniformTypeIdentifiers

/// What another app shared, which can be the same thing in several forms.
struct SharedThing {
    enum Failure: Error { case nothingUseful }

    var attachments: [NSItemProvider]

    /// Leaves it in the app's inbox. Returns the dish's name or the site's, if there is one.
    func save() async throws -> String? {
        guard let inbox = Inbox.shared else { throw Failure.nothingUseful }
        if let (source, page) = await page() {
            try inbox.add(source)
            return page.dish ?? source.site
        }
        if let video = providers(of: .movie).first {
            try await inbox.add(.video, files: [copy(video, as: .movie)])
            return nil
        }
        if let url = await url() {
            try inbox.add(.link(url))
            return RecipeSource.site(of: url)
        }
        let images = providers(of: .image)
        if !images.isEmpty {
            var files: [URL] = []
            for image in images.prefix(Library.photosPerMemo) { files.append(try await copy(image, as: .image)) }
            try inbox.add(.photo, files: files)
            return nil
        }
        if let text = await text() {
            let source = RecipeSource.shared(text)
            try inbox.add(source)
            return source.site
        }
        throw Failure.nothingUseful
    }

    private func providers(of type: UTType) -> [NSItemProvider] {
        attachments.filter { $0.hasItemConformingToTypeIdentifier(type.identifier) }
    }

    /// Safari runs `ReadPage.js` on the open page, so the page doesn't have to be loaded again.
    private func page() async -> (RecipeSource, RecipePage)? {
        guard let provider = providers(of: .propertyList).first else { return nil }
        let page: RecipePage? = await withCheckedContinuation { answer in
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) { item, _ in
                let values = (item as? [String: Any])?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any]
                answer.resume(returning: values.flatMap(RecipePage.init(shared:)))
            }
        }
        guard let page, let url = page.address else { return nil }
        return (.link(url, page: page), page)
    }

    private func url() async -> URL? {
        for provider in providers(of: .url) {
            let url: URL? = await withCheckedContinuation { answer in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in answer.resume(returning: url) }
            }
            if let url, ["http", "https"].contains(url.scheme?.lowercased()) { return url }
        }
        return nil
    }

    private func text() async -> String? {
        for provider in providers(of: .plainText) {
            let text: String? = await withCheckedContinuation { answer in
                _ = provider.loadObject(ofClass: String.self) { text, _ in answer.resume(returning: text) }
            }
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    /// The shared file only exists until the callback returns.
    private func copy(_ provider: NSItemProvider, as type: UTType) async throws -> URL {
        try await withCheckedThrowingContinuation { answer in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, error in
                answer.resume(
                    with: Result {
                        guard let file else { throw error ?? Failure.nothingUseful }
                        let copy = FileManager.default.temporaryDirectory
                            .appending(path: "\(UUID().uuidString).\(file.pathExtension)")
                        try FileManager.default.copyItem(at: file, to: copy)
                        return copy
                    }
                )
            }
        }
    }
}
