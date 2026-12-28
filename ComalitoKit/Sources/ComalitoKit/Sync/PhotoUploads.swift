import Foundation

/// Uploads photos in the background, so they finish after the app is closed.
/// What still needs uploading is read from the library, never from the system's list, which a force quit empties.
@MainActor final class PhotoUploads {
    private let library: Library
    private let api: API
    private let session: URLSession
    private let delegate: Delegate

    init(library: Library, api: API) {
        self.library = library
        self.api = api
        delegate = Delegate()
        let configuration: URLSessionConfiguration
        #if os(iOS)
            // One session per account, so an upload can't end up in someone else's.
            configuration = .background(withIdentifier: "com.chrisgo.comalito.photos.\(library.accountID ?? "none")")
            configuration.sessionSendsLaunchEvents = true
        #else
            configuration = .ephemeral
        #endif
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        delegate.onFinish = { [weak self] upload, succeeded in
            Task { @MainActor in self?.finished(upload, succeeded) }
        }
    }

    func stop() { session.invalidateAndCancel() }

    private func finished(_ name: String, _ succeeded: Bool) {
        guard succeeded, let upload = Self.upload(named: name) else { return }
        // If this can't be saved, the photo is simply sent again, which the server ignores.
        try? library.markUploaded(upload)
    }

    /// Starts every missing upload that isn't already running.
    func start() async {
        let running = Set(await session.allTasks.compactMap(\.taskDescription))
        for upload in library.pendingUploads() where !running.contains(Self.name(upload)) {
            guard let request = try? await request(for: upload) else { return }
            let file = library.photoURL(upload.id, upload.size)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let task = session.uploadTask(with: request, fromFile: file)
            task.taskDescription = Self.name(upload)
            task.resume()
        }
    }

    /// Uploads one photo now, while someone waits to publish it.
    func finish(_ photo: UUID) async throws {
        for upload in library.pendingUploads() where upload.id == photo {
            let request = try await request(for: upload)
            let (_, response) = try await URLSession.shared.upload(
                for: request,
                fromFile: library.photoURL(upload.id, upload.size)
            )
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 204 else { throw ServerError(status: status, code: "upload_failed") }
            try library.markUploaded(upload)
        }
    }

    private func request(for upload: Library.PendingUpload) async throws -> URLRequest {
        try await api.signedUpload("/v1/photos/\(upload.id)/\(upload.size.rawValue)")
    }

    private static func name(_ upload: Library.PendingUpload) -> String { "\(upload.id)/\(upload.size.rawValue)" }

    private static func upload(named name: String) -> Library.PendingUpload? {
        let parts = name.split(separator: "/")
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])),
            let size = Library.PhotoSize(rawValue: String(parts[1]))
        else { return nil }
        return .init(id: id, size: size)
    }

    private final class Delegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        /// Set once, before the session is used.
        var onFinish: (@Sendable (String, Bool) -> Void)?

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            guard let name = task.taskDescription else { return }
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            onFinish?(name, error == nil && status == 204)
        }
    }
}
