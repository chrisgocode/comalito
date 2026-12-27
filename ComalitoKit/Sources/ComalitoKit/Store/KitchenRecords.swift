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
        schema = SyncSchema.first
        updatedAt = .distantPast
    }

    var aisle: Aisle {
        get { Aisle(rawValue: aisleName) ?? .other }
        set { aisleName = newValue.rawValue }
    }

    public var item: Grocery {
        Grocery(
            id: id,
            name: name,
            amount: amount,
            aisle: aisle,
            isChecked: isChecked,
            recipeID: recipeID,
            recipeTitle: recipeTitle,
            planID: planID
        )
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
