import Foundation
import Observation
import SwiftData

/// The only way to change stored data. Each function saves its change and the matching outbox entry together,
/// so nothing is ever saved without being sent, or sent without being saved.
///
/// There is one library per account, plus one for recipes made while signed out.
@MainActor @Observable public final class Library {
    public let container: ModelContainer
    /// Nothing while signed out. Changes are then not queued; signing in queues everything at once.
    public let accountID: String?
    /// Called after a change that needs sending.
    @ObservationIgnored public var onChange: (() -> Void)?

    let folder: URL
    var context: ModelContext { container.mainContext }

    /// Opens or creates the library in `folder`.
    public init(folder: URL, accountID: String?) throws {
        self.folder = folder
        self.accountID = accountID
        let files = FileManager.default
        for name in ["photos", "memos"] {
            try files.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        // One schema object for every library, because SwiftData traps when the same models are registered twice.
        container = try ModelContainer(
            for: Store.schema,
            configurations: ModelConfiguration(
                schema: Store.schema,
                url: folder.appending(path: "library.store"),
                cloudKitDatabase: .none
            )
        )
        container.mainContext.autosaveEnabled = false
    }

    /// Nothing was ever saved here.
    public var isEmpty: Bool {
        first(FetchDescriptor<RecipeRecord>()) == nil && first(FetchDescriptor<MealRecord>()) == nil
            && first(FetchDescriptor<MemoRecord>()) == nil
    }

    // MARK: - Recipes

    /// Saves an edit, or a new recipe when `id` is new. Returns the new version's ID, or nothing if it changed nothing.
    ///
    /// `start` is the version an editor began with. If somebody else's change arrived since, both are put together.
    @discardableResult
    public func saveRecipe(
        _ id: UUID,
        _ content: RecipeContent,
        reason: String? = nil,
        editedFrom start: UUID? = nil,
        forkedFrom source: ForkSource? = nil,
        memo: UUID? = nil,
        goesHome: Bool = true
    ) throws -> UUID? {
        var content = content.tidied()
        let now = Date.now
        let existing = recipe(id)
        // It left this phone while it was being edited, so the edit is this person's own recipe.
        if let existing, !existing.isMine, existing.deletedAt != nil {
            return try saveRecipe(UUID(), content, reason: reason, goesHome: false)
        }
        var questions: [RecipeMerge.Question] = []
        if let existing, let start, start != existing.versionID, let base = version(start) {
            let merge = RecipeMerge(base: base.content, mine: content, theirs: existing.content)
            (content, questions) = (merge.content.tidied(), merge.questions)
        }
        if let existing, !existing.isReadOnly, !questions.isEmpty {
            // The new answers replace older ones about the same lines.
            existing.questions =
                existing.questions.filter { old in !questions.contains { $0.id == old.id } } + questions
            if existing.content == content { try commit() }
        }
        if let existing, existing.isReadOnly || existing.content == content { return nil }

        let version = VersionRecord(
            id: UUID(),
            recipeID: id,
            parentID: existing?.versionID,
            content: content,
            reason: reason?.trimmed(to: 500).nonEmpty,
            createdAt: now
        )
        if existing?.isMine == false { version.authorID = me }
        context.insert(version)
        let record: RecipeRecord
        if let existing {
            existing.show(content, version: version.id)
            existing.updatedAt = now
            existing.conflictVersionID = nil
            record = existing
        } else {
            record = RecipeRecord(id: id, content: content, versionID: version.id, createdAt: now)
            record.forkedRecipeID = source?.recipeID
            record.forkedVersionID = source?.versionID
            record.forkedName = source?.name
            record.memoID = memo
            context.insert(record)
        }
        queue(save: version, of: record)
        if existing == nil, goesHome, household?.takesNewRecipes == true { putAtHome(record, true) }
        try commit()
        return version.id
    }

    /// Where a copied recipe came from.
    public struct ForkSource: Hashable, Sendable {
        public var recipeID: UUID
        public var versionID: UUID
        public var name: String

        public init(recipeID: UUID, versionID: UUID, name: String) {
            self.recipeID = recipeID
            self.versionID = versionID
            self.name = name
        }
    }

    /// Hides it now and erases it after 30 days. Its meals stay.
    public func deleteRecipe(_ id: UUID) throws {
        guard let recipe = recipe(id), recipe.deletedAt == nil, recipe.isMine else { return }
        recipe.deletedAt = .now
        recipe.isAtHome = false
        recipe.publicationState = nil
        recipe.liveVersionID = nil
        recipe.livePhotoID = nil
        queueCommand(.delete, id)
        try commit()
    }

    public func restoreRecipe(_ id: UUID) throws {
        guard let recipe = recipe(id), recipe.deletedAt != nil else { return }
        recipe.deletedAt = nil
        queueCommand(.restore, id)
        try commit()
    }

    /// For sorting by last opened. Not synced, so it isn't worth a version.
    public func markOpened(_ id: UUID) throws {
        recipe(id)?.openedAt = .now
        recipe(id)?.isNewAtHome = false
        try context.save()
    }

    /// The person has seen that another device's version won.
    public func dismissConflict(_ id: UUID) throws {
        recipe(id)?.conflictVersionID = nil
        try context.save()
    }

    public func recipe(_ id: UUID) -> RecipeRecord? {
        first(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.id == id }))
    }

    public func version(_ id: UUID) -> VersionRecord? {
        first(FetchDescriptor<VersionRecord>(predicate: #Predicate { $0.id == id }))
    }

    /// What led to the current version, newest first. Edits that lost to another device are left out.
    public func history(of recipe: RecipeRecord) -> [VersionRecord] {
        let id = recipe.id
        let all = fetch(FetchDescriptor<VersionRecord>(predicate: #Predicate { $0.recipeID == id }))
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chain: [VersionRecord] = []
        var next = byID[recipe.versionID]
        while let version = next, chain.count < all.count {
            chain.append(version)
            next = version.parentID.flatMap { byID[$0] }
        }
        return chain
    }

    /// Every change to ingredients and steps with its reason, newest first.
    public func changes(in recipe: RecipeRecord) -> [DatedChange] {
        let history = history(of: recipe)
        let isShared = recipe.isAtHome || !recipe.isMine || history.contains { $0.authorID != nil }
        return zip(history, history.dropFirst()).flatMap { newer, older in
            let author = isShared ? author(of: newer, in: recipe) : nil
            return RecipeChange.between(older.content, newer.content).map {
                DatedChange(
                    versionID: newer.id,
                    change: $0,
                    reason: newer.reason,
                    date: newer.createdAt,
                    author: author
                )
            }
        }
    }

    // MARK: - Meals

    /// What a cook enters about a meal.
    public struct MealEntry: Hashable, Sendable {
        public var recipeID: UUID?
        public var title: String
        public var cookedAt: Date
        public var stars: Int?
        public var note: String
        public var photoID: UUID?
        public var crop: PhotoCrop?
        public var rim: Rim
        /// Nothing leaves it as it was, which is only for meals from before this could be chosen.
        public var audience: MealAudience?
        /// For whoever sees it. The note is only for this person.
        public var caption: String

        public init(
            recipeID: UUID? = nil,
            title: String = "",
            cookedAt: Date = .now,
            stars: Int? = nil,
            note: String = "",
            photoID: UUID? = nil,
            crop: PhotoCrop? = nil,
            rim: Rim = .steel,
            audience: MealAudience? = nil,
            caption: String = ""
        ) {
            self.recipeID = recipeID
            self.title = title
            self.cookedAt = cookedAt
            self.stars = stars
            self.note = note
            self.photoID = photoID
            self.crop = crop
            self.rim = rim
            self.audience = audience
            self.caption = caption
        }

        @MainActor public init(_ meal: MealRecord) {
            self.init(
                recipeID: meal.recipeID,
                title: meal.title,
                cookedAt: meal.cookedAt,
                stars: meal.stars,
                note: meal.note,
                photoID: meal.photoID,
                crop: meal.crop,
                rim: meal.rim,
                audience: meal.audience,
                caption: meal.caption
            )
        }
    }

    /// `nextTime` also saves a new version of the recipe, in the same transaction.
    public func saveMeal(
        _ id: UUID,
        _ entry: MealEntry,
        nextTime: (content: RecipeContent, reason: String?)? = nil
    ) throws {
        let existing = meal(id)
        let meal = existing ?? MealRecord(id: id)
        guard meal.schema <= SyncSchema.current else { return }
        let linked = entry.recipeID.flatMap { recipe($0) }
        let before = meal.shown
        meal.recipeID = entry.recipeID
        // The version that was cooked, before any change for next time.
        meal.versionID = linked?.versionID
        meal.title = entry.title.trimmed(to: 200).nonEmpty ?? linked?.title ?? "Meal"
        meal.cookedAt = entry.cookedAt
        meal.stars = entry.stars
        meal.note = entry.note.trimmed(to: 5000)
        meal.photoID = entry.photoID
        meal.crop = entry.crop
        meal.rim = entry.rim
        if let audience = entry.audience {
            meal.audience = audience
            meal.caption = entry.caption.trimmed(to: 300)
            meal.isHiddenAtHome = false
            meal.schema = max(meal.schema, 4)
        }
        if meal.shown != before { (meal.shareState, meal.shareRefusal) = (nil, nil) }
        // Always later than what it replaces, even if the clock was set back.
        meal.updatedAt = max(.now, meal.updatedAt.addingTimeInterval(0.001))
        context.insert(meal)
        queue(save: meal)
        if existing == nil { markCooked(meal) }
        if let nextTime, let linked {
            // Commits the meal too.
            if try saveRecipe(linked.id, nextTime.content, reason: nextTime.reason) != nil { return }
        }
        try commit()
    }

    public func deleteMeal(_ id: UUID) throws {
        guard let meal = meal(id), meal.deletedAt == nil else { return }
        meal.deletedAt = .now
        unmarkCooked(meal)
        let change = Wire.DeleteMeal(id: UUID(), mealId: id)
        queue(change, id: change.id, recordID: id, isRecipe: false)
        try commit()
    }

    public func meal(_ id: UUID) -> MealRecord? {
        first(FetchDescriptor<MealRecord>(predicate: #Predicate { $0.id == id }))
    }

    // MARK: - Photos

    public enum PhotoSize: String, CaseIterable, Sendable { case large, small }

    public nonisolated static func photoURL(_ id: UUID, _ size: PhotoSize, in folder: URL) -> URL {
        folder.appending(path: "photos/\(id.uuidString.lowercased())-\(size.rawValue).jpg")
    }

    public func photoURL(_ id: UUID, _ size: PhotoSize) -> URL { Self.photoURL(id, size, in: folder) }

    /// Stores both sizes on disk. Call before saving the meal that uses it.
    public func addPhoto(large: Data, small: Data) throws -> UUID {
        let id = UUID()
        try large.write(to: photoURL(id, .large), options: .atomic)
        try small.write(to: photoURL(id, .small), options: .atomic)
        context.insert(PhotoRecord(id: id))
        try commit()
        return id
    }

    // MARK: - Recordings

    public func memoURL(_ id: UUID) -> URL { folder.appending(path: "memos/\(id.uuidString.lowercased()).m4a") }

    /// The photos a recipe is read from, in order.
    public func photoURLs(ofMemo id: UUID) -> [URL] {
        (0..<Self.photosPerMemo).map { memoPhotoURL(id, $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public static let photosPerMemo = 6

    private func memoPhotoURL(_ id: UUID, _ index: Int) -> URL {
        folder.appending(path: "memos/\(id.uuidString.lowercased())-\(index).jpg")
    }

    private func stillURL(_ id: UUID, _ index: Int) -> URL {
        folder.appending(path: "memos/\(id.uuidString.lowercased())-still-\(index).jpg")
    }

    /// Pictures from a video, in order. Kept only until the recipe is saved.
    public func stills(ofMemo id: UUID) -> [Data] {
        (0..<Stills.most).compactMap { try? Data(contentsOf: stillURL(id, $0)) }
    }

    func keepStills(_ stills: [Data], ofMemo id: UUID) throws {
        eraseStills(ofMemo: id)
        for (index, still) in stills.prefix(Stills.most).enumerated() {
            try still.write(to: stillURL(id, index), options: .atomic)
        }
    }

    private func eraseStills(ofMemo id: UUID) {
        for index in 0..<Stills.most { try? FileManager.default.removeItem(at: stillURL(id, index)) }
    }

    /// Starts a recipe from a page, from photos or from words. `photos` are JPEG or HEIC files.
    public func addMemo(_ id: UUID, from source: RecipeSource, photos: [Data] = []) throws {
        for (index, photo) in photos.prefix(Self.photosPerMemo).enumerated() {
            try photo.write(to: memoPhotoURL(id, index), options: .atomic)
        }
        let memo = MemoRecord(id: id, duration: 0)
        memo.draft = .unwritten(recordingName: nil, source: source)
        context.insert(memo)
        try context.save()
    }

    /// Registers a recording that is already at `memoURL(id)`. `name` is what someone called its file.
    public func addMemo(
        _ id: UUID,
        duration: TimeInterval,
        name: String? = nil,
        source: RecipeSource? = nil
    ) throws {
        let memo = MemoRecord(id: id, duration: duration)
        memo.draft = .unwritten(recordingName: name.flatMap(DishName.fromFile), source: source)
        context.insert(memo)
        try context.save()
    }

    public func memo(_ id: UUID) -> MemoRecord? {
        first(FetchDescriptor<MemoRecord>(predicate: #Predicate { $0.id == id }))
    }

    /// Recordings that aren't a saved recipe yet, newest first.
    public func openMemos() -> [MemoRecord] {
        let done = MemoRecord.Stage.reviewed
        return fetch(FetchDescriptor<MemoRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
            .filter { $0.stage != done }
    }

    public func updateMemo(_ id: UUID, _ change: (MemoRecord) -> Void) throws {
        guard let memo = memo(id) else { return }
        change(memo)
        try context.save()
    }

    /// Keeps what was checked so far, for closing the draft and finishing later.
    public func keepDraft(
        _ id: UUID,
        _ content: RecipeContent,
        openFlags: [RecipeDraft.Flag],
        nameCheck: RecipeDraft.NameCheck? = nil
    ) throws {
        try updateMemo(id) {
            // Already saved as a recipe, or still being written.
            guard $0.stage == .drafted, var draft = $0.draft else { return }
            draft.content = content
            draft.flags = openFlags
            draft.nameCheck = nameCheck
            if draft != $0.draft { $0.draft = draft }
        }
    }

    /// Saves the checked draft as a recipe and links the recording to it. `openFlags` can still be answered later.
    public func finishMemo(_ id: UUID, as content: RecipeContent, openFlags: [RecipeDraft.Flag]) throws -> UUID {
        let recipeID = memo(id)?.recipeID ?? UUID()
        if let memo = memo(id) {
            memo.stage = .reviewed
            memo.recipeID = recipeID
            var checked = RecipeDraft(content: content, flags: openFlags)
            checked.source = memo.draft?.source
            memo.draft = checked
        }
        if try saveRecipe(recipeID, content, memo: id) == nil { try commit() }
        eraseStills(ofMemo: id)
        return recipeID
    }

    /// Erases a recording for good. The recipe stays.
    public func deleteMemo(_ id: UUID) throws {
        if let memo = memo(id) { context.delete(memo) }
        for recipe in fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.memoID == id })) {
            recipe.memoID = nil
        }
        try context.save()
        for file in [memoURL(id)] + photoURLs(ofMemo: id) { try? FileManager.default.removeItem(at: file) }
        eraseStills(ofMemo: id)
    }

    // MARK: - Outbox

    private func queue(save version: VersionRecord, of recipe: RecipeRecord) {
        var source: Wire.SaveRecipe.Source?
        if let recipeID = recipe.forkedRecipeID, let versionID = recipe.forkedVersionID, version.parentID == nil {
            source = .init(recipeId: recipeID, versionId: versionID)
        }
        let change = Wire.SaveRecipe(
            id: UUID(),
            recipeId: recipe.id,
            version: .init(
                id: version.id,
                parentId: version.parentID,
                schema: version.schema,
                content: version.content,
                reason: version.reason,
                createdAt: version.createdAt.milliseconds
            ),
            forkedFrom: source
        )
        queue(change, id: change.id, recordID: recipe.id, isRecipe: true)
    }

    private func queueCommand(_ kind: Wire.RecipeCommand.Kind, _ recipeID: UUID) {
        let change = Wire.RecipeCommand(type: kind, id: UUID(), recipeId: recipeID)
        queue(change, id: change.id, recordID: recipeID, isRecipe: true)
    }

    func queue(save meal: MealRecord) {
        let change = Wire.SaveMeal(
            id: UUID(),
            mealId: meal.id,
            schema: meal.schema,
            photoId: meal.photoID,
            content: .init(
                recipeId: meal.recipeID,
                versionId: meal.versionID,
                title: meal.title,
                cookedAt: max(0, meal.cookedAt.milliseconds),
                stars: meal.stars,
                note: meal.note,
                crop: meal.crop,
                rim: meal.rim,
                hidden: meal.isHiddenAtHome ? true : nil,
                audience: meal.audience?.rawValue,
                caption: meal.caption.nonEmpty
            ),
            updatedAt: meal.updatedAt.milliseconds
        )
        queue(change, id: change.id, recordID: meal.id, isRecipe: false)
    }

    func queue(_ change: some Encodable, id: UUID, recordID: UUID, isRecipe: Bool) {
        guard accountID != nil else { return }
        var last = FetchDescriptor<OutboxRecord>(sortBy: [SortDescriptor(\.order, order: .reverse)])
        last.fetchLimit = 1
        let order = (first(last)?.order ?? 0) + 1
        context.insert(
            OutboxRecord(id: id, order: order, recordID: recordID, isRecipe: isRecipe, payload: JSON.encode(change))
        )
    }

    /// Queues every record. The server skips what it already has, so this repairs anything it is missing.
    func queueEverything() throws {
        for change in fetch(FetchDescriptor<OutboxRecord>()) { context.delete(change) }
        for recipe in fetch(FetchDescriptor<RecipeRecord>()) where !recipe.isReadOnly && recipe.isMine {
            for version in history(of: recipe).reversed() { queue(save: version, of: recipe) }
            if recipe.deletedAt != nil { queueCommand(.delete, recipe.id) }
            if recipe.isAtHome { putAtHome(recipe, true) }
        }
        for meal in fetch(FetchDescriptor<MealRecord>())
        where meal.schema <= SyncSchema.current && meal.deletedAt == nil {
            queue(save: meal)
        }
        queueKitchen()
        try commit()
    }

    // MARK: - Moving between accounts

    /// Moves everything from another library into this one, files included, then empties it.
    /// Used for recipes made before signing in, and to keep recipes on the phone after deleting an account.
    public func absorb(_ other: Library) throws {
        // What others at home own can't come along under its own ID, so this makes copies first.
        try other.keepCopiesOfOthers()
        let files = FileManager.default
        for name in ["photos", "memos"] {
            let source = other.folder.appending(path: name)
            for file in try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                let target = folder.appending(path: "\(name)/\(file.lastPathComponent)")
                // Copied, not moved, until the records are safely saved.
                if !files.fileExists(atPath: target.path) { try files.copyItem(at: file, to: target) }
            }
        }
        for old in other.fetch(FetchDescriptor<VersionRecord>()) where version(old.id) == nil {
            let copy = VersionRecord(
                id: old.id,
                recipeID: old.recipeID,
                parentID: old.parentID,
                content: old.content,
                reason: old.reason,
                createdAt: old.createdAt
            )
            copy.schema = old.schema
            copy.authorID = old.authorID
            copy.authorName = old.authorName
            context.insert(copy)
        }
        for old in other.fetch(FetchDescriptor<RecipeRecord>()) where recipe(old.id) == nil && old.deletedAt == nil {
            let copy = RecipeRecord(
                id: old.id,
                content: old.content,
                versionID: old.versionID,
                createdAt: old.createdAt
            )
            copy.schema = old.schema
            copy.updatedAt = old.updatedAt
            copy.openedAt = old.openedAt
            copy.forkedRecipeID = old.forkedRecipeID
            copy.forkedVersionID = old.forkedVersionID
            copy.forkedName = old.forkedName
            copy.memoID = old.memoID
            context.insert(copy)
            for version in history(of: copy).reversed() { queue(save: version, of: copy) }
        }
        for old in other.fetch(FetchDescriptor<MealRecord>()) where meal(old.id) == nil && old.deletedAt == nil {
            let copy = MealRecord(id: old.id)
            copy.recipeID = old.recipeID
            copy.versionID = old.versionID
            copy.title = old.title
            copy.cookedAt = old.cookedAt
            copy.stars = old.stars
            copy.note = old.note
            copy.photoID = old.photoID
            copy.crop = old.crop
            copy.rim = old.rim
            // Whoever saw it did so through the account it leaves. In another one that is chosen again.
            copy.audience = old.audience.map { _ in .onlyMe }
            copy.caption = old.caption
            copy.isHiddenAtHome = old.isHiddenAtHome
            copy.schema = old.schema
            copy.updatedAt = old.updatedAt
            context.insert(copy)
            queue(save: copy)
        }
        let knownPhotos = Set(fetch(FetchDescriptor<PhotoRecord>()).map(\.id))
        for old in other.fetch(FetchDescriptor<PhotoRecord>()) where !knownPhotos.contains(old.id) {
            context.insert(PhotoRecord(id: old.id))
        }
        for old in other.fetch(FetchDescriptor<MemoRecord>()) where memo(old.id) == nil {
            let copy = MemoRecord(id: old.id, duration: old.duration)
            copy.stage = old.stage
            copy.problem = old.problem
            copy.transcript = old.transcript
            copy.draft = old.draft
            copy.recipeID = old.recipeID
            context.insert(copy)
        }
        absorbKitchen(of: other)
        try commit()
        try other.erase()
    }

    /// Empties this library. Only for one whose contents are safe somewhere else.
    private func erase() throws {
        try context.delete(model: RecipeRecord.self)
        try context.delete(model: VersionRecord.self)
        try context.delete(model: MealRecord.self)
        try context.delete(model: PhotoRecord.self)
        try context.delete(model: MemoRecord.self)
        try context.delete(model: GroceryRecord.self)
        try context.delete(model: PlanRecord.self)
        try context.delete(model: HouseholdRecord.self)
        try context.delete(model: PersonRecord.self)
        try context.delete(model: PlateRecord.self)
        try context.delete(model: OutboxRecord.self)
        try context.delete(model: SyncRecord.self)
        try context.save()
        for name in ["photos", "memos"] {
            for file in try FileManager.default.contentsOfDirectory(
                at: folder.appending(path: name),
                includingPropertiesForKeys: nil
            ) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    // MARK: - Saving

    /// Saves everything or nothing. The caller shows the error, and what was on screen is still there to try again.
    func commit() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        onChange?()
    }

    func fetch<Record: PersistentModel>(_ descriptor: FetchDescriptor<Record>) -> [Record] {
        (try? context.fetch(descriptor)) ?? []
    }

    func first<Record: PersistentModel>(_ descriptor: FetchDescriptor<Record>) -> Record? {
        var descriptor = descriptor
        descriptor.fetchLimit = 1
        return fetch(descriptor).first
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension Library {
    /// Finishes what deleting promised: after 30 days the recipe and its versions are gone from this phone too.
    func eraseOldDeletions(now: Date = .now) throws {
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        // Also what somebody took out of the cookbook, once there was time to keep a copy.
        let old = fetch(
            FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.deletedAt != nil || $0.leftHomeAt != nil })
        )
        .filter { ($0.deletedAt ?? $0.leftHomeAt ?? now) < cutoff }
        for recipe in old {
            let id = recipe.id
            try context.delete(model: VersionRecord.self, where: #Predicate { $0.recipeID == id })
            context.delete(recipe)
        }
        eraseOldEntries(before: cutoff)
        try context.save()
    }
}
