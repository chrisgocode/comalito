import Foundation
import SwiftData

/// Groceries and planned meals.
extension Library {
    // MARK: - Groceries

    /// Puts things on the list. Something that was moved to another aisle before goes there again.
    public func addGroceries(_ items: [Grocery]) throws {
        let known = Dictionary(
            fetch(FetchDescriptor<GroceryRecord>(sortBy: [SortDescriptor(\.updatedAt)])).map {
                ($0.item.food.id, $0.aisle)
            },
            uniquingKeysWith: { _, latest in latest }
        )
        let now = Date.now
        for (index, item) in items.enumerated() {
            var item = item
            item.name = item.name.trimmed(to: 300)
            item.amount = item.amount.trimmed(to: 60)
            guard !item.name.isEmpty, grocery(item.id) == nil else { continue }
            if let aisle = known[item.food.id] { item.aisle = aisle }
            // A little apart, so they keep their order.
            let record = GroceryRecord(item, addedAt: now.addingTimeInterval(Double(index) / 1000))
            context.insert(record)
            record.isShared = household != nil
            record.addedBy = me
            record.checkedAt = record.addedAt
            touch(record)
        }
        try commit()
    }

    /// Everything a recipe needs, for `servings` people.
    public func groceries(for recipe: RecipeRecord, servings: Int? = nil, planID: UUID? = nil) -> [Grocery] {
        let content = recipe.content
        let factor = Double(servings ?? content.servings ?? 1) / Double(content.servings ?? 1)
        return content.ingredients.map { line in
            var item = Grocery(line, scaledBy: factor)
            item.recipeID = recipe.id
            item.recipeTitle = recipe.title
            item.planID = planID
            return item
        }
    }

    public func checkGroceries(_ ids: [UUID], _ isChecked: Bool) throws {
        for record in editable(ids) where record.isChecked != isChecked {
            record.isChecked = isChecked
            record.checkedBy = me
            record.amountBefore = nil
            record.checkedAt = max(.now, (record.checkedAt ?? record.updatedAt).addingTimeInterval(0.001))
            queue(save: record)
        }
        try commit()
    }

    /// Undoes putting different things on one line, for things that only sound alike. `false` puts them together again.
    public func keepApart(_ ids: [UUID], _ isApart: Bool = true) throws {
        try changeGroceries(ids) {
            $0.isApart = isApart
            // An older app would lose it.
            $0.schema = max($0.schema, 3)
        }
    }

    public func moveGroceries(_ ids: [UUID], to aisle: Aisle) throws {
        try changeGroceries(ids) { $0.aisle = aisle }
    }

    /// Rewrites one line. Several things that were added up become one, with the new amount.
    public func rewriteGroceries(_ ids: [UUID], as text: Grocery) throws {
        guard let first = ids.first, let name = text.name.trimmed(to: 300).nonEmpty else { return }
        for id in ids.dropFirst() { delete(grocery(id)) }
        try changeGroceries([first]) {
            if Aisle.of($0.name) != Aisle.of(name) { $0.aisle = text.aisle }
            $0.name = name
            $0.amount = text.amount.trimmed(to: 60)
            $0.amountBefore = nil
        }
    }

    public func removeGroceries(_ ids: [UUID]) throws {
        for id in ids { delete(grocery(id)) }
        try commit()
    }

