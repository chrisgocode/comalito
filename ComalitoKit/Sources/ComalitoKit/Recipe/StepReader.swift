import Foundation

/// Finds what a step needs, so cook mode can show it beside the instruction.
public enum StepReader {
    /// The ingredients a step mentions, in recipe order.
    public static func ingredients(for step: Step, in recipe: RecipeContent) -> [Ingredient] {
        let spoken = Set(Words.stems(in: step.text))
        return recipe.ingredients.filter { item in
            // "tomatoes, diced": only the part before the comma names the food.
            let name = item.name.split(separator: ",").first.map(String.init) ?? item.name
            let words = Words.significant(in: name)
            // "Salt the chicken" isn't about the chicken broth.
            if words.count > 1, let made = words.first(where: madeFromFood.contains) { return spoken.contains(made) }
            return words.contains { spoken.contains($0) }
        }
    }

    static let madeFromFood = Set(
        Words.stems(in: "broth stock sauce paste powder juice oil vinegar caldo salsa polvo jugo aceite vinagre")
    )

    /// The first duration written in a step: "cook 20 minutes", "1½ hours", "media hora".
    public static func minutes(in text: String) -> Int? {
        let words = text.replacing(/(\d)\s*[-–]\s*(\d)/) { "\($0.1) \($0.2)" }
            .split(whereSeparator: \.isWhitespace).map { Words.key($0) }
        for index in words.indices {
            let hourAfter = { (count: Int) in words.dropFirst(index + count).prefix(2).contains { isHour($0) } }
            if let (value, count) = SpokenNumber.read(words[index...]) {
                guard let unit = words.dropFirst(index + count).first(where: { $0 != "a" && $0 != "an" && $0 != "de" })
                else { continue }
                if isHour(unit), hourAfter(count) {
                    let extra = words.dropFirst(index + count + 1)
                    if let (minutes, used) = SpokenNumber.read(extra), let next = extra.dropFirst(used).first,
                        isMinute(next), minutes < 60
                    {
                        return Int((value * 60 + minutes).rounded())
                    }
                    let half = extra.starts(with: ["and", "a", "half"]) || extra.starts(with: ["y", "media"])
                    return Int((value * 60).rounded()) + (half ? 30 : 0)
                }
                if isMinute(unit) { return max(1, Int(value.rounded(.up))) }
            } else if words[index] == "an", hourAfter(1) {
                return 60
            }
        }
        return nil
    }

    private static func isMinute(_ word: String) -> Bool { ["minute", "min", "minuto"].contains(Words.stem(word)) }
    private static func isHour(_ word: String) -> Bool { ["hour", "hr", "hora"].contains(Words.stem(word)) }
}
