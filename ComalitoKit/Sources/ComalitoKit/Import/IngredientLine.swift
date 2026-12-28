import Foundation

extension Ingredient {
    /// Splits a written line: "1 1/2 lb (680g) chicken thighs, diced" is "1½ lb" and "chicken thighs, diced (680g)".
    /// Without a number, the whole line is the name.
    public init(line: String) {
        var text = line.replacing(/^[\s•▢☐\-–*·]+/, with: "").replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        // Some recipe plugins write "2 cloves (, minced)" and "juice ((or water))".
        while let start = text.firstRange(of: /\s*\(\s*,\s*/), let end = text.lastIndex(of: ")") {
            text.remove(at: end)
            text.replaceSubrange(start, with: ", ")
        }
        text = text.replacing("((", with: "(").replacing("))", with: ")")
            // Points at something further down the page, which isn't saved.
            .replacing(/\s*\((?:see\s+)?(?:recipe\s+)?notes?(?:\s*\d+)?\)/.ignoresCase(), with: "")
        while text.count(where: { $0 == ")" }) > text.count(where: { $0 == "(" }), let end = text.lastIndex(of: ")") {
            text.remove(at: end)
        }
        var aside = ""
        // "750 g - 1.2 kg skirt steak"
        if let match = text.firstMatch(of: /^(\d+)\s?(g|ml)\s?[-–]\s?(\d+(?:\.\d+)?)\s?(g|kg|ml|l)\b/),
            let high = Double(match.3)
        {
            let isSmall = match.4 == match.2
            text = "\(match.1)–\(Int(isSmall ? high : high * 1000)) \(match.2)" + text[match.range.upperBound...]
        }
        // "200g/7oz spaghetti": one is enough to cook with, the other is kept.
        if let match = text.firstMatch(
            of: /^(\d+(?:[.,]\d+)?)\s?(g|kg|ml|l)\s?\/\s?(\d[^\s]*(?:\s(?:oz|lb|fl oz|cups?|pints?)\b)?)\s/
        ) {
            aside = " (\(match.3))"
            text = "\(match.1) \(match.2) " + text[match.range.upperBound...]
        }
        let spaced = text.replacing(/(\d)\s*[-–]\s*(\d)/) { "\($0.1) – \($0.2)" }
            .replacing(/([\d¼½¾⅓⅔⅛⅜⅝⅞])([a-zA-Z]+)\b/) { "\($0.1) \($0.2)" }
        var words = spaced.split(separator: " ").map(String.init)
        let keys = words.map { $0 == "–" ? "–" : Words.key($0) }
        guard let (_, first) = SpokenNumber.read(keys[...]) else {
            self.init(name: text)
            return
        }
        var used = first
        if keys.count > used + 1, ["–", "to", "or", "a", "o"].contains(keys[used]),
            let (_, more) = SpokenNumber.read(keys[(used + 1)...])
        {
            used += 1 + more
        }
        var number = words.prefix(used).joined(separator: " ")
        words.removeFirst(used)
        func dropAside() {
            // "1 (14 oz) can", "1.5 lb (750g) thighs"
            guard words.first?.hasPrefix("(") == true, let end = words.firstIndex(where: { $0.contains(")") }) else {
                return
            }
            aside += " " + words[...end].joined(separator: " ").trimmingCharacters(in: .init(charactersIn: ",.;"))
            words.removeFirst(end + 1)
        }
        // "2 x 400 g tins"
        if words.count > 3, ["x", "×"].contains(words[0].lowercased()), SpokenNumber.read([words[1]]) != nil {
            aside += " (\(words[1]) \(words[2]))"
            words.removeFirst(3)
        }
        dropAside()
        var unit = ""
        if let word = words.first, words.count > 1 {
            let plain = word.trimmingCharacters(in: .punctuationCharacters)
            // A capital T is a tablespoon and a small one a teaspoon.
            if plain == "T" || plain == "t" {
                unit = plain == "T" ? "tbsp" : "tsp"
            } else if Self.units.contains(Words.stem(plain)) {
                unit = plain.lowercased()
            }
            if !unit.isEmpty { words.removeFirst() }
            // Written out, they are wider than their column.
            unit = ["teaspoon": "tsp", "tablespoon": "tbsp"][Words.stem(unit)] ?? unit
        }
        // "¼ cup / 65 ml", "750 g / 1.5 – 2 lb"
        if words.count > 3, words[0] == "/", SpokenNumber.read([words[1]]) != nil {
            let length = words.count > 5 && words[2] == "–" ? 5 : 3
            aside += " (\(words[1..<length].joined(separator: " ").replacing(" – ", with: "–")))"
            words.removeFirst(length)
        }
        // "1 cup plus 2 tablespoons"
        if words.count > 3, ["plus", "minus", "+"].contains(words[0].lowercased()),
            let part = SpokenNumber.fraction(Words.key(words[1])),
            let size = Self.share(of: words[2], in: unit), let whole = Amount("\(number) \(unit)")
        {
            let value = whole.low + (words[0].lowercased() == "minus" ? -1 : 1) * part * size
            number = Amount(low: value).number
            words.removeFirst(3)
        }
        dropAside()
        if ["of", "de"].contains(words.first?.lowercased()) { words.removeFirst() }
        let name = words.joined(separator: " ").trimmingCharacters(in: .init(charactersIn: " ,;"))
        guard !name.isEmpty else {
            self.init(name: text)
            return
        }
        self.init(amount: Amount.display("\(number) \(unit)".trimmingCharacters(in: .whitespaces)), name: name + aside)
    }

    /// How much of a cup a tablespoon is, and so on.
    private static func share(of small: String, in large: String) -> Double? {
        func teaspoons(_ unit: String) -> Double? {
            switch Words.stem(unit) {
            case "cup", "taza": 48
            case "tablespoon", "tbsp", "cucharada": 3
            case "teaspoon", "tsp", "cucharadita": 1
            default: nil
            }
        }
        guard let small = teaspoons(small), let large = teaspoons(large) else { return nil }
        return small / large
    }

    static let units = SpokenIngredients.units.union([
        "lbs", "ozs", "inch",
        "tbs", "tbl", "litre", "l", "lt", "gr", "cl", "dl", "tin", "punnet", "knob", "rasher", "fillet", "sheet",
        "pkg", "pkt", "container", "bottle", "rib", "wedge", "strip", "cube", "sobre", "botella", "vaso", "cda",
        "cdita", "cdta", "gallon", "galon", "loaf", "dozen", "docena", "bulb", "gramo", "gajo", "ramillete", "puñado",
        "cube", "filete",
    ])
    .subtracting(["head", "leaf", "leave"]).union(["head"])
}
