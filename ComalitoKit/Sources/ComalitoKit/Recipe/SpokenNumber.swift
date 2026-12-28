import Foundation

/// Reads numbers the way they are said or typed in a kitchen: "two and a half", "½", "1 1/2", "tres cuartos".
enum SpokenNumber {
    private static let units: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "couple": 2, "dozen": 12,
        "un": 1, "una": 1, "uno": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8,
        "nueve": 9, "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "veinte": 20,
        "treinta": 30, "cuarenta": 40, "cincuenta": 50, "docena": 12,
    ]
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let parts: [String: Double] = [
        "half": 2, "halves": 2, "medio": 2, "media": 2, "third": 3, "thirds": 3, "tercio": 3, "tercios": 3,
        "quarter": 4,
        "quarters": 4, "fourth": 4, "fourths": 4, "cuarto": 4, "cuartos": 4, "eighth": 8, "eighths": 8, "octavo": 8,
    ]
    static let glyphs: [Character: Double] = [
        "¼": 0.25, "½": 0.5, "¾": 0.75, "⅓": 1 / 3, "⅔": 2 / 3, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875,
    ]

    /// Reads a number at the start of `words`, which must already be keys. `count` is how many words it used.
    static func read(_ words: ArraySlice<String>) -> (value: Double, count: Int)? {
        guard let first = words.first else { return nil }
        let rest = words.dropFirst()

        if let part = parts[first] {
            // "half a dozen"
            if first == "half", rest.first == "a" || rest.first == "an", rest.dropFirst().first == "dozen" {
                return (6, 3)
            }
            return (1 / part, 1)
        }
        if first == "a" || first == "an" {
            guard let next = rest.first else { return nil }
            if let part = parts[next] { return (1 / part, 2) }
            if next == "couple" || next == "dozen" { return units[next].map { ($0, 2) } }
            return nil
        }

        guard var (value, count) = whole(first, rest) else { return nil }
        var after = words.dropFirst(count)
        if let next = after.first, let part = parts[next], value >= 1 {
            // "two thirds", "tres cuartos"
            return (value / part, count + 1)
        }
        if let next = after.first, value == value.rounded(), let fraction = fraction(next), fraction < 1 {
            // "1 1/2"
            return (value + fraction, count + 1)
        }
        if after.first == "and" || after.first == "y" {
            after = after.dropFirst()
            let article = after.first == "a" || after.first == "un" ? 1 : 0
            let following = after.dropFirst(article + 1).first ?? ""
            // "three and half an onion" is two amounts, not 3½.
            let startsAnother = article == 0 && ["a", "an", "un", "una"].contains(following)
            if let word = after.dropFirst(article).first, let part = parts[word], !startsAnother {
                value += 1 / part
                count += 2 + article
            }
        }
        return (value, count)
    }

    private static func whole(_ first: String, _ rest: ArraySlice<String>) -> (value: Double, count: Int)? {
        if let number = fraction(first) { return (number, 1) }
        if let ten = tens[first] {
            if let next = rest.first, let unit = units[next], unit < 10 { return (ten + unit, 2) }
            return (ten, 1)
        }
        return units[first].map { ($0, 1) }
    }

    /// "2", "2.5", "1/2", "½" or "1½".
    static func fraction(_ word: String) -> Double? {
        if let last = word.last, let glyph = glyphs[last] {
            let whole = word.dropLast()
            if whole.isEmpty { return glyph }
            return Double(whole).map { $0 + glyph }
        }
        let sides = word.split(separator: "/", omittingEmptySubsequences: false)
        if sides.count == 2, let top = Double(sides[0]), let bottom = Double(sides[1]), bottom > 0 {
            return top / bottom
        }
        guard word.first?.isNumber == true else { return nil }
        return Double(word.replacing(",", with: "."))
    }

    /// Every number said in a text, including "a cup and a quarter" as 1¼.
    static func all(in keys: [String]) -> Set<Double> {
        var found: Set<Double> = []
        for index in keys.indices {
            if let (value, count) = read(keys[index...]) {
                found.insert(value.hundredths)
                let after = keys[(index + count)...]
                addTrailingPart(after, to: value, into: &found)
            } else if ["a", "an"].contains(keys[index]) {
                found.insert(1)
                addTrailingPart(keys[(index + 1)...], to: 1, into: &found)
            }
        }
        return found
    }

    /// "[a] cup and a quarter", "[una] taza y media".
    private static func addTrailingPart(_ words: ArraySlice<String>, to value: Double, into found: inout Set<Double>) {
        let next = Array(words.prefix(4))
        guard next.count >= 3, next[1] == "and" || next[1] == "y" else { return }
        let word = next[2] == "a" || next[2] == "un" ? next.dropFirst(3).first : next[2]
        if let word, let part = parts[word] { found.insert((value + 1 / part).hundredths) }
    }
}

extension Double {
    /// Makes thirds comparable however they were written.
    var hundredths: Double { (self * 100).rounded() / 100 }
}
