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
    /// Kept on its own line, although it looks like something else on the list.
    public var isApart = false
    /// Who did what with it, when a household shares the list.
    public var home: Home?

    public struct Home: Hashable, Sendable {
        public var addedBy: UUID?
        public var changedBy: UUID?
        public var checkedBy: UUID?
        public var checkedAt: Date?
        /// What it said before somebody else changed the amount.
        public var amountBefore: String?
    }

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
        self.aisle = aisle ?? Self.aisle(of: name, unit: Amount(amount)?.unit ?? "")
        self.isChecked = isChecked
        self.recipeID = recipeID
        self.recipeTitle = recipeTitle
        self.planID = planID
    }

    /// A food with many names is looked for under its plainest one too.
    private static func aisle(of name: String, unit: String) -> Aisle {
        let aisle = Aisle.of(name, unit: unit)
        guard aisle == .other, let food = FoodName.of(name).food else { return aisle }
        return .of(food.name.one, unit: unit)
    }

    /// From a recipe's line: what to buy, without how to cut it. `factor` is for more or fewer people.
    public init(_ ingredient: Ingredient, scaledBy factor: Double = 1) {
        var amount = Amount.display(ingredient.amount, scaledBy: factor)
        // "Some" is no help in a shop.
        if Amount(amount) == nil { amount = "" }
        var name = Self.toBuy(ingredient.name, isCanned: KitchenUnit(Amount(amount)?.unit ?? "").key == "can")
        if var number = Amount(amount), KitchenUnit(number.unit).key.isEmpty, let (unit, rest) = Self.unit(in: name) {
            number.unit = unit
            name = rest
            amount = number.text
        }
        self.init(name: name, amount: amount)
    }

    /// "Garlic cloves" are cloves of garlic, and "small head of garlic" is a head, so they add up with other garlic.
    private static func unit(in name: String) -> (unit: String, rest: String)? {
        var words = name.split(separator: " ").map(String.init)
        guard words.count > 1 else { return nil }
        if ["clove", "stalk", "sprig"].contains(Words.stem(words[words.count - 1])) {
            let unit = words.removeLast().lowercased()
            return Words.stem(words[words.count - 1]) == "whole" ? nil : (unit, words.joined(separator: " "))
        }
        while words.count > 2, KitchenUnit.key(words[0]).isEmpty { words.removeFirst() }
        let unit = words.removeFirst().lowercased()
        guard Ingredient.units.contains(Words.stem(unit)), !KitchenUnit.key(unit).isEmpty else { return nil }
        // "1 inch piece of ginger"
        while words.count > 1, ["of", "de", "piece", "pieza", "trozo"].contains(words[0].lowercased()) {
            words.removeFirst()
        }
        return (unit, words.joined(separator: " "))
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
    public var isStaple: Bool { Self.staples.contains(food.id) }

    /// What it is, however it is written: "onions" and "large white onion" are one food.
    var food: FoodName {
        // Someone said it is something of its own.
        if isApart { return FoodName(id: "=\(Words.key(name))") }
        return Self.foods.value(for: "\(name)|\(amount)|\(aisle == .drinks)") { readFood() }
    }

    private static let foods = Remembered<FoodName>()

    private func readFood() -> FoodName {
        var food = FoodName.of(name)
        let unit = Amount.parts(amount).first.map { KitchenUnit($0.unit) }
        // "1 pepper" is a vegetable, "1 tsp pepper" is not.
        if food.id == "black pepper", unit?.key == "", let bell = Lexicon.shared.foods["bell pepper"],
            ["pepper", "peppers"].contains(Words.key(name))
        {
            food.id = bell.id
            food.food = bell
        }
        // A teaspoon of thyme comes from a jar, unless it says fresh.
        if food.food?.isHerb == true, !food.isFresh, food.id != "cilantro", unit?.system != .metric,
            case .volume(5)? = unit?.measure
        {
            food.id = "dried \(food.id)"
            food.food = Lexicon.shared.foods[food.id]
        }
        // A can of tomatoes isn't with the tomatoes.
        if food.isCanned || unit?.key == "can" || unit?.key == "jar", food.food?.isOnShelf != true, aisle != .drinks,
            [.produce, .meat, .dairy].contains(Aisle.of(name))
        {
            food = FoodName(id: "canned \(food.id)", kinds: food.kinds, isSpanish: food.isSpanish)
        }
        // Egg whites from a carton are not eggs.
        if let part = food.part, !amount.isEmpty,
            !Amount.parts(amount).allSatisfy({ Tally.wholes($0, of: part, times: food.count ?? 1) != nil })
        {
            food = FoodName(id: Words.stems(in: name).joined(separator: " "), isSpanish: food.isSpanish)
        }
        return food
    }

    private static let staples: Set<String> = [
        "salt", "black pepper", "salt pepper", "water", "ice", "olive oil", "vegetable oil",
    ]
    static let cuts: Set<String> = [
        "finely", "roughly", "coarsely", "freshly", "thinly", "thickly", "lightly", "chopped", "minced", "diced",
        "sliced", "grated", "peeled", "melted", "softened", "toasted", "packed", "heaped", "squeezed", "beaten",
        "cubed", "finamente", "picado", "picada", "picados", "picadas", "rallado", "rallada", "pelado", "pelada",
        "pelados", "peladas", "cortado", "cortada", "derretida", "troceado", "troceada", "exprimido", "and", "y",
    ]

    private static func toBuy(_ name: String, isCanned: Bool) -> String {
        let text = name.replacing(/\s*\([^)]*\)/, with: "")
            .replacing(
                /\s+(?:for (?:garnish|serving|frying|dusting|greasing)|to (?:taste|serve|garnish)|al gusto|para (?:servir|decorar|adornar|freír)|plus more\b.*|en (?:cubos|rodajas|trozos|tiras)|cut into\b.*)$/
                    .ignoresCase(),
                with: ""
            )
        let (head, rest) = FoodName.head(of: text)
        var words = head.split(separator: " ").map(String.init)
        // A few words after a comma say what to buy.
        let kind =
            rest
            .matches(of: /\b(?:boneless|skinless|bone[- ]in|skin[- ]on|unsalted|low[- ]sodium)\b/.ignoresCase())
            .map { String($0.output) }.filter { !words.contains($0) }
        /// Chopped onion is an onion. Minced beef isn't beef, and chopped tomatoes in a can are bought chopped.
        func isCut(_ word: String, leaving rest: ArraySlice<String>) -> Bool {
            guard !isCanned, !rest.isEmpty, cuts.contains(Words.key(word)) else { return false }
            return FoodName.of(words.joined(separator: " ")).id == FoodName.of(rest.joined(separator: " ")).id
        }
        while let first = words.first, isCut(first, leaving: words.dropFirst()) { words.removeFirst() }
        while let last = words.last, isCut(last, leaving: words.dropLast()) { words.removeLast() }
        return words.isEmpty ? name : (kind + words).joined(separator: " ")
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

    /// What the line said before somebody else changed it, and who did.
    public var before: (amount: String, by: UUID)? {
        guard let by = items.last(where: { $0.home?.amountBefore != nil })?.home?.changedBy else { return nil }
        let old = items.map { item in
            var item = item
            if let amount = item.home?.amountBefore { item.amount = amount }
            return item
        }
        guard let line = Self.lines(old).first, line.amount != amount else { return nil }
        return (line.amount, by)
    }

    /// In the order things were added. What is on the list stays as it was written; only the lines are put together,
    /// every time, so a better `FoodTable` also helps old lists.
    public static func lines(_ groceries: [Grocery]) -> [GroceryLine] {
        struct Group {
            var id: String
            var kinds: Set<String>
            var isChecked: Bool
            var items: [(index: Int, grocery: Grocery, food: FoodName)]
        }
        var groups: [Group] = []
        var places: [String: [Int]] = [:]
        // The most particular ones first, so plain "butter" joins "unsalted butter" and buying that serves both.
        let all = groceries.enumerated().map { (index: $0.offset, grocery: $0.element, food: $0.element.food) }
            .sorted {
                ($1.food.kinds.count, $0.food.kinds.sorted().joined(), $0.index)
                    < ($0.food.kinds.count, $1.food.kinds.sorted().joined(), $1.index)
            }
        for item in all {
            // Something bought already isn't part of what is needed now.
            let id = "\(item.food.id)|\(item.grocery.isChecked)"
            let kinds = item.food.kinds
            let place = places[id]?.last { groups[$0].kinds.isSuperset(of: kinds) }
            if let place {
                groups[place].items.append(item)
            } else {
                places[id, default: []].append(groups.count)
                groups.append(Group(id: id, kinds: kinds, isChecked: item.grocery.isChecked, items: [item]))
            }
        }
        for index in groups.indices { groups[index].items.sort { $0.index < $1.index } }
        return groups.sorted { ($0.items.first?.index ?? 0) < ($1.items.first?.index ?? 0) }.map { group in
            let (name, amount) = say(group.items.map { ($0.grocery, $0.food) }, kinds: group.kinds)
            return GroceryLine(
                id: ([group.id] + group.kinds.sorted()).joined(separator: "|"),
                name: name,
                amount: amount,
                aisle: group.items.last { $0.grocery.aisle != .other }?.grocery.aisle ?? .other,
                isChecked: group.isChecked,
                items: group.items.map(\.grocery)
            )
        }
    }

    private static func say(_ items: [(Grocery, FoodName)], kinds: Set<String>) -> (name: String, amount: String) {
        let food = items[0].1.food
        let isSpanish = items[0].1.isSpanish
        var tally = Tally(food: food)
        for (item, name) in items {
            let source = item.planID ?? item.recipeID ?? item.id
            let amounts = Amount.parts(item.amount)
            if let part = name.part {
                // "Juice of 2 lemons" has its number in the name.
                for amount in amounts.isEmpty ? [name.count.map { Amount(low: $0) }].compactMap(\.self) : amounts {
                    let count = amounts.isEmpty ? 1 : name.count ?? 1
                    guard let wholes = Tally.wholes(amount, of: part, times: count) else { continue }
                    tally.add(part: part.name, wholes, for: source)
                }
            } else {
                for amount in amounts { tally.add(name.swells == 1 ? amount : amount.scaled(by: 1 / name.swells)) }
            }
        }
        let total = tally.total(spanish: isSpanish)
        let names = Set(items.map { Words.key($0.0.name) })
        let isPart = items.contains { $0.1.part != nil || $0.1.swells != 1 }
        // One thing is said as it was written.
        if items.count == 1, !tally.isConverted, !isPart, Amount.parts(items[0].0.amount).count < 2 {
            return (items[0].0.name, items[0].0.amount)
        }
        // The most particular name, of those the one that has the food's own name, and of those the plainest.
        let own = food.map { [$0.name, $0.spanish].flatMap { [$0.one, $0.several] } } ?? []
        let best = items.filter { $0.1.kinds.count == kinds.count && $0.1.part == nil }.map(\.0.name)
            .min { first, second in
                let (hasFirst, hasSecond) = (
                    own.contains(where: first.hasSuffix), own.contains(where: second.hasSuffix)
                )
                return hasFirst == hasSecond ? first.count < second.count : hasFirst
            }
        if let food, kinds.isEmpty || best == nil, names.count > 1 || tally.isConverted || isPart {
            let name = isSpanish ? food.spanish : food.name
            return (food.isCounted && food.pieceName == nil ? name(total.count) : name.one, total.text)
        }
        guard var best else { return (items[0].0.name, total.text) }
        // "2 red bell peppers"
        if let food, food.isCounted, let name = [food.name, food.spanish].first(where: { best.hasSuffix($0.one) }) {
            best = best.dropLast(name.one.count) + (food.pieceName == nil ? name(total.count) : name.one)
        }
        return (best, total.text)
    }
}

extension Amount {
    /// "1 cup" and "4 tbsp" are "1¼ cups". What can't be added is listed: "2 cups + 1 can".
    static func total(_ amounts: [String]) -> String {
        var tally = Tally(food: nil)
        for amount in amounts.flatMap(parts) { tally.add(amount) }
        return tally.total(spanish: false).text
    }
}
