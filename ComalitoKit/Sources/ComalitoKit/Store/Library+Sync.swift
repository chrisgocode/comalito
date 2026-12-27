import Foundation
import SwiftData

/// The sync engine's side of the library: what to send, and what came back.
extension Library {
    private var syncRecord: SyncRecord {
        if let record = first(FetchDescriptor<SyncRecord>()) { return record }
        let record = SyncRecord()
        context.insert(record)
        return record
    }

    var cursor: Int { syncRecord.cursor }

    /// An updated app may understand records it skipped before, so it reads everything again.
    func startOverIfAppWasUpdated() throws {
        let record = syncRecord
        guard record.schema < SyncSchema.current else { return }
        record.schema = SyncSchema.current
        record.cursor = 0
        try context.save()
    }

    /// Notices a server that was restored from a backup. Returns whether everything has to be read and sent again.
    func adopt(epoch: String) throws -> Bool {
        let record = syncRecord
        guard record.epoch != epoch else { return false }
        let isFirst = record.epoch == nil
        record.epoch = epoch
        guard !isFirst else {
            try context.save()
            return false
        }
        record.cursor = 0
        try queueEverything()
        return true
    }

    // MARK: - Sending

    struct Batch {
        var ids: [UUID]
        var payloads: [Data]
    }

    func nextBatch(limit: Int = 25) -> Batch {
        var descriptor = FetchDescriptor<OutboxRecord>(
            predicate: #Predicate { $0.refusal == nil },
            sortBy: [SortDescriptor(\.order)]
        )
        descriptor.fetchLimit = limit
        let changes = fetch(descriptor)
        return Batch(ids: changes.map(\.id), payloads: changes.map(\.payload))
    }

