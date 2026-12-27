import Foundation

/// Everything a cook can edit in a recipe. A saved version is one of these, unchanged forever.
public struct RecipeContent: Codable, Hashable, Sendable {
    public var title: String
    /// Whose recipe it is, such as "Mamá". Free text, not an account.
    public var from: String?
    public var servings: Int?
    public var ingredients: [Ingredient]
    public var steps: [Step]
    public var notes: String
    public var rim: Rim
    /// The page it was saved from, for credit and to open it again.
    public var link: String?

    public init(
        title: String = "",
        from: String? = nil,
        servings: Int? = nil,
        ingredients: [Ingredient] = [],
        steps: [Step] = [],
        notes: String = "",
        rim: Rim = .steel,
        link: String? = nil
    ) {
        self.link = link
        self.title = title
        self.from = from
        self.servings = servings
        self.ingredients = ingredients
        self.steps = steps
        self.notes = notes
        self.rim = rim
    }

    /// Trims text, drops empty lines and keeps within what the server accepts, so a save never fails later.
    public func tidied() -> RecipeContent {
        var tidy = self
        tidy.title = title.trimmed(to: 200)
        tidy.from = from.map { $0.trimmed(to: 100) }.flatMap { $0.isEmpty ? nil : $0 }
        tidy.servings = servings.map { min(max($0, 1), 999) }
        tidy.ingredients = ingredients.prefix(200).compactMap { item in
            let line = Ingredient(id: item.id, amount: item.amount.trimmed(to: 60), name: item.name.trimmed(to: 300))
            return line.name.isEmpty ? nil : line
        }
        tidy.steps = steps.prefix(200).compactMap { item in
            let text = item.text.trimmed(to: 4000)
            return text.isEmpty ? nil : Step(id: item.id, text: text, minutes: item.minutes)
        }
        tidy.notes = notes.trimmed(to: 10_000)
        tidy.link = link.flatMap { $0.count > 2000 || URL(string: $0)?.host() == nil ? nil : $0 }
        return tidy
    }
}

public struct Ingredient: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// As written, such as "2 cups", "½" or "some".
    public var amount: String
    public var name: String

    public init(id: UUID = UUID(), amount: String = "", name: String = "") {
        self.id = id
        self.amount = amount
        self.name = name
    }
}

public struct Step: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    /// Offers a timer while cooking.
    public var minutes: Int?

    public init(id: UUID = UUID(), text: String = "", minutes: Int? = nil) {
        self.id = id
        self.text = text
        self.minutes = minutes
    }
}

/// The colour around an enamel plate, set by the main ingredient.
public enum Rim: String, Codable, CaseIterable, Sendable {
    case tomato, herb, bean, jamaica, steel

    /// A newer app may know more colours. This one shows them as steel.
    public init(from decoder: any Decoder) throws {
        self = Rim(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .steel
    }

    private static let words: [(Rim, Set<String>)] = [
        (
            .jamaica,
            [
                "jamaica", "hibiscus", "strawberry", "fresa", "berry", "cake", "pastel", "cookie", "galleta", "sugar",
                "azucar", "chocolate", "flan", "pie",
            ]
        ),
        (.bean, ["bean", "frijol", "beef", "res", "mole", "lentil", "lenteja", "brisket", "steak", "bistec"]),
        (
            .herb,
            [
                "tomatillo", "cilantro", "spinach", "espinaca", "kale", "nopal", "poblano", "lettuce", "lechuga",
                "pesto", "verde",
            ]
        ),
        (
            .tomato,
            ["tomato", "jitomate", "tomate", "guajillo", "ancho", "arbol", "pasilla", "chipotle", "salsa", "roja"]
        ),
    ]

    /// The title counts most, then the first ingredients, since those are usually the main ones.
    public static func suggested(title: String, ingredients: [Ingredient]) -> Rim {
        for text in [title] + ingredients.prefix(6).map(\.name) {
            let stems = Set(Words.stems(in: text))
            if let match = words.first(where: { !$0.1.isDisjoint(with: stems) }) { return match.0 }
        }
        return .steel
    }
}

extension String {
    func trimmed(to limit: Int) -> String {
        String(trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}
