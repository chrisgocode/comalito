import Foundation
import SwiftData

/// The newest record layout this app understands. Raise it together with `CURRENT_SCHEMA` in the backend.
public enum SyncSchema {
    public static let current = 4
    /// For everything that hasn't changed since. An older app on another device can then still edit it.
    static let first = 1

    /// 2: a recipe can have a link, which an older app would drop.
    static func needed(by content: RecipeContent) -> Int { content.link == nil ? first : 2 }
}

/// Everything a library stores. A new record, or a new property that is optional or has a default, needs no more than
/// being added here: SwiftData brings older files along by itself. `LibraryTests` opens one of every shipped layout.
/// Anything else needs a `VersionedSchema` with frozen copies of the old records, and a migration plan.
enum Store {
    static let schema = Schema([
        RecipeRecord.self, VersionRecord.self, MealRecord.self, PhotoRecord.self, MemoRecord.self,
        GroceryRecord.self, PlanRecord.self,
        HouseholdRecord.self, PersonRecord.self, PlateRecord.self,
        OutboxRecord.self, SyncRecord.self,
    ])
}

/// A recipe as it is now. Change it only through `Library`.
@Model public final class RecipeRecord {
    @Attribute(.unique) public private(set) var id: UUID
    /// Copies of what lists sort and show, so they don't decode every recipe.
    public private(set) var title: String
    public private(set) var from: String?
    public private(set) var versionID: UUID
    /// The version the server last said is current. Differs from `versionID` while an edit waits to be sent.
    var serverVersionID: UUID?
    var schema: Int
    private var contentData: Data
    public var createdAt: Date
    public internal(set) var updatedAt: Date
    public internal(set) var openedAt: Date
    public internal(set) var deletedAt: Date?

    /// Set when this began as someone else's recipe.
    public internal(set) var forkedRecipeID: UUID?
    var forkedVersionID: UUID?
    public internal(set) var forkedName: String?

    /// The recording it was written from. Exists only on this phone.
    public internal(set) var memoID: UUID?
    /// Another device saved a newer version first, so an edit made here went to the history instead.
    public internal(set) var conflictVersionID: UUID?

    var publicationState: String?
    var publicationRefusal: String?
    public internal(set) var liveVersionID: UUID?
    /// The photo others see. Chosen again when changes are published, so it isn't taken away by accident.
    public internal(set) var livePhotoID: UUID?
    var isHiddenByReports: Bool

    /// Whose recipe it is, when it is somebody else's at home. Nothing for their own.
    public internal(set) var ownerID: UUID?
    /// In the household's cookbook.
    public internal(set) var isAtHome = false
    /// Somebody at home put it in, and it wasn't opened yet.
    public internal(set) var isNewAtHome = false
    /// When its owner took it out of the cookbook. A copy can be kept for a while.
    public internal(set) var leftHomeAt: Date?
    /// The recipe that took this one's place when somebody left. This one goes once everything points there.
    var replacedByID: UUID?
    private var questionsData: Data?

    init(id: UUID, content: RecipeContent, versionID: UUID, createdAt: Date) {
        self.id = id
        title = content.title
        from = content.from
        self.versionID = versionID
        schema = SyncSchema.needed(by: content)
        contentData = JSON.encode(content)
        self.createdAt = createdAt
        updatedAt = createdAt
        openedAt = createdAt
        isHiddenByReports = false
    }

    public var content: RecipeContent {
        JSON.decode(RecipeContent.self, from: contentData) ?? RecipeContent(title: title)
    }

    /// Written by a newer version of the app. Shown, but not edited, so no field is lost.
    public var isReadOnly: Bool { schema > SyncSchema.current }

    func show(_ content: RecipeContent, version: UUID, schema: Int? = nil) {
        title = content.title
        from = content.from
        contentData = JSON.encode(content)
        versionID = version
        self.schema = schema ?? SyncSchema.needed(by: content)
    }

    /// What two people changed on the same line at the same time. Theirs stands until this is answered.
    public internal(set) var questions: [RecipeMerge.Question] {
        get { questionsData.flatMap { JSON.decode([RecipeMerge.Question].self, from: $0) } ?? [] }
        set { questionsData = newValue.isEmpty ? nil : JSON.encode(newValue) }
    }

    /// Only the person it belongs to can publish, delete or take out a recipe.
    public var isMine: Bool { ownerID == nil }

    /// Changes made since it was published stay private until they are published too.
    public var hasUnpublishedChanges: Bool { liveVersionID.map { $0 != versionID } ?? false }