    /// How many changes the server refused for good. Shown as "Not synced".
    public var refusedChanges: Int {
        (try? context.fetchCount(FetchDescriptor<OutboxRecord>(predicate: #Predicate { $0.refusal != nil }))) ?? 0
    }

    func record(_ results: [Wire.PushReply.Result]) throws {
        for result in results {
            let id = result.id
            guard let change = first(FetchDescriptor<OutboxRecord>(predicate: #Predicate { $0.id == id })) else {
                continue
            }
            switch result.status {
            case .applied:
                context.delete(change)
            case .conflict:
                context.delete(change)
                recipe(change.recordID)?.conflictVersionID = recipe(change.recordID)?.versionID
            case .rejected:
                // The server already has this version, from before it was restored.
                if result.code == "duplicate_version" {
                    context.delete(change)
                } else {
                    change.refusal = result.code ?? "invalid"
                }
            }
        }
        try context.save()
    }

    // MARK: - Receiving

    /// Saves a page and how far it reached in one transaction, so a crash can't skip or half-apply it.
    func apply(_ page: Wire.PullReply) throws {
        do {
            for item in page.items {
                switch item {
                case .version(let version): apply(version)
                case .recipe(let recipe): apply(recipe)
                case .meal(let meal): apply(meal)
                case .photo(let photo): apply(photo)
                case .publication(let publication): apply(publication)
                case .entry(let entry): apply(entry)
                case .unknown: break
                }
            }
            syncRecord.cursor = page.cursor
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func isWaitingToSend(_ recordID: UUID) -> Bool {
        first(FetchDescriptor<OutboxRecord>(predicate: #Predicate { $0.recordID == recordID && $0.refusal == nil }))
            != nil
    }

    private func apply(_ item: Wire.Version) {
        guard version(item.id) == nil else { return }
        let record = VersionRecord(
            id: item.id,
            recipeID: item.recipeId,
            parentID: item.parentId,
            content: item.content,
            reason: item.reason,
            createdAt: Date(milliseconds: item.createdAt)
        )
        record.schema = item.schema
        context.insert(record)
    }

    private func apply(_ item: Wire.Recipe) {
        // Versions have lower numbers than the recipe that points at them, so this one has already arrived.
        let current = version(item.versionId)
        let record: RecipeRecord
        if let existing = recipe(item.id) {
            record = existing
        } else {
            let content = current?.content ?? RecipeContent()
            record = RecipeRecord(
                id: item.id,
                content: content,
                versionID: item.versionId,
                createdAt: Date(milliseconds: item.createdAt)
            )
            context.insert(record)
        }
        record.serverVersionID = item.versionId
        record.forkedRecipeID = item.forkedRecipeId
        record.forkedVersionID = item.forkedVersionId
        record.forkedName = item.forkedName
        record.updatedAt = Date(milliseconds: item.updatedAt)
        record.deletedAt = item.deletedAt.map { Date(milliseconds: $0) }
        settle(record)
    }

    /// Shows the server's version, unless an edit made here is still on its way there.
    private func settle(_ record: RecipeRecord) {
        guard !isWaitingToSend(record.id), let id = record.serverVersionID, let version = version(id) else { return }
        if record.versionID != id || record.schema != version.schema {
            record.show(version.content, version: id, schema: version.schema)
        }
        if record.conflictVersionID == id { record.conflictVersionID = nil }
    }

    /// After sending: a recipe whose edit lost now takes the version that won, which may have arrived earlier.
    func settleRecipes() throws {
        for recipe in fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.conflictVersionID != nil })) {
            settle(recipe)
        }
        try context.save()
    }

    private func apply(_ item: Wire.Meal) {
        let existing = meal(item.id)
        let updatedAt = Date(milliseconds: item.updatedAt)
        // A later edit made here is still on its way.
        if let existing, isWaitingToSend(item.id), item.deletedAt == nil,
            existing.updatedAt.milliseconds > item.updatedAt
        {
            return
        }
        let record = existing ?? MealRecord(id: item.id)
        if existing == nil { context.insert(record) }
        record.updatedAt = updatedAt
        record.schema = item.schema
        record.deletedAt = item.deletedAt.map { Date(milliseconds: $0) }
        record.photoID = item.photoId
        guard let content = item.content else { return }
        record.recipeID = content.recipeId
        record.versionID = content.versionId
        record.title = content.title
        record.cookedAt = Date(milliseconds: content.cookedAt)
        record.stars = content.stars
        record.note = content.note
        record.crop = content.crop
        record.rim = content.rim
    }

    private func apply(_ item: Wire.Photo) {
        guard item.ready == 1 else { return }
        let record = photo(item.id) ?? PhotoRecord(id: item.id)
        record.isLargeUploaded = true
        record.isSmallUploaded = true
        context.insert(record)
    }

    private func apply(_ item: Wire.Publication) {
        guard let recipe = recipe(item.id) else { return }
        recipe.publicationState = item.state
        recipe.publicationRefusal = item.refusal
        recipe.liveVersionID = item.liveVersionId
        recipe.livePhotoID = item.livePhotoId
        recipe.isHiddenByReports = item.hidden == 1
    }

    /// Shows the new state right after asking, before the next pull confirms it.
    public func setPublication(_ state: String, for recipeID: UUID) throws {
        guard let recipe = recipe(recipeID) else { return }
        recipe.publicationState = state
        if state == "private" {
            recipe.liveVersionID = nil
            recipe.livePhotoID = nil
        }
        try context.save()
    }

    // MARK: - Photos

    private func photo(_ id: UUID) -> PhotoRecord? {
        first(FetchDescriptor<PhotoRecord>(predicate: #Predicate { $0.id == id }))
    }

    struct PendingUpload: Hashable {
        var id: UUID
        var size: PhotoSize
    }

    func pendingUploads() -> [PendingUpload] {
        fetch(FetchDescriptor<PhotoRecord>(predicate: #Predicate { !$0.isLargeUploaded || !$0.isSmallUploaded }))
            .flatMap {
                photo in
                var sizes: [PhotoSize] = []
                if !photo.isSmallUploaded { sizes.append(.small) }
                if !photo.isLargeUploaded { sizes.append(.large) }
                return sizes.map { PendingUpload(id: photo.id, size: $0) }
            }
    }

    func markUploaded(_ upload: PendingUpload) throws {
        guard let photo = photo(upload.id) else { return }
        switch upload.size {
        case .large: photo.isLargeUploaded = true
        case .small: photo.isSmallUploaded = true
        }
        try context.save()
    }
}
