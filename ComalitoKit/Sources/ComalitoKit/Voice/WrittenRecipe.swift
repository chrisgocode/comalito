import Foundation

/// What a language model wrote, before anything has been checked.
public struct WrittenRecipe: Hashable, Sendable {
    public struct Ingredient: Hashable, Sendable {
        public var quantity: String
        public var unit: String
        public var name: String
        public var preparation: String

        public init(quantity: String = "", unit: String = "", name: String, preparation: String = "") {
            self.quantity = quantity
            self.unit = unit
            self.name = name
            self.preparation = preparation
        }
    }

    public struct Step: Hashable, Sendable {
        public var text: String
        public var minutes: Int

        public init(text: String, minutes: Int = 0) {
            self.text = text
            self.minutes = minutes
        }
    }

    public var title: String
    public var from: String
    public var servings: Int
    public var ingredients: [Ingredient]
    public var steps: [Step]
    public var notes: String

    public init(
        title: String = "",
        from: String = "",
        servings: Int = 0,
        ingredients: [Ingredient] = [],
        steps: [Step] = [],
        notes: String = ""
    ) {
        self.title = title
        self.from = from
        self.servings = servings
        self.ingredients = ingredients
        self.steps = steps
        self.notes = notes
    }

    /// Adds the next part of a long recording.
    mutating func append(_ next: WrittenRecipe) {
        if title.isEmpty { title = next.title }
        if from.isEmpty { from = next.from }
        if servings == 0 { servings = next.servings }
        ingredients += next.ingredients
        steps += next.steps
        notes = [notes, next.notes].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