    public enum Publication: Hashable, Sendable {
        case onlyMe
        case checking
        case isPublic
        /// With the server's reason, such as "contact_details".
        case refused(String)
        /// Several people reported it, so nobody else sees it until it has been looked at.
        case hidden
    }

    public var publication: Publication {
        switch publicationState {
        case "checking": .checking
        case "refused": .refused(publicationRefusal ?? "")
        case "public": isHiddenByReports ? .hidden : .isPublic
        default: .onlyMe
        }
    }
}

/// One saved edit. Never changes.
@Model public final class VersionRecord {
    @Attribute(.unique) public private(set) var id: UUID
    public private(set) var recipeID: UUID
    public private(set) var parentID: UUID?
    var schema: Int
    private var contentData: Data
    /// Why it was changed, in the cook's words.
    public private(set) var reason: String?
    public private(set) var createdAt: Date
    /// Who saved it at home, and what they were called then. Nothing for a recipe's own cook.
    public internal(set) var authorID: UUID?
    public internal(set) var authorName: String?

    init(id: UUID, recipeID: UUID, parentID: UUID?, content: RecipeContent, reason: String?, createdAt: Date) {
        self.id = id
        self.recipeID = recipeID
        self.parentID = parentID
        schema = SyncSchema.needed(by: content)
        contentData = JSON.encode(content)
        self.reason = reason
        self.createdAt = createdAt
    }

    public var content: RecipeContent { JSON.decode(RecipeContent.self, from: contentData) ?? RecipeContent() }
}

/// Who sees a meal: its photo, name, day and caption. Never its stars or note.
public enum MealAudience: String, Codable, Sendable {
    case onlyMe = "me"
    /// The people in this person's household.
    case home
    /// Also everyone who follows them, once the server has checked it.
    case followers
}

/// One time something was cooked. Others see it only if its cook chose that for this one.
@Model public final class MealRecord {
    @Attribute(.unique) public private(set) var id: UUID
    public internal(set) var recipeID: UUID?
    var versionID: UUID?
    /// The dish's name then, kept even if the recipe is renamed or deleted.
    public internal(set) var title: String
    public internal(set) var cookedAt: Date
    public internal(set) var stars: Int?
    public internal(set) var note: String
    public internal(set) var photoID: UUID?
    private var cropData: Data?
    private var rimName: String
    var schema: Int
    var updatedAt: Date
    public internal(set) var deletedAt: Date?
    /// Not shown at home, although the recipe is in the cookbook. Only for meals from before `audience`.
    public internal(set) var isHiddenAtHome = false
    private var audienceName: String?
    /// What its cook says about it to whoever sees it.
    public internal(set) var caption = ""
    /// What the server last said about showing it.
    var shareState: String?
    var shareRefusal: String?

    init(id: UUID) {
        self.id = id
        title = ""
        cookedAt = .now
        note = ""
        rimName = Rim.steel.rawValue
        schema = SyncSchema.first
        updatedAt = .distantPast
    }

    public internal(set) var crop: PhotoCrop? {
        get { cropData.flatMap { JSON.decode(PhotoCrop.self, from: $0) } }
        set { cropData = newValue.map { JSON.encode($0) } }
    }

    public internal(set) var rim: Rim {
        get { Rim(rawValue: rimName) ?? .steel }
        set { rimName = newValue.rawValue }
    }

    /// Nothing for a meal from before this could be chosen. Those are never on anybody's home page.
    public internal(set) var audience: MealAudience? {
        get { audienceName.flatMap(MealAudience.init) }
        set { audienceName = newValue?.rawValue }
    }

    static var forFollowers: FetchDescriptor<MealRecord> {
        let followers = MealAudience.followers.rawValue
        return FetchDescriptor(predicate: #Predicate { $0.audienceName == followers && $0.deletedAt == nil })
    }

    public enum Sharing: Hashable, Sendable {
        case onlyMe, home, followers
        /// At home they see it already. Followers do once it was checked.
        case checking
        /// With the server's reason, such as "contact_details".
        case refused(String)
        /// Several people reported it, so nobody else sees it until it has been looked at.
        case hidden
    }

    public var sharing: Sharing {
        switch (audience, shareState) {
        case (nil, _), (.onlyMe, _): .onlyMe
        case (_, "hidden"): .hidden
        case (.home, _): .home
        case (.followers, "refused"): .refused(shareRefusal ?? "")
        case (.followers, "followers"): .followers
        case (.followers, _): .checking
        }
    }

    /// Everything others can see. The server checks it again when any of it changes.
    struct Shown: Equatable {
        var audience: MealAudience?
        var recipeID: UUID?
        var title: String
        var caption: String
        var photoID: UUID?
        var crop: PhotoCrop?
        var rim: Rim
        var cookedAt: Date
    }

    var shown: Shown {
        Shown(
            audience: audience,
            recipeID: recipeID,
            title: title,
            caption: caption,
            photoID: photoID,
            crop: crop,
            rim: rim,
            cookedAt: cookedAt
        )
    }
}

/// The part of a photo shown on the round plate.
public struct PhotoCrop: Codable, Hashable, Sendable {
    /// The centre, as fractions of the photo's width and height.
    public var x: Double
    public var y: Double
    /// As a fraction of the photo's shorter side.
    public var radius: Double