    private func grocery(_ id: UUID) -> GroceryRecord? {
        first(FetchDescriptor<GroceryRecord>(predicate: #Predicate { $0.id == id }))
    }

    private func changeGroceries(_ ids: [UUID], _ change: (GroceryRecord) -> Void) throws {
        for record in editable(ids) {
            change(record)
            touch(record)
        }
        try commit()
    }

    private func editable(_ ids: [UUID]) -> [GroceryRecord] {
        ids.compactMap(grocery).filter { $0.schema <= SyncSchema.current && $0.deletedAt == nil }
    }

    // MARK: - Planned meals

    @discardableResult
    public func plan(recipe: RecipeRecord, on day: Day, servings: Int? = nil) throws -> UUID {
        try plan(title: recipe.title, recipeID: recipe.id, on: day, servings: servings)
    }

    /// Something without a recipe: "Leftovers", "Pizza at Ana's".
    @discardableResult
    public func plan(title: String, on day: Day) throws -> UUID {
        try plan(title: title, recipeID: nil, on: day, servings: nil)
    }

    private func plan(title: String, recipeID: UUID?, on day: Day, servings: Int?) throws -> UUID {
        let record = PlanRecord(id: UUID(), day: day, title: title.trimmed(to: 200).nonEmpty ?? "Meal")
        record.recipeID = recipeID
        record.servings = servings ?? (recipeID == nil ? nil : household?.tableSize)
        record.isShared = household != nil
        context.insert(record)
        touch(record)
        try commit()
        return record.id
    }

    public func movePlan(_ id: UUID, to day: Day) throws { try changePlans([id]) { $0.day = day } }

    public func markPlansShopped(_ ids: [UUID]) throws { try changePlans(ids) { $0.hasGroceries = true } }

    /// Who is going to cook it. Nobody yet is fine too.
    public func setCook(_ id: UUID, _ person: UUID?) throws {
        try changePlans([id]) {
            $0.cookID = person
            // An older app would lose it.
            $0.schema = max($0.schema, 3)
        }
    }

    /// The others see in the week that it is done, and by whom.
    func markCooked(_ meal: MealRecord) {
        let day = Day(meal.cookedAt).text
        guard household != nil else { return }
        for record in fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.dayText == day && $0.isShared }))
        where record.deletedAt == nil && record.cookedByID == nil && record.schema <= SyncSchema.current
            && (record.recipeID == nil ? record.title == meal.title : record.recipeID == meal.recipeID)
        {
            record.cookedByID = me
            record.schema = max(record.schema, 3)
            touch(record)
        }
    }

    /// The meal is gone, so the week doesn't say it was cooked.
    func unmarkCooked(_ meal: MealRecord) {
        let day = Day(meal.cookedAt).text
        for record in fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.dayText == day && $0.isShared }))
        where record.deletedAt == nil && record.cookedByID != nil && record.cookedByID == me
            && record.schema <= SyncSchema.current && record.recipeID == meal.recipeID
        {
            record.cookedByID = nil
            touch(record)
        }
    }

    /// What was put on the list for it stays there: it may be half bought.
    public func removePlan(_ id: UUID) throws {
        delete(plan(id))
        try commit()
    }

    public func plan(_ id: UUID) -> PlanRecord? {
        first(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.id == id }))
    }

    private func changePlans(_ ids: [UUID], _ change: (PlanRecord) -> Void) throws {
        for record in ids.compactMap(plan) where record.schema <= SyncSchema.current && record.deletedAt == nil {
            change(record)
            touch(record)
        }
        try commit()
    }

    // MARK: - Sending

    private func touch(_ record: GroceryRecord) {
        // Always later than what it replaces, even if the clock was set back.
        record.updatedAt = max(.now, record.updatedAt.addingTimeInterval(0.001))
        record.changedBy = me
        queue(save: record)
    }

    private func touch(_ record: PlanRecord) {
        record.updatedAt = max(.now, record.updatedAt.addingTimeInterval(0.001))
        queue(save: record)
    }

    private func queue(save record: GroceryRecord) {
        let content = Wire.GroceryContent(
            name: record.name,
            amount: record.amount,
            aisle: record.aisle,
            checked: record.isChecked,
            recipeId: record.recipeID,
            recipeTitle: record.recipeTitle,
            planId: record.planID,
            addedAt: record.addedAt.milliseconds,
            checkedAt: record.checkedAt?.milliseconds,
            apart: record.isApart ? true : nil
        )
        queue(.grocery, record.id, record.schema, content, record.updatedAt)
    }

    private func queue(save record: PlanRecord) {
        let content = Wire.PlanContent(
            day: record.day,
            recipeId: record.recipeID,
            title: record.title,
            servings: record.servings,
            groceriesAdded: record.hasGroceries,
            cookId: record.cookID,
            cookedBy: record.cookedByID
        )
        queue(.plan, record.id, record.schema, content, record.updatedAt)
    }

    private func queue(
        _ type: Wire.EntryType,
        _ recordID: UUID,
        _ schema: Int,
        _ content: some Encodable,
        _ updatedAt: Date
    ) {
        let change = Wire.SaveEntry(
            type: "\(type.rawValue).save",
            id: UUID(),
            entryId: recordID,
            schema: schema,
            content: content,
            updatedAt: updatedAt.milliseconds
        )
        queue(change, id: change.id, recordID: recordID, isRecipe: false)
    }

    private func delete(_ record: GroceryRecord?) {
        guard let record, record.deletedAt == nil else { return }
        record.deletedAt = .now
        queueDeletion(of: record.id)
    }

    private func delete(_ record: PlanRecord?) {
        guard let record, record.deletedAt == nil else { return }
        record.deletedAt = .now
        queueDeletion(of: record.id)
    }

    private func queueDeletion(of recordID: UUID) {
        let change = Wire.DeleteEntry(id: UUID(), entryId: recordID)
        queue(change, id: change.id, recordID: recordID, isRecipe: false)
    }

    func queueKitchen() {
        for record in groceryRecords { queue(save: record) }
        for record in planRecords { queue(save: record) }
    }

    private var groceryRecords: [GroceryRecord] {
        fetch(FetchDescriptor<GroceryRecord>(predicate: #Predicate { $0.deletedAt == nil }))
            .filter { $0.schema <= SyncSchema.current }
    }

    private var planRecords: [PlanRecord] {
        fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.deletedAt == nil }))
            .filter { $0.schema <= SyncSchema.current }
    }

    // MARK: - Receiving

    /// `isShared` says which list it came from: the household's, or this person's own.
    func apply(_ item: Wire.Entry, isShared: Bool) {
        let updatedAt = Date(milliseconds: item.updatedAt)
        let deletedAt = item.deletedAt.map { Date(milliseconds: $0) }
        /// A later change made here is still on its way.
        func isOlder(than mine: Date, _ theirs: Date? = nil) -> Bool {
            isWaitingToSend(item.id) && deletedAt == nil
                && mine.milliseconds > (theirs?.milliseconds ?? item.updatedAt)
        }
        switch item.content {
        case .grocery(let content):
            let existing = grocery(item.id)
            let grocery = Grocery(id: item.id, name: content.name)
            let record = existing ?? GroceryRecord(grocery, addedAt: Date(milliseconds: content.addedAt))
            if existing == nil { context.insert(record) }
            record.isShared = isShared
            record.deletedAt = deletedAt
            // The text and the tick each keep the later change, the same way the server puts them together.
            let checkedAt = Date(milliseconds: content.checkedAt ?? item.updatedAt)
            if existing == nil || !isOlder(than: record.checkedAt ?? record.updatedAt, checkedAt) {
                record.isChecked = content.checked
                record.checkedAt = checkedAt
                record.checkedBy = content.checkedBy
                if content.checked { record.amountBefore = nil }
            }
            guard existing == nil || !isOlder(than: record.updatedAt) else { return }
            if existing != nil, isShared, !content.checked, content.changedBy != me, record.amount != content.amount {
                record.amountBefore = record.amount
            }
            record.name = content.name
            record.amount = content.amount
            record.aisle = content.aisle
            record.recipeID = content.recipeId
            record.recipeTitle = content.recipeTitle
            record.planID = content.planId
            record.isApart = content.apart == true
            record.addedBy = content.addedBy
            record.changedBy = content.changedBy
            record.schema = item.schema
            record.updatedAt = updatedAt
        case .plan(let content):
            let existing = plan(item.id)
            if let existing, isOlder(than: existing.updatedAt) { return }
            let record = existing ?? PlanRecord(id: item.id, day: content.day, title: content.title)
            if existing == nil { context.insert(record) }
            record.day = content.day
            record.recipeID = content.recipeId
            record.title = content.title
            record.servings = content.servings
            record.hasGroceries = content.groceriesAdded
            record.cookID = content.cookId
            record.cookedByID = content.cookedBy
            record.isShared = isShared
            record.schema = item.schema
            record.updatedAt = updatedAt
            record.deletedAt = deletedAt
        case .erased:
            grocery(item.id)?.deletedAt = deletedAt ?? .now
            plan(item.id)?.deletedAt = deletedAt ?? .now
        }
    }

    // MARK: - Moving and erasing

    func absorbKitchen(of other: Library) {
        for old in other.groceryRecords where grocery(old.id) == nil {
            let copy = GroceryRecord(old.item, addedAt: old.addedAt)
            copy.schema = old.schema
            copy.checkedAt = old.checkedAt
            context.insert(copy)
            touch(copy)
        }
        for old in other.planRecords where plan(old.id) == nil {
            let copy = PlanRecord(id: old.id, day: old.day, title: old.title)
            copy.recipeID = old.recipeID
            copy.servings = old.servings
            copy.hasGroceries = old.hasGroceries
            context.insert(copy)
            touch(copy)
        }
    }

    func eraseOldEntries(before cutoff: Date) {
        for old in fetch(FetchDescriptor<GroceryRecord>(predicate: #Predicate { $0.deletedAt != nil }))
        where (old.deletedAt ?? .now) < cutoff { context.delete(old) }
        for old in fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.deletedAt != nil }))
        where (old.deletedAt ?? .now) < cutoff { context.delete(old) }
    }
}
