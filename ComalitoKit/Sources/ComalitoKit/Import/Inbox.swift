import Foundation

/// Where the share sheet leaves things until the app is open. Its part of the app is stopped after a few seconds,
/// too soon to write a recipe.
public struct Inbox: Sendable {
    public struct Item: Codable, Hashable, Identifiable, Sendable {
        public var id = UUID()
        public var date = Date.now
        public var source: RecipeSource
        /// The files that came with it, in order. Photos, or one video.
        var files: [String] = []
    }

    let folder: URL

    /// Shared by the app and its share sheet. Nothing if this build isn't allowed to share a folder.
    public static let shared = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: "group.com.chrisgo.comalito")
        .map { Inbox(folder: $0.appending(path: "inbox")) }

    init(folder: URL) { self.folder = folder }

    /// Copies the files, which only exist while something is being shared.
    @discardableResult
    public func add(_ source: RecipeSource, files: [URL] = []) throws -> Item {
        let manager = FileManager.default
        var item = Item(source: source)
        // Named so the app doesn't see it until it is complete.
        let working = folder.appending(path: ".\(item.id.uuidString)")
        try manager.createDirectory(at: working, withIntermediateDirectories: true)
        do {
            for (index, file) in files.enumerated() {
                let name = "\(index).\(file.pathExtension)"
                try manager.copyItem(at: file, to: working.appending(path: name))
                item.files.append(name)
            }
            try JSON.encode(item).write(to: working.appending(path: "item.json"))
            try manager.moveItem(at: working, to: folder.appending(path: item.id.uuidString))
        } catch {
            try? manager.removeItem(at: working)
            throw error
        }
        return item
    }

    /// Oldest first.
    public func items() -> [Item] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .compactMap { try? Data(contentsOf: folder.appending(path: "\($0)/item.json")) }
            .compactMap { JSON.decode(Item.self, from: $0) }
            .sorted { $0.date < $1.date }
    }

    public func files(of item: Item) -> [URL] {
        item.files.map { folder.appending(path: "\(item.id.uuidString)/\($0)") }
    }

    public func remove(_ item: Item) {
        try? FileManager.default.removeItem(at: folder.appending(path: item.id.uuidString))
    }
}

extension Library {
    /// Moves one shared thing into the library. The memo has the item's ID, so stopping halfway doesn't make two.
    public func take(_ item: Inbox.Item, from inbox: Inbox) async throws {
        if memo(item.id) == nil {
            let files = inbox.files(of: item)
            if item.source.kind == .video, let video = files.first {
                try await addVideo(item.id, from: video, page: item.source.url)
            } else {
                try addMemo(item.id, from: item.source, photos: files.map { try Data(contentsOf: $0) })
            }
        }
        inbox.remove(item)
    }
}
