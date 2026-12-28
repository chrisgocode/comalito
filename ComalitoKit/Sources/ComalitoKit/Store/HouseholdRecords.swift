import Foundation
import SwiftData

/// The household this person is in. There is never more than one.
@Model public final class HouseholdRecord {
    @Attribute(.unique) public private(set) var id: UUID
    public internal(set) var name: String
    /// How many people eat, phones or not.
    public internal(set) var tableSize: Int?
    /// The only one who can remove people.
    public internal(set) var startedByID: UUID
    /// How far this phone has read what the household shares.
    var cursor = 0
    /// Everything is new to somebody who just joined, so nothing is marked as new before this.
    var hasReadAll = false
    /// Recipes saved on this phone go into the cookbook.
    public internal(set) var takesNewRecipes = false

    init(id: UUID, name: String, startedByID: UUID) {
        self.id = id
        self.name = name
        self.startedByID = startedByID
    }
}

/// Somebody at home, or somebody who was.
@Model public final class PersonRecord {
    @Attribute(.unique) public private(set) var id: UUID
    /// What they are called at home. Nothing once their account is deleted.
    public internal(set) var name: String?
    public internal(set) var showsPlates: Bool
    public internal(set) var joinedAt: Date
    public internal(set) var leftAt: Date?

    init(id: UUID, joinedAt: Date) {
        self.id = id
        self.joinedAt = joinedAt
        showsPlates = true
    }
}

/// What somebody else at home made from the cookbook. The server never sends stars or notes.
@Model public final class PlateRecord {
    @Attribute(.unique) public private(set) var id: UUID
    public internal(set) var userID: UUID
    public internal(set) var recipeID: UUID
    public internal(set) var photoID: UUID?
    private var cropData: Data?
    public internal(set) var title: String
    public internal(set) var cookedAt: Date
    private var rimName = Rim.steel.rawValue

    init(id: UUID, userID: UUID, recipeID: UUID, title: String, cookedAt: Date) {
        self.id = id
        self.userID = userID
        self.recipeID = recipeID
        self.title = title
        self.cookedAt = cookedAt
    }

    public internal(set) var crop: PhotoCrop? {
        get { cropData.flatMap { JSON.decode(PhotoCrop.self, from: $0) } }
        set { cropData = newValue.map { JSON.encode($0) } }
    }

    /// The colour of the recipe's plates.
    public internal(set) var rim: Rim {
        get { Rim(rawValue: rimName) ?? .steel }
        set { rimName = newValue.rawValue }
    }
}
