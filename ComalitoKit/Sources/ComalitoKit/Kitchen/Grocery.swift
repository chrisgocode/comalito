import Foundation

/// Something to buy, for one recipe or on its own.
public struct Grocery: Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var amount: String
    public var aisle: Aisle
    public var isChecked: Bool
    /// The recipe it is for.
    public var recipeID: UUID?
    public var recipeTitle: String?
    public var planID: UUID?

    public init(
        id: UUID = UUID(),
        name: String,
        amount: String = "",
        aisle: Aisle? = nil,
        isChecked: Bool = false,
        recipeID: UUID? = nil,
        recipeTitle: String? = nil,
        planID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.aisle = aisle ?? .of(name, unit: Amount(amount)?.unit ?? "")
        self.isChecked = isChecked
        self.recipeID = recipeID
        self.recipeTitle = recipeTitle
        self.planID = planID
    }

    /// From a recipe's line: what to buy, without how to cut it. `factor` is for more or fewer people.
    public init(_ ingredient: Ingredient, scaledBy factor: Double = 1) {
        var amount = Amount.display(ingredient.amount, scaledBy: factor)
        // "Some" is no help in a shop.
        if Amount(amount) == nil { amount = "" }
        var name = Self.toBuy(ingredient.name)
        // "2 garlic cloves" is "2 cloves" of "garlic", so it adds up with "3 cloves garlic".
        if var number = Amount(amount), number.unit.isEmpty {
            var words = name.split(separator: " ").map(String.init)
            if words.count > 1, let last = words.last, ["clove", "stalk", "sprig"].contains(Words.stem(last)) {
                words.removeLast()
                name = words.joined(separator: " ")
                number.unit = last.lowercased()
                amount = number.text
            } else if words.count > 2, Words.stem(words[0]) == "diente", words[1] == "de" {
                number.unit = words[0].lowercased()
                name = words.dropFirst(2).joined(separator: " ")
                amount = number.text
            }
        }
        self.init(name: name, amount: amount)
    }

    /// From what someone types: "2 lb chicken" or just "napkins".
    public init(typed text: String) {
        let line = Ingredient(line: text)
        self.init(name: line.name, amount: line.amount)
    }

    /// Several at once: "milk, eggs, 2 lb chicken".
    public static func typed(_ text: String) -> [Grocery] {
        text.split(separator: /,\s+|\n/).map { Grocery(typed: String($0)) }.filter { !$0.name.isEmpty }
    }

    /// Nearly every kitchen has these, so they aren't added unless asked for.
    public var isStaple: Bool { Self.staples.contains(key) }

    /// The same for the same food, however it is written: "onions", "large onion".
    var key: String {
        var words = Words.stems(in: name).filter { !Self.unimportant.contains($0) }
        // Nobody buys a white one and a yellow one. Red and green onions are something else.
        if words.contains(where: ["onion", "cebolla"].contains) {
            words.removeAll { ["white", "yellow", "brown", "blanca", "amarilla"].contains($0) }
        }
        return words.isEmpty ? Words.key(name) : words.joined(separator: " ")
    }

    private static let staples: Set<String> = [
        "salt", "pepper", "black pepper", "salt and pepper", "salt pepper", "water", "sea salt", "kosher salt", "ice",
        "oil", "olive oil", "vegetable oil", "sal", "pimienta", "pimienta negra", "sal y pimienta", "agua", "hielo",
        "aceite", "aceite de oliva", "aceite vegetal",
    ]
    private static let unimportant: Set<String> = [
        "fresh", "large", "medium", "small", "big", "ripe", "of", "whole", "fresco", "fresca", "grande", "mediano",
        "mediana", "chico", "chica", "maduro", "madura",
    ]
    private static let cuts: Set<String> = [
        "finely", "roughly", "coarsely", "freshly", "thinly", "thickly", "lightly", "chopped", "minced", "diced",
        "sliced", "grated", "peeled", "melted", "softened", "toasted", "packed", "heaped", "squeezed", "beaten",
        "cubed", "finamente", "picado", "picada", "picados", "picadas", "rallado", "rallada", "pelado", "pelada",
        "pelados", "peladas", "cortado", "cortada", "derretida", "troceado", "troceada", "exprimido", "and", "y",
    ]

    private static func toBuy(_ name: String) -> String {
        let text = name.replacing(/\s*\([^)]*\)/, with: "")
            .replacing(
                /\s+(?:for (?:garnish|serving|frying|dusting|greasing)|to (?:taste|serve|garnish)|al gusto|para (?:servir|decorar|adornar|freír)|plus more\b.*|en (?:cubos|rodajas|trozos|tiras)|cut into\b.*)$/
                    .ignoresCase(),
                with: ""
            )
        // What comes after a comma says how to prepare it.
        var words = (text.split(separator: ",").first.map(String.init) ?? text)
            .split(separator: " ").map(String.init)
        let isCut = { (word: String) in cuts.contains(Words.key(word)) }
        while words.count > 1, let first = words.first, isCut(first) { words.removeFirst() }
        while words.count > 1, let last = words.last, isCut(last) { words.removeLast() }
        return words.isEmpty ? name : words.joined(separator: " ")
    }
}

