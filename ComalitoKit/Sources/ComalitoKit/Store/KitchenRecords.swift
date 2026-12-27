import Foundation
import SwiftData

/// Something to buy. Change it only through `Library`.
@Model public final class GroceryRecord {
    @Attribute(.unique) public private(set) var id: UUID
    var name: String
    var amount: String
    private var aisleName: String
    public internal(set) var isChecked: Bool
    public internal(set) var recipeID: UUID?
    var recipeTitle: String?
    var planID: UUID?
    public private(set) var addedAt: Date
    var schema: Int
    var updatedAt: Date
    public internal(set) var deletedAt: Date?
    /// Someone said it belongs on its own line.
    var isApart = false
    /// The household's, not only this person's.
    public internal(set) var isShared = false
    /// When it was last ticked or unticked. Its own clock, so a tick and a new amount can't undo each other.
    var checkedAt: Date?
    var addedBy: UUID?
    var changedBy: UUID?
    var checkedBy: UUID?
    /// What it said before somebody else at home changed the amount.
    var amountBefore: String?

    init(_ item: Grocery, addedAt: Date = .now) {
        id = item.id
        name = item.name
        amount = item.amount
        aisleName = item.aisle.rawValue
        isChecked = item.isChecked
        recipeID = item.recipeID
        recipeTitle = item.recipeTitle
        planID = item.planID
        self.addedAt = addedAt
        isApart = item.isApart
        schema = SyncSchema.first
        updatedAt = .distantPast
    }

    var aisle: Aisle {
        get { Aisle(rawValue: aisleName) ?? .other }
        set { aisleName = newValue.rawValue }
    }

    public var item: Grocery {
        var item = Grocery(
            id: id,
            name: name,
            amount: amount,
            aisle: aisle,
            isChecked: isChecked,
            recipeID: recipeID,
            recipeTitle: recipeTitle,
            planID: planID
        )
        item.isApart = isApart
        if isShared {
            item.home = .init(
                addedBy: addedBy,
                changedBy: changedBy,
                checkedBy: checkedBy,
                checkedAt: checkedAt,
                amountBefore: amountBefore
            )
        }
        return item
    }
}

/// A dish for one day. Change it only through `Library`.
@Model public final class PlanRecord {
    @Attribute(.unique) public private(set) var id: UUID
    /// `Day.text`, so that days sort and compare in queries.
    public private(set) var dayText: String
    /// Nothing for something without a recipe, such as leftovers.
    public internal(set) var recipeID: UUID?
    public internal(set) var title: String
    /// Nothing for as many as the recipe says.
    public internal(set) var servings: Int?
    /// Its ingredients were put on the list, and may have been bought and cleared since.
    public internal(set) var hasGroceries: Bool
    var schema: Int
    var updatedAt: Date
    public internal(set) var deletedAt: Date?
    /// The household's, not only this person's.
    public internal(set) var isShared = false
    /// Who is going to cook it, and who did.
    public internal(set) var cookID: UUID?
    public internal(set) var cookedByID: UUID?

    init(id: UUID, day: Day, title: String) {
        self.id = id
        dayText = day.text
        self.title = title
        hasGroceries = false
        schema = SyncSchema.first
        updatedAt = .distantPast
    }

    public internal(set) var day: Day {
        get { Day(text: dayText) }
        set { dayText = newValue.text }
    }
}