    public init(x: Double, y: Double, radius: Double) {
        self.x = x
        self.y = y
        self.radius = radius
    }

    public static let centred = PhotoCrop(x: 0.5, y: 0.5, radius: 0.5)
}

/// A photo's upload state. The files are on disk, named by `id`.
@Model final class PhotoRecord {
    @Attribute(.unique) var id: UUID
    var isLargeUploaded: Bool
    var isSmallUploaded: Bool

    init(id: UUID, isUploaded: Bool = false) {
        self.id = id
        isLargeUploaded = isUploaded
        isSmallUploaded = isUploaded
    }
}

/// A recording on its way to becoming a recipe. Saved at every stage, so it continues after a crash.
@Model public final class MemoRecord {
    public enum Stage: String, Sendable {
        case recorded, transcribed, drafted, reviewed
    }

    public enum Problem: String, Sendable {
        /// The speech model isn't on this phone yet.
        case waitingForSpeechModel
        case nothingHeard
        /// The page doesn't open, for example because it needs an account.
        case cannotOpen
        /// Neither said nor written, but a video shows it. Our server can look at its pictures if the person agrees.
        case needsPictures
        // For all of these, the words can be sent to our server if the person agrees.
        /// This phone can't run Apple Intelligence.
        case cannotWrite
        case appleIntelligenceOff
        /// Apple Intelligence is on, but its model isn't on this phone yet.
        case waitingForWriter
        /// The model works, but not with these words.
        case writingFailed
    }

    @Attribute(.unique) public private(set) var id: UUID
    public private(set) var createdAt: Date
    public internal(set) var duration: TimeInterval
    private var stageName: String
    private var problemName: String?
    private var transcriptData: Data?
    private var draftData: Data?
    public internal(set) var recipeID: UUID?

    init(id: UUID, duration: TimeInterval) {
        self.id = id
        self.duration = duration
        createdAt = .now
        stageName = Stage.recorded.rawValue
    }

    /// Whether there is something to play. Pages, photos and silent videos have no sound.
    public var hasSound: Bool { duration > 0 }

    public internal(set) var stage: Stage {
        get { Stage(rawValue: stageName) ?? .recorded }
        set { stageName = newValue.rawValue }
    }

    public internal(set) var problem: Problem? {
        get { problemName.flatMap(Problem.init) }
        set { problemName = newValue?.rawValue }
    }

    public internal(set) var transcript: Transcript? {
        get { transcriptData.flatMap { JSON.decode(Transcript.self, from: $0) } }
        set { transcriptData = newValue.map { JSON.encode($0) } }
    }

    public internal(set) var draft: RecipeDraft? {
        get { draftData.flatMap { JSON.decode(RecipeDraft.self, from: $0) } }
        set { draftData = newValue.map { JSON.encode($0) } }
    }
}

/// A change waiting to be sent. Saved in the same transaction as the change itself.
@Model final class OutboxRecord {
    @Attribute(.unique) var id: UUID
    var order: Int
    /// The recipe, meal or entry it changes.
    var recordID: UUID
    var isRecipe: Bool
    var payload: Data
    /// The server's reason for refusing it for good. It stays here, and the rest of the queue carries on.
    var refusal: String?

    init(id: UUID, order: Int, recordID: UUID, isRecipe: Bool, payload: Data) {
        self.id = id
        self.order = order
        self.recordID = recordID
        self.isRecipe = isRecipe
        self.payload = payload
    }
}

/// How far this phone has read. There is only ever one.
@Model final class SyncRecord {
    var cursor: Int
    var epoch: String?
    var schema: Int

    init() {
        cursor = 0
        schema = SyncSchema.current
    }
}

enum JSON {
    static func encode(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        do {
            return try encoder.encode(value)
        } catch {
            // Only plain text, numbers and IDs are ever encoded, so this can't fail for data a person entered.
            preconditionFailure("Could not encode \(type(of: value)): \(error)")
        }
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) -> Value? {
        try? JSONDecoder().decode(type, from: data)
    }
}
