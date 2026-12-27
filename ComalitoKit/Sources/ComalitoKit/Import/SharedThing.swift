import Foundation
import UniformTypeIdentifiers

/// What another app shared, which can be the same thing in several forms.
@MainActor public struct SharedThing {
    /// Holds the forms it came in, to find out why an app's things can't be saved.
    public struct Unusable: Error { public var forms: [String] }

    private var attachments: [NSItemProvider]
    /// Some apps put their words beside the attachments.
    private var notes: [String]

    public init(items: [NSExtensionItem]) {
        attachments = items.flatMap { $0.attachments ?? [] }
        notes = items.compactMap { $0.attributedContentText?.string }
    }

    /// Leaves it in the app's inbox. Returns the dish's name or the site's, if there is one.
    public func save(to inbox: Inbox?) async throws -> String? {
        guard let inbox else { throw Unusable(forms: ["no shared folder"]) }
        if let page = await page(), let url = page.address {
            try inbox.add(.link(url, page: page))
            return page.dish ?? RecipeSource.site(of: url)
        }
        if let video = providers(of: .movie).first, let file = try? await copy(video, as: .movie) {
            try inbox.add(.video, files: [file])
            return nil
        }
        if let url = await url() {
            try inbox.add(.link(url))
            return RecipeSource.site(of: url)
        }
        let text = await text()
        // A picture beside a link is only its thumbnail.
        if let source = text.map(RecipeSource.shared), source.url != nil {
            try inbox.add(source)
            return source.site
        }
        var files: [URL] = []
        for image in providers(of: .image).prefix(Library.photosPerMemo) {
            if let file = try? await copy(image, as: .image) { files.append(file) }
        }
        if !files.isEmpty {
            try inbox.add(.photo, files: files)
            return nil
        }
        guard let text else { throw Unusable(forms: attachments.flatMap(\.registeredTypeIdentifiers)) }
        try inbox.add(.words(text))
        return nil
    }

    private func providers(of type: UTType) -> [NSItemProvider] {
        attachments.filter { $0.hasItemConformingToTypeIdentifier(type.identifier) }
    }

    /// Safari runs `ReadPage.js` on the open page, so the page doesn't have to be loaded again.
    private func page() async -> RecipePage? {
        guard let provider = providers(of: .propertyList).first else { return nil }
        return await withCheckedContinuation { answer in
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) { item, _ in
                let values = (item as? [String: Any])?["NSExtensionJavaScriptPreprocessingResultsKey"] as? [String: Any]
                answer.resume(returning: values.flatMap(RecipePage.init(shared:)))
            }
        }
    }

    private func url() async -> URL? {
        for provider in providers(of: .url) {
            for text in await words(of: provider, as: .url) {
                if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) { return url }
            }
        }
        return nil
    }

    private func text() async -> String? {
        var found = notes
        for provider in providers(of: .text) { found += await words(of: provider, as: .text) }
        let useful = found.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return useful.first { RecipeSource.link(in: $0) != nil } ?? useful.first
    }

    /// Apps are free to offer their words as text, an address or bytes, under any name for text. `loadObject` refuses
    /// text that is only called "plain text", which is how YouTube shares a link.
    private func words(of provider: NSItemProvider, as type: UTType) async -> [String] {
        let forms = provider.registeredTypeIdentifiers.filter {
            guard let form = UTType($0), form.conforms(to: type) else { return false }
            return !form.conforms(to: .fileURL) && !form.conforms(to: .html) && !form.conforms(to: .rtf)
        }
        var found: [String] = []
        for form in forms {
            let words: String? = await withCheckedContinuation { answer in
                provider.loadItem(forTypeIdentifier: form) { item, _ in
                    let words =
                        switch item {
                        case let text as String: text
                        case let url as URL: url.absoluteString
                        case let text as NSAttributedString: text.string
                        case let data as Data: String(data: data, encoding: .utf8)
                        default: nil as String?
                        }
                    answer.resume(returning: words)
                }
            }
            if let words { found.append(words) }
        }
        return found
    }

    /// The shared file only exists until the callback returns.
    private func copy(_ provider: NSItemProvider, as type: UTType) async throws -> URL {
        try await withCheckedThrowingContinuation { answer in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, error in
                answer.resume(
                    with: Result {
                        guard let file else { throw error ?? CocoaError(.fileNoSuchFile) }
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
