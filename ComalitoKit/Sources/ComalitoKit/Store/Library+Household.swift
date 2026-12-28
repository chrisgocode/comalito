import Foundation
import SwiftData

/// The people somebody eats with, and what they share. Screens read it like everything else; whose list something goes
/// to is decided here and by the server.
extension Library {
    /// This person's own ID, when signed in.
    public var me: UUID? { accountID.flatMap(UUID.init) }

    public var household: HouseholdRecord? { first(FetchDescriptor<HouseholdRecord>()) }

    /// Who is there now, in the order they came.
    public var people: [PersonRecord] {
        fetch(FetchDescriptor<PersonRecord>(predicate: #Predicate { $0.leftAt == nil }, sortBy: [.init(\.joinedAt)]))
    }

    public func person(_ id: UUID) -> PersonRecord? {
        first(FetchDescriptor<PersonRecord>(predicate: #Predicate { $0.id == id }))
    }

    func author(of version: VersionRecord, in recipe: RecipeRecord) -> DatedChange.Author? {
        guard let author = version.authorID ?? recipe.ownerID, author != me else { return .me }
        // Someone who left keeps the name they had.
        let name = person(author).map(\.name) ?? version.authorName
        return name.map { .person($0) } ?? .someoneWhoLeft
    }

    /// What to call them on screen: their name at home, or that they left. Nothing for this person.
    public func name(of id: UUID?) -> String? {
        guard let id, id != me else { return nil }
        return person(id)?.name
    }

    // MARK: - Our cookbook

    /// Who changed a recipe since this person last opened it, and when.
    public func news(of recipe: RecipeRecord) -> (name: String, date: Date)? {
        guard recipe.isAtHome, recipe.updatedAt > recipe.openedAt, let version = version(recipe.versionID),
            version.parentID != nil, version.createdAt > recipe.openedAt,
            case .person(let name)? = author(of: version, in: recipe)
        else { return nil }
        return (name, version.createdAt)
    }

    /// Puts their own recipes in the cookbook, or takes them out.
    public func setAtHome(_ ids: [UUID], _ isAtHome: Bool) throws {
        for recipe in ids.compactMap(recipe)
        where recipe.isMine && recipe.isAtHome != isAtHome && recipe.deletedAt == nil { putAtHome(recipe, isAtHome) }
        try commit()
    }

    func putAtHome(_ recipe: RecipeRecord, _ isAtHome: Bool) {
        recipe.isAtHome = isAtHome
        let change = Wire.SetAtHome(id: UUID(), recipeId: recipe.id, home: isAtHome)
        queue(change, id: change.id, recordID: recipe.id, isRecipe: true)
    }

    /// Whether recipes saved on this phone from now on go into the cookbook too.
    public func setTakesNewRecipes(_ takes: Bool) throws {
        household?.takesNewRecipes = takes
        try context.save()
    }

    /// Someone else's recipe as one's own: to do it differently, or because it was taken out of the cookbook.
    @discardableResult
    public func keepCopy(of id: UUID) throws -> UUID? {
        guard let original = recipe(id), !original.isMine else { return nil }
        let copy = UUID()
        // Only theirs: whoever made it decides about the cookbook.
        try saveRecipe(copy, credited(original), goesHome: false)
        guard !original.isAtHome, let record = recipe(copy) else { return copy }
        replace(id, with: record)
        try commit()
        try settleHome()
        return copy
    }

    /// Which of these somebody else's recipe at home is the same as, word for word. Who it is from doesn't count,
    /// because a copy may say more about that than what it was made from.
    public func alreadyAtHome(_ recipes: [RecipeRecord]) -> Set<UUID> {
        func words(_ recipe: RecipeRecord) -> RecipeContent {
            var content = recipe.content
            content.from = nil
            return content
        }
        let theirs = fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.isAtHome && $0.ownerID != nil }))
        guard !theirs.isEmpty else { return [] }
        let shared = Set(theirs.filter { $0.deletedAt == nil }.map(words))
        return Set(recipes.filter { !$0.isAtHome && shared.contains(words($0)) }.map(\.id))
    }

    /// Says whose it was, unless it already says who it is from.
    private func credited(_ original: RecipeRecord) -> RecipeContent {
        var content = original.content
        content.from = content.from ?? name(of: original.ownerID)
        return content
    }

    /// Before an account is deleted, or its library emptied: the others' recipes stay on this phone as copies.
    func keepCopiesOfOthers() throws {
        for original in fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.ownerID != nil }))
        where original.deletedAt == nil {
            let copy = UUID()
            try saveRecipe(copy, credited(original), goesHome: false)
            if let record = recipe(copy) { replace(original.id, with: record) }
        }
        for plate in fetch(FetchDescriptor<PlateRecord>()) { erase(plate) }
        try settleHome()
    }

    /// Answers what the merge couldn't decide. Keeping theirs changes nothing, because theirs already stands.
    public func answer(_ question: RecipeMerge.Question, in id: UUID, useMine: Bool) throws {
        guard let recipe = recipe(id) else { return }
        recipe.questions.removeAll { $0.id == question.id }
        if useMine, try saveRecipe(id, recipe.content.answering(question)) != nil { return }
        try context.save()
    }

    // MARK: - Receiving

    /// Saves one page of what the household shares, and how far it reached.
    func apply(_ page: Wire.HomeReply) throws {
        guard let item = page.household else { return }
        do {
            // Left one and joined another while this phone was off.
            if let old = household, old.id != item.id { forgetHome() }
            let home =
                household ?? HouseholdRecord(id: item.id, name: item.name, startedByID: item.startedBy)
            context.insert(home)
            home.name = item.name
            home.tableSize = item.tableSize
            home.startedByID = item.startedBy
            for item in page.items {
                switch item {
                case .person(let person): apply(person)
                case .version(let version): apply(version)
                case .recipe(let recipe): apply(recipe, marksNew: home.hasReadAll)
                case .plate(let plate): apply(plate)
                case .entry(let entry): apply(entry, isShared: true)
                case .unknown: break
                }
            }
            home.cursor = page.cursor
            if !page.more { home.hasReadAll = true }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func apply(_ item: Wire.HomePerson) {
        let record = person(item.id) ?? PersonRecord(id: item.id, joinedAt: Date(milliseconds: item.joinedAt))
        context.insert(record)
        record.name = item.name
        record.showsPlates = item.showsPlates == 1
        record.joinedAt = Date(milliseconds: item.joinedAt)
        record.leftAt = item.leftAt.map { Date(milliseconds: $0) }
    }

    private func apply(_ item: Wire.HomeRecipe, marksNew: Bool) {
        let existing = recipe(item.id)
        guard item.removedAt == nil, let versionID = item.versionId, let owner = item.ownerId else {
            guard let existing else { return }
            existing.isAtHome = false
            existing.isNewAtHome = false
            guard !existing.isMine else { return }
            if let id = item.replacedBy, let copy = recipe(id) {
                copy.isNewAtHome = false
                replace(existing.id, with: copy)
            } else {
                existing.leftHomeAt = item.removedAt.map { Date(milliseconds: $0) }
            }
            return
        }
        let record =
            existing
            ?? RecipeRecord(
                id: item.id,
                content: version(versionID)?.content ?? RecipeContent(),
                versionID: versionID,
                createdAt: Date(milliseconds: item.createdAt ?? 0)
            )
        if existing == nil {
            context.insert(record)
            record.isNewAtHome = marksNew && owner != me
            // At the top of the list, where it gets noticed.
            if record.isNewAtHome { record.openedAt = .now }
        }
        // Their own arrives in their own stream as well, with everything else about it.
        record.ownerID = owner == me ? nil : owner
        if owner != me { record.deletedAt = nil }
        // Taking it out here is still on its way.
        if !isWaitingToSend(record.id) || record.isAtHome { record.isAtHome = true }
        record.leftHomeAt = nil
        record.serverVersionID = versionID
        record.updatedAt = Date(milliseconds: item.updatedAt ?? 0)
        settle(record)
    }

    private func apply(_ item: Wire.Plate) {
        let id = item.id
        let existing = first(FetchDescriptor<PlateRecord>(predicate: #Predicate { $0.id == id }))
        guard item.removedAt == nil else {
            if let existing { erase(existing) }
            return
        }
        // Their own meals are here already, with stars and notes.
        guard item.userId != me else { return }
        let record =
            existing
            ?? PlateRecord(
                id: item.id,
                userID: item.userId,
                recipeID: item.recipeId,
                title: item.title,
                cookedAt: Date(milliseconds: item.cookedAt)
            )
        if existing == nil { context.insert(record) }
        record.userID = item.userId
        record.recipeID = item.recipeId
        if record.photoID != item.photoId { erasePhoto(of: record) }
        record.photoID = item.photoId
        record.crop = item.crop
        record.title = item.title
        record.cookedAt = Date(milliseconds: item.cookedAt)
        if existing == nil, let recipe = recipe(item.recipeId) { record.rim = recipe.content.rim }
    }

    /// Whose photo it is, when it isn't this person's own.
    func plate(withPhoto id: UUID) -> PlateRecord? {
        let id: UUID? = id
        return first(FetchDescriptor<PlateRecord>(predicate: #Predicate { $0.photoID == id }))
    }

    /// What somebody doesn't show any more isn't kept here either.
    private func erase(_ plate: PlateRecord) {
        erasePhoto(of: plate)
        context.delete(plate)
    }

    private func erasePhoto(of plate: PlateRecord) {
        guard let photo = plate.photoID else { return }
        for size in PhotoSize.allCases { try? FileManager.default.removeItem(at: photoURL(photo, size)) }
    }

    // MARK: - Leaving

    /// A copy takes a recipe's place. This person's meals move over; the week and the groceries did so on the server.
    func replace(_ id: UUID, with copy: RecipeRecord) {
        guard id != copy.id else { return }
        for meal in fetch(FetchDescriptor<MealRecord>(predicate: #Predicate { $0.recipeID == id })) {
            meal.recipeID = copy.id
            meal.versionID = nil
            guard meal.deletedAt == nil, meal.schema <= SyncSchema.current else { continue }
            meal.updatedAt = max(.now, meal.updatedAt.addingTimeInterval(0.001))
            queue(save: meal)
        }
        guard let old = recipe(id), !old.isMine else { return }
        copy.openedAt = old.openedAt
        old.replacedByID = copy.id
    }

    /// Marks a change for something that isn't shared with this person any more.
    static let leftHome = "left_home"

    /// A change the server refused for good. Most are parked. Some only came too late for what is shared.
    func refused(_ change: OutboxRecord, _ code: String) {
        switch code {
        case "no_household":
            recipe(change.recordID)?.isAtHome = false
            context.delete(change)
        case "not_found" where recipe(change.recordID)?.isMine == false:
            // An edit to a recipe that left the cookbook meanwhile. `settleHome` saves it as their own.
            change.refusal = Self.leftHome
        case "not_found" where !change.isRecipe && meal(change.recordID) == nil:
            // A line on a list this person isn't on any more. They have their own copy of it.
            context.delete(change)
        default:
            change.refusal = code
        }
    }

    /// Finishes what the last pages began, once everything has arrived.
    func settleHome() throws {
        let left = Self.leftHome
        var kept: Set<UUID> = []
        for change in fetch(FetchDescriptor<OutboxRecord>(predicate: #Predicate { $0.refusal == left })) {
            let id = change.recordID
            context.delete(change)
            // Several edits in a row are one recipe by now.
            guard let edited = recipe(id), kept.insert(id).inserted else { continue }
            let target = edited.replacedByID ?? UUID()
            try saveRecipe(target, edited.content)
            if edited.replacedByID == nil, let copy = recipe(target) { replace(id, with: copy) }
        }
        for old in fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.replacedByID != nil })) {
            guard let id = old.replacedByID, recipe(id) != nil else { continue }
            forget(old)
        }
        try context.save()
    }

    /// This person isn't in the household any more. Copies of everything arrived before this.
    func leaveHome() throws {
        forgetHome()
        try context.save()
    }

    private func forgetHome() {
        for recipe in fetch(FetchDescriptor<RecipeRecord>()) where recipe.isAtHome {
            recipe.isAtHome = false
            if !recipe.isMine, !isWaitingToSend(recipe.id) { forget(recipe) }
        }
        for line in fetch(FetchDescriptor<GroceryRecord>()) where line.isShared && !isWaitingToSend(line.id) {
            context.delete(line)
        }
        for plan in fetch(FetchDescriptor<PlanRecord>()) where plan.isShared && !isWaitingToSend(plan.id) {
            context.delete(plan)
        }
        for person in fetch(FetchDescriptor<PersonRecord>()) { context.delete(person) }
        for plate in fetch(FetchDescriptor<PlateRecord>()) { erase(plate) }
        if let household { context.delete(household) }
    }

    /// Hides it now. It is erased the next time the app starts, because a screen may still be showing it.
    private func forget(_ recipe: RecipeRecord) {
        recipe.deletedAt = .distantPast
        recipe.replacedByID = nil
        recipe.isNewAtHome = false
    }
}

/// Somebody at home who is in the shop right now, going by what they tick. Nobody has to say so, and nothing knows
/// where they are.
public struct Shopping: Hashable, Sendable {
    public var person: UUID
    /// When the flame goes out unless they tick something else.
    public var until: Date

    private static let window: TimeInterval = 10 * 60
    private static let ticks = 3

    /// The one who ticked something last, if it was at least three things within ten minutes. Never `me`.
    public init?(_ groceries: [Grocery], me: UUID?, now: Date = .now) {
        let ticks = groceries.compactMap { item -> (person: UUID, at: Date)? in
            guard item.isChecked, let person = item.home?.checkedBy, let at = item.home?.checkedAt, person != me,
                at > now.addingTimeInterval(-Self.window)
            else { return nil }
            return (person, at)
        }
        let shoppers = Dictionary(grouping: ticks, by: \.person).compactMap { person, ticks -> Shopping? in
            let times = ticks.map(\.at).sorted(by: >)
            guard times.count >= Self.ticks, let last = times.first else { return nil }
            return Shopping(person: person, until: last.addingTimeInterval(Self.window))
        }
        guard let latest = shoppers.max(by: { $0.until < $1.until }) else { return nil }
        self = latest
    }

    private init(person: UUID, until: Date) {
        self.person = person
        self.until = until
    }
}
