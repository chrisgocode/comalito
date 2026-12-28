import Foundation

/// One line that differs between two versions of a recipe.
public struct RecipeChange: Codable, Hashable, Identifiable, Sendable {
    /// The ingredient or step it is about.
    public var id: UUID
    public var isStep: Bool
    /// What it is about, such as "garlic cloves". A shared unit moves here: 3 → 3½ "cups chicken broth".
    public var name: String
    /// Nothing when it was added.
    public var old: String?
    /// Nothing when it was removed.
    public var new: String?

    public init(id: UUID, isStep: Bool = false, name: String, old: String?, new: String?) {
        self.id = id
        self.isStep = isStep
        self.name = name
        self.old = old
        self.new = new
    }

    /// Changes to ingredients and steps, in the order of the newer recipe, removals last.
    /// Lines are matched by ID, so reordering alone is not a change.
    public static func between(_ old: RecipeContent, _ new: RecipeContent) -> [RecipeChange] {
        ingredients(old.ingredients, new.ingredients) + steps(old.steps, new.steps)
    }

    private static func ingredients(_ old: [Ingredient], _ new: [Ingredient]) -> [RecipeChange] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(new.map(\.id))
        return new.compactMap { item in
            guard let was = before[item.id] else {
                let (number, name) = split(item)
                return RecipeChange(id: item.id, name: name, old: nil, new: number)
            }
            if Amount.display(was.amount) != Amount.display(item.amount) {
                return amountChange(from: was, to: item)
            }
            guard was.name != item.name else { return nil }
            return RecipeChange(id: item.id, name: "", old: was.name, new: item.name)
        }
            + old.filter { !kept.contains($0.id) }.map { item in
                let (number, name) = split(item)
                return RecipeChange(id: item.id, name: name, old: number, new: nil)
            }
    }

    private static func amountChange(from was: Ingredient, to item: Ingredient) -> RecipeChange {
        if let old = Amount(was.amount), let new = Amount(item.amount), Words.stem(old.unit) == Words.stem(new.unit) {
            return RecipeChange(id: item.id, name: split(item).name, old: old.number, new: new.number)
        }
        return RecipeChange(
            id: item.id,
            name: item.name,
            old: was.amount.isEmpty ? nil : Amount.display(was.amount),
            new: item.amount.isEmpty ? nil : Amount.display(item.amount)
        )
    }

    /// Splits "3½ cups" "chicken broth" into "3½" and "cups chicken broth".
    private static func split(_ item: Ingredient) -> (number: String, name: String) {
        guard let amount = Amount(item.amount) else {
            return (item.amount.isEmpty ? item.name : item.amount, item.name)
        }
        let unit = amount.text.dropFirst(amount.number.count).trimmingCharacters(in: .whitespaces)
        return (amount.number, unit.isEmpty ? item.name : "\(unit) \(item.name)")
    }

    private static func steps(_ old: [Step], _ new: [Step]) -> [RecipeChange] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(new.map(\.id))
        return new.compactMap { item in
            let was = before[item.id]
            guard was?.text != item.text else { return nil }
            return RecipeChange(id: item.id, isStep: true, name: "", old: was?.text, new: item.text)
        }
            + old.filter { !kept.contains($0.id) }.map {
                RecipeChange(id: $0.id, isStep: true, name: "", old: $0.text, new: nil)
            }
    }
}

/// A change with when and why, as listed under "Changes".
public struct DatedChange: Hashable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable {
        var version: UUID
        var line: UUID
    }

    public var versionID: UUID
    public var change: RecipeChange
    public var reason: String?
    public var date: Date
    /// Who changed it. Only for recipes that several people at home change.
    public var author: Author?

    public enum Author: Hashable, Sendable {
        case me
        case person(String)
        /// Their account is deleted.
        case someoneWhoLeft
    }

    public var id: ID { ID(version: versionID, line: change.id) }

    public init(versionID: UUID, change: RecipeChange, reason: String?, date: Date, author: Author? = nil) {
        self.versionID = versionID
        self.change = change
        self.reason = reason
        self.date = date
        self.author = author
    }
}
