import Foundation

/// Reads the amount and preparation of a food straight from what was said. The model is good at listing foods,
/// but it drops units and makes up preparations, so these come from the transcript whenever they can.
struct SpokenIngredients {
    private struct Token {
        var key: String
        var stem: String
        var word: String
        /// Ends with a comma, full stop or similar.
        var isPause: Bool
    }

    private let tokens: [Token]

    private let foods: [[String]]

    /// `text` has self-corrections already resolved. `names` are all the foods the model listed.
    init(text: String, names: [String]) {
        foods = names.map(Self.food)
        tokens = text.split(whereSeparator: \.isWhitespace).map { word in
            Token(
                key: Words.key(word),
                stem: Words.stem(word),
                word: String(word),
                isPause: ",.;:!?…".contains(word.last ?? " ")
            )
        }
    }

    /// "2 cups" for "long grain rice" in "toast 2 cups of long grain rice".
    func amount(of name: String) -> String? {
        for mention in mentions(of: name) {
            var start = mention - 1
            while start >= 0, mention - start <= 6 {
                if let amount = amount(from: start, to: mention) {
                    // Prefer the longest number: "one and a half", not "half".
                    let longer = (max(0, start - 5)..<start).lazy.compactMap { self.amount(from: $0, to: mention) }
                        .first
                    return longer ?? amount
                }
                if tokens[start].isPause { break }
                start -= 1
            }
        }
        return nil
    }

    /// Whether `preparation` was said about this food: "one onion, diced", but not "season with cumin".
    func isPreparation(_ preparation: String, of name: String) -> Bool {
        let wanted = Words.stems(in: preparation)
        guard let first = wanted.first else { return false }
        return mentions(of: name).contains { mention in
            var index = mention + 1
            while index < tokens.count, index - mention <= 8, SpokenNumber.read([tokens[index].key][...]) == nil {
                if tokens[index].stem == first { return tokens[index...].map(\.stem).starts(with: wanted) }
                if ["and", "y", "then", "luego"].contains(tokens[index].key) { return false }
                index += 1
            }
            return false
        }
    }

    /// Reads a number at `start` that belongs to the food at `mention`, with nothing unrelated in between.
    private func amount(from start: Int, to mention: Int) -> String? {
        let keys = tokens[start..<mention].map(\.key)
        let pause = tokens[start..<mention].firstIndex(where: \.isPause)
        guard pause == nil else { return nil }

        let value: Double
        let used: Int
        if let number = SpokenNumber.read(keys[...]) {
            (value, used) = number
        } else if ["a", "an"].contains(keys[0]), keys.count == 1 || Self.units.contains(tokens[start + 1].stem) {
            (value, used) = (1, 1)
        } else {
            return nil
        }

        var unit: String?
        var total = value
        var index = start + used
        while index < mention {
            let token = tokens[index]
            if unit == nil, Self.units.contains(token.stem) {
                unit = token.word.trimmingCharacters(in: .punctuationCharacters).lowercased()
            } else if unit != nil, ["and", "y"].contains(token.key), let part = trailingPart(at: index, before: mention)
            {
                // "a cup and a quarter of milk"
                total += part.value
                index += part.count
            } else if unit == nil, index > start + used, SpokenNumber.read(keys[(index - start)...]) != nil {
                // "in a pot melt two spoons of butter": the pot has its own "a".
                return nil
            } else if index + 1 <= mention, ["de", "del"].contains(tokens[index + 1].key) {
                // "una bolsita de sopa de pollo" says nothing about how much chicken.
                return nil
            } else if ["and", "y", "or", "o", "with", "con", "to", "a", "in", "en", "minutes", "minutos"].contains(
                token.key
            ) {
                return nil
            }
            index += 1
        }
        return Amount(low: total, unit: unit ?? "").text
    }

    private func trailingPart(at index: Int, before end: Int) -> (value: Double, count: Int)? {
        let keys = tokens[(index + 1)..<end].map(\.key)
        let skipsArticle = keys.first == "un" || keys.first == "una"
        guard let (value, count) = SpokenNumber.read(keys.dropFirst(skipsArticle ? 1 : 0)), value < 1 else {
            return nil
        }
        return (value, count + (skipsArticle ? 1 : 0))
    }

    /// Where the food is named. The index is of its first word, so "long grain rice" starts at "long".
    private func mentions(of name: String) -> [Int] {
        let food = Self.food(name)
        let words = Words.significant(in: food.joined(separator: " "))
        // "Chicken broth" is broth, and so is "caldo de pollo".
        let isSpanish = food.contains("de") || food.contains("del")
        guard let head = (isSpanish ? words.first : words.last) ?? food.last else { return [] }
        // "red bell pepper" is not a mention of "pepper".
        let longer = foods.filter { $0.count > food.count && $0.last == head && Set($0).isSuperset(of: food) }
        return tokens.indices.filter { tokens[$0].stem == head }.compactMap { index in
            if longer.contains(where: { isNamed($0, endingAt: index) }) { return nil }
            var start = index
            while start > 0, !tokens[start - 1].isPause, food.contains(tokens[start - 1].stem) { start -= 1 }
            return start
        }
    }

    private func isNamed(_ food: [String], endingAt index: Int) -> Bool {
        let start = index - food.count + 1
        return start >= 0 && tokens[start...index].map(\.stem) == food
    }

    private static func food(_ name: String) -> [String] {
        Words.stems(in: name.split(separator: ",").first.map(String.init) ?? name)
    }

    static let units: Set<String> = [
        "cup", "tablespoon", "tbsp", "teaspoon", "tsp", "pound", "lb", "ounce", "oz", "gram", "g", "kilo", "kg", "ml",
        "liter", "quart", "pint", "stick", "can", "packet", "package", "bag", "jar", "box", "clove", "ear", "sprig",
        "bunch",
        "pinch", "handful", "slice", "piece", "head", "stalk", "splash", "dash", "drizzle", "leaf", "leave",
        "taza", "cucharada", "cucharadita", "libra", "gramo", "litro", "lata", "paquete", "bolsa", "diente", "rama",
        "ramita", "manojo", "pizca", "puno", "punado", "rebanada", "pedazo", "trozo", "hoja", "chorrito", "chorro",
        "barra", "pieza", "piecita", "tacita", "cubito", "cubo", "poquito",
    ]
}