/// One line on the list. The same food for several recipes is one line, with the amounts added up.
public struct GroceryLine: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var amount: String
    public var aisle: Aisle
    public var isChecked: Bool
    public var items: [Grocery]

    /// The recipes it is for, without repeats.
    public var recipes: [String] {
        var seen: Set<String> = []
        return items.compactMap(\.recipeTitle).filter { seen.insert($0).inserted }
    }

    /// In the order things were added.
    public static func lines(_ groceries: [Grocery]) -> [GroceryLine] {
        var order: [String] = []
        var groups: [String: [Grocery]] = [:]
        for item in groceries {
            // Something bought already isn't part of what is needed now.
            let id = "\(item.key)|\(item.isChecked)"
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(item)
        }
        return order.compactMap { id in
            guard let items = groups[id], let first = items.first else { return nil }
            // The shortest is the plainest: "onion" rather than "large white onion".
            let name = items.map(\.name).min { $0.count < $1.count } ?? first.name
            return GroceryLine(
                id: id,
                name: name,
                amount: Amount.total(items.map(\.amount)),
                aisle: items.last?.aisle ?? first.aisle,
                isChecked: first.isChecked,
                items: items
            )
        }
    }
}

extension Amount {
    /// Units that measure the same thing, with how much of the smallest each is.
    private static let families: [[(unit: String, size: Double)]] = [
        [("tsp", 1), ("tbsp", 3), ("cup", 48)],
        [("cucharadita", 1), ("cucharada", 3), ("taza", 48)],
        [("g", 1), ("kg", 1000)],
        [("ml", 1), ("l", 1000)],
        [("oz", 1), ("lb", 16)],
    ]
    private static let sameUnits = [
        "teaspoon": "tsp", "tablespoon": "tbsp", "tbs": "tbsp", "gram": "g", "gramo": "g", "gr": "g", "kilo": "kg",
        "kilogram": "kg", "kilogramo": "kg", "ounce": "oz", "pound": "lb", "liter": "l", "litre": "l", "litro": "l",
        "milliliter": "ml", "mililitro": "ml", "cda": "cucharada", "cdita": "cucharadita",
    ]

    private static func plain(_ unit: String) -> String {
        let stem = Words.stem(unit)
        return sameUnits[stem] ?? stem
    }

    /// "1 cup" and "4 tbsp" are "1¼ cups". What can't be added is listed: "2 cups + 1 can".
    static func total(_ amounts: [String]) -> String {
        var sums: [(family: Int?, amount: Amount)] = []
        for amount in amounts.compactMap({ Amount($0) }) {
            let unit = plain(amount.unit)
            let family = families.firstIndex { $0.contains { $0.unit == unit } }
            let size = family.flatMap { families[$0].first { $0.unit == unit }?.size } ?? 1
            let small = amount.scaled(by: size)
            let match = sums.firstIndex { sum in
                family == nil ? sum.family == nil && plain(sum.amount.unit) == unit : sum.family == family
            }
            guard let match else {
                sums.append((family, small))
                continue
            }
            let sum = sums[match].amount
            let high = sum.high == nil && small.high == nil ? nil : (sum.high ?? sum.low) + (small.high ?? small.low)
            sums[match].amount = Amount(low: sum.low + small.low, high: high, unit: sum.unit)
        }
        return sums.map { family, sum in
            guard let family else { return sum.text }
            // The largest unit that still gives a number people measure or weigh: not "1.06 lb".
            let sizes = families[family]
            let fits =
                sizes.last { _, size in
                    let count = sum.low / size
                    return size == 48
                        ? count >= 0.25 : size == 3 ? count >= 1 : count >= 1 && (count * 4) == (count * 4).rounded()
                } ?? sizes[0]
            return Amount(low: sum.low / fits.size, high: sum.high.map { $0 / fits.size }, unit: fits.unit).text
        }
        .joined(separator: " + ")
    }
}
