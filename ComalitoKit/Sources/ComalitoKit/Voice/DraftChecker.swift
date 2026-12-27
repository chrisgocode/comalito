import Foundation

/// Compares what the model wrote with what was said. Anything that was never said is removed,
/// and lines that deserve a look are flagged with the moment they came from.
struct DraftChecker {
    private let transcript: Transcript
    private let corrections: [SelfCorrections.Correction]
    private let keys: [String]
    private let stems: [String]
    private let stemSet: Set<String>
    private let numbers: Set<Double>
    private let resolvedText: String
    /// Read from a page or a photo. Its lists say exactly what the cook means, unlike speech.
    private let isWritten: Bool
    /// What was written, each line read as an ingredient.
    private let lines: [Ingredient]

    init(transcript: Transcript, resolved: SelfCorrections.Result) {
        self.transcript = transcript
        isWritten = transcript.isWritten == true
        corrections = resolved.corrections
        resolvedText = resolved.text
        keys = transcript.words.flatMap { word in
            word.text.hasPrefix("£") ? [Words.key(word.text.dropFirst()), "pounds"] : [Words.key(word.text)]
        }
        stems = keys.map { Words.stem($0) }
        stemSet = Set(stems.flatMap { $0.split(separator: "-").map(String.init) + [$0] })
        // "10-12 mins", "350°F" and "1/2 hours" hold numbers inside their words.
        let digits = resolved.text.matches(of: /\d+(?:\.\d+)?/).compactMap { Double($0.0)?.hundredths }
        numbers = SpokenNumber.all(in: keys).union(Self.numbers(in: resolved.text)).union(digits)
        lines =
            isWritten
            ? transcript.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                // "6. Heat vegetable oil" is a step.
                .filter { !$0.contains(/^\d+[.):]\s/) }.map { Ingredient(line: $0) } : []
    }

    private static func numbers(in text: String) -> Set<Double> {
        SpokenNumber.all(in: Amount.spaced(text).split(whereSeparator: \.isWhitespace).map { Words.key($0) })
    }

    /// `finished` is false while the model is still writing: the lines are checked, but nothing is flagged as missing.
    func check(_ written: WrittenRecipe, finished: Bool = true) -> RecipeDraft {
        var content = RecipeContent()
        content.title = DishName.tidied(written.title)
        content.servings = servings(written.servings) ?? servingsSaid
        let from = written.from.trimmed(to: 100)
        content.from = !from.isEmpty && wasSaid(from) ? from : nil

        let spoken = SpokenIngredients(text: resolvedText, names: written.ingredients.map(\.name))
        var flags: [RecipeDraft.Flag] = []
        var seen: [String: Int] = [:]
        for item in written.ingredients {
            guard let line = ingredient(item, spoken), !isMadeHere(line) else { continue }
            let name = Words.significant(in: line.name).joined(separator: " ")
            let same = seen[name] ?? content.ingredients.firstIndex { !isWritten && isSameFood($0.name, line.name) }
            // A written list may have garlic for the meat and again for the sauce.
            let isAnother = same.map { isWritten && ![content.ingredients[$0].amount, line.amount].contains("") }
            if let index = same, isAnother != true {
                if line.name.count > content.ingredients[index].name.count {
                    content.ingredients[index].name = line.name
                }
                // Mentioned twice. Keep the mention that had an amount.
                if content.ingredients[index].amount.isEmpty { content.ingredients[index].amount = line.amount }
                continue
            }
            seen[name] = content.ingredients.count
            content.ingredients.append(line)
        }
        for index in content.ingredients.indices {
            let line = content.ingredients[index]
            if let correction = correction(for: line) {
                let old = Amount.format(correction.old)
                flags.append(.init(id: line.id, reason: .corrected(from: old), moment: correction.moment))
            } else if line.amount.isEmpty, finished {
                content.ingredients[index].amount = RecipeDraft.unsaidAmount(language: transcript.language)
                if !isStaple(line.name) {
                    flags.append(.init(id: line.id, reason: .missingAmount, moment: firstMention(of: line.name)))
                }
            }
        }

        content.steps = written.steps.compactMap(step)
        content.notes = notes(written.notes, besides: content.steps)
        content.rim = .suggested(title: content.title, ingredients: content.ingredients)
        if !finished, !isNameSaid(content.title, foods: content.ingredients, mustBeIntroduced: true) {
            // Nobody should see a name that is about to change.
            content.title = ""
        }
        let isNamed = content.title.isEmpty || !finished || isNameSaid(content.title, foods: content.ingredients)
        return RecipeDraft(content: content, flags: flags, nameCheck: isNamed ? nil : .suggested)
    }

    func isNameSaid(_ name: String, foods: [Ingredient], mustBeIntroduced: Bool = false) -> Bool {
        // A heading is a name, without anyone introducing it.
        let title = Words.stems(in: name)
        if isWritten, title.count > 1 {
            let words = Words.stems(in: transcript.text)
            if words.indices.contains(where: { words[$0...].starts(with: title) }) { return true }
        }
        return DishName.isSaid(name, in: keys, foods: foods.map(\.name), mustBeIntroduced: mustBeIntroduced)
    }

    private func ingredient(_ item: WrittenRecipe.Ingredient, _ spoken: SpokenIngredients) -> Ingredient? {
        var name = foodSaid(item.name.trimmed(to: 200))
        let nameStems = Words.stems(in: name)
        guard !nameStems.isEmpty, !isTool(name) else { return nil }

        let unit = item.unit.trimmed(to: 40)
        let unitStems = Words.stems(in: unit)
        // The model sometimes repeats the food as its own unit ("5 tortillas tortillas"), or makes a unit up.
        let isRealUnit =
            !unitStems.isEmpty && unitStems.allSatisfy(isStemSaid) && !unitStems.allSatisfy(nameStems.contains)

        var amount = ""
        if isWritten {
            amount = writtenAmount(item, of: name)
        } else if let said = spoken.amount(of: name) {
            amount = said
        } else if let quantity = Amount(item.quantity), numbers.contains(quantity.low.hundredths) {
            amount = quantity.number
            // Our server writes them together, as "1 lata".
            let together = quantity.unit.isEmpty || !wasSaid(quantity.unit) ? "" : quantity.unit
            if isRealUnit || !together.isEmpty { amount = Amount.display("\(amount) \(isRealUnit ? unit : together)") }
        } else if isRealUnit {
            // "a pinch", "to taste"
            amount = keys.contains("a") && isSaid(["a"] + Words.stems(in: unit)) ? "1 \(unit)" : unit
        }

        let preparation = item.preparation.trimmed(to: 90)
        let isRealPreparation =
            !preparation.isEmpty && (isWritten ? wasSaid(preparation) : spoken.isPreparation(preparation, of: name))
        if isRealPreparation, !Words.stems(in: preparation).allSatisfy(nameStems.contains) {
            name += ", \(preparation)"
        }
        return Ingredient(amount: amount, name: name)
    }

    /// The model copies an amount from a written list as it is, so it only has to be there: "6–7 heaping tbsp".
    private func writtenAmount(_ item: WrittenRecipe.Ingredient, of name: String) -> String {
        let copied = "\(item.quantity.trimmed(to: 60)) \(item.unit.trimmed(to: 40))".trimmingCharacters(
            in: .whitespaces
        )
        if !copied.isEmpty, Self.numbers(in: copied).isSubset(of: numbers),
            Words.stems(in: copied.replacing(/[\d¼½¾⅓⅔⅛⅜⅝⅞]+/, with: " ")).allSatisfy(isStemSaid)
        {
            return Amount.display(copied)
        }
        let food = Set(Words.stems(in: name.split(separator: ",").first.map(String.init) ?? name))
        return lines.first { !$0.amount.isEmpty && food.isSubset(of: Words.stems(in: $0.name)) }?.amount ?? ""
    }

    private func step(_ item: WrittenRecipe.Step) -> Step? {
        let text = Self.withoutFiller(withoutInventions(item.text.trimmed(to: 4000)))
        guard !text.isEmpty, wasMostlySaid(text), !Self.isChatter(text) else { return nil }
        let written = StepReader.minutes(in: text)
        let fromModel = item.minutes > 0 && numbers.contains(Double(item.minutes)) && mentionsMinutes(item.minutes)
        return Step(text: text, minutes: written ?? (fromModel ? item.minutes : nil))
    }

    /// Takes out times, temperatures and heat that nobody said. The model likes to add "for 8 minutes over medium heat".
    private func withoutInventions(_ text: String) -> String {
        let lead = #"(?:[,(]?\s*\b(?:durante|por|unos|unas|for|about|a|at|to)\b)*\s*"#
        let time = #"(\d+)(?:\s*(?:-|–|a|to|o|or)\s*\d+)?\s*(?:min|minuto|minute|hora|hour|segundo|second)s?\b\)?"#
        let degrees = #"(\d+)\s*(?:°\s*[CF]?|grados|degrees)\b"#
        let heat =
            #",?\s*\b(?:a|con|en|over|on|at)\s+(?:fuego|lumbre|flama)?\s*(medio|media|alto|alta|bajo|baja|"#
            + #"lento|lenta|fuerte|medium|high|low)(?:[- ](?:alto|bajo|high|low))?(?:\s+(?:heat|fuego|lumbre|flama))?\b"#
        var text = remove(lead + time, from: text) { number in
            guard let value = Double(number) else { return true }
            return [value, value / 60, value * 60].contains { numbers.contains($0.hundredths) }
        }
        text = remove(lead + degrees, from: text) { Double($0).map(numbers.contains) ?? true }
        text = remove(heat, from: text, unless: isHeatSaid)
        return text.replacing(/,?\s*durante el tiempo (?:indicado|necesario)/, with: "")
            .replacing(/\s+([.,;])/) { String($0.1) }.trimmingCharacters(in: .whitespaces)
    }

    /// Removes each match, unless its first group was really said.
    private func remove(_ pattern: String, from text: String, unless isSaid: (String) -> Bool) -> String {
        guard let regex = try? Regex(pattern, as: (Substring, Substring).self).ignoresCase() else { return text }
        return text.replacing(regex) { match in isSaid(String(match.1)) ? String(match.0) : "" }
    }

    /// "Medio" also comes from "medio repollo", so the word has to be near one for the stove.
    private func isHeatSaid(_ level: String) -> Bool {
        let start = Words.key(level).prefix(3)
        if isWritten { return keys.contains { $0.hasPrefix(start) } }
        return keys.indices.contains { index in
            guard keys[index].hasPrefix(start) else { return false }
            return keys[max(0, index - 4)..<min(keys.count, index + 4)].contains { Self.stoveWords.contains($0) }
        }
    }

    private static let stoveWords: Set<String> = [
        "fuego", "fueguito", "lumbre", "flama", "llama", "mecha", "estufa", "heat", "flame", "fire", "stove", "burner",
        "turn", "it",
    ]

    /// "Ya es todo." is the end of the recording, not a step.
    private static func isChatter(_ text: String) -> Bool {
        let end = /^(?:y\s+)?(?:ya\s+)?(?:eso\s+)?(?:es todo|está|está listo|listo|that['’]?s (?:it|all)|done)[.!]*$/
        return text.wholeMatch(of: end.ignoresCase()) != nil
    }

    /// The food without words that nobody said: "aceite vegetal" becomes "aceite". Empty if none of it was said.
    private func foodSaid(_ name: String) -> String {
        let parts = name.split(separator: ",", maxSplits: 1)
        guard let food = parts.first?.replacing(/^\s*(?:de|del|of)\s+/.ignoresCase(), with: "") else { return "" }
        let isWhole = Words.significant(in: String(food)).allSatisfy(isFoodSaid)
        let words = food.split(separator: " ").filter { word in
            isWhole || Words.significant(in: String(word)).allSatisfy(isFoodSaid)
        }
        guard words.contains(where: { word in isFoodSaid(Words.stem(word)) }) else { return "" }
        var said = words.joined(separator: " ").replacing(/(?:\s+(?:de|del|con|of|with|la|el))+$/, with: "")
        // "Chiles" at the start of a line, but "Philadelphia" is always written like that.
        if let first = words.first, transcript.words.contains(where: { $0.text.hasPrefix(first.lowercased()) }) {
            said = said.prefix(1).lowercased() + said.dropFirst()
        }
        return ([said] + parts.dropFirst().map(String.init)).joined(separator: ",")
    }

    /// Stricter than for steps: "especias" isn't "espeso".
    private func isFoodSaid(_ stem: String) -> Bool {
        stemSet.contains(stem)
            || stemSet.contains { Words.related($0, stem) && $0.commonPrefix(with: stem).count >= stem.count - 2 }
    }

    /// "Echas la salsa" is about the sauce from the steps before. A bought one has an amount or a longer name.
    private func isMadeHere(_ line: Ingredient) -> Bool {
        line.amount.isEmpty && ["salsa", "sauce", "mezcla", "mixture"].contains(Words.stems(in: line.name).joined())
    }

    /// The model sometimes lists the stove or a pot. A food's main word comes first in Spanish and last in English.
    private func isTool(_ name: String) -> Bool {
        let words = Words.stems(in: name.split(separator: ",").first.map(String.init) ?? name)
        let isSpanish = transcript.language.hasPrefix("es")
        guard let main = isSpanish ? words.first : words.last else { return true }
        return (isSpanish ? Self.spanishTools : Self.englishTools).contains(main)
    }

    private static let spanishTools = Set(
        Words.stems(
            in: """
                mecha lumbre fuego flama llama estufa horno hornilla olla ollita cazuela sartén comal licuadora cuchara \
                cucharón cuchillo colador coladera sedazo sedacito tapa tapadera plato tazón vaso molcajete hielera \
                refrigerador microondas tabla temperatura minutos hora
                """
        )
    )
    private static let englishTools = Set(
        Words.stems(
            in: """
                stove burner flame heat fire oven pot pan skillet comal blender spoon ladle knife strainer colander lid \
                plate bowl molcajete fridge refrigerator microwave board temperature minutes hour
                """
        )
    )

    /// "Crema" and "crema del vaquero", or "chicken" and "chicken thighs". But not "chicken" and "chicken broth",
    /// nor "tomate" and "tomate verde".
    private func isSameFood(_ first: String, _ second: String) -> Bool {
        let (short, long) = first.count < second.count ? (first, second) : (second, first)
        let (one, all) = (
            Words.stems(in: short), Words.stems(in: long.split(separator: ",").first.map(String.init) ?? "")
        )
        guard one.count == 1, all.count > 1, all.first == one.first else { return false }
        if transcript.language.hasPrefix("es") { return ["de", "del"].contains(all[1]) }
        return !all.contains(where: StepReader.madeFromFood.contains)
    }

    /// "Oh, and my mom always squeezes a lime" becomes "My mom always squeezes a lime".
    private static func withoutFiller(_ text: String) -> String {
        let start = /^(?:(?:oh|ah|um|uh|eh|okay|ok|so|well|and|bueno|pues|este|y)\b[,.\s]*)+/.ignoresCase()
        let clean = text.replacing(start, with: "").replacing(/\s(?:like|um|uh),?\s(?=\d)/, with: " ")
        return clean.prefix(1).localizedUppercase + clean.dropFirst()
    }

    /// Leaves out sentences that only repeat a step or how many it serves.
    private func notes(_ text: String, besides steps: [Step]) -> String {
        var kept = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence, wasMostlySaid(sentence) else { return }
            let words = Words.significant(in: sentence)
            if steps.contains(where: { Set(Words.significant(in: $0.text)).isSuperset(of: words) }) { return }
            if Words.stems(in: sentence).contains(where: Self.servingCues.contains) { return }
            kept += kept.isEmpty ? Self.withoutFiller(sentence) : sentence
        }
        return kept.trimmed(to: 10_000)
    }

    /// The number really came right before a word for minutes somewhere in the recording.
    private func mentionsMinutes(_ minutes: Int) -> Bool {
        keys.indices.contains { index in
            guard let (value, count) = SpokenNumber.read(keys[index...]), value == Double(minutes) else { return false }
            return stems.dropFirst(index + count).prefix(3).contains { ["minute", "min", "minuto"].contains($0) }
        }
    }

    private func servings(_ count: Int) -> Int? {
        guard count > 0, numbers.contains(Double(count)) else { return nil }
        let isNear = stems.indices.contains { index in
            guard Self.servingCues.contains(stems[index]) else { return false }
            let window = keys[max(0, index - 4)..<min(keys.count, index + 6)]
            return window.indices.contains { SpokenNumber.read(window[$0...])?.value == Double(count) }
        }
        return isNear ? count : nil
    }

    /// "Para como cuatro personas", "it feeds about six people", "serves 4". The number has to belong to the words.
    private var servingsSaid: Int? {
        let fillers: Set<String> = ["about", "around", "like", "maybe", "para", "como", "unas", "unos", "a", "hasta"]
        for index in keys.indices {
            guard let (value, count) = SpokenNumber.read(keys[index...]), value > 1, value <= 100,
                value == value.rounded()
            else { continue }
            let next = stems.dropFirst(index + count).first ?? ""
            let before = stems[..<index].reversed().first { !fillers.contains($0) } ?? ""
            if ["people", "person", "persona", "porcione", "porcion", "serving"].contains(next)
                || ["serve", "feed", "rinde", "alcanza"].contains(before)
            {
                return Int(value)
            }
        }
        return nil
    }

    private static let servingCues: Set<String> = [
        "serve", "serving", "feed", "people", "person", "porcione", "porcion", "persona", "rinde", "sirve", "alcanza",
    ]

    // MARK: - Flags

    private func correction(for line: Ingredient) -> SelfCorrections.Correction? {
        guard let amount = Amount(line.amount) else { return nil }
        let lineStems = Set(Words.stems(in: "\(line.amount) \(line.name)"))
        return corrections.last { correction in
            guard correction.new.hundredths == amount.low.hundredths else { return false }
            let foods = correction.subject.filter { !SelfCorrections.isUnit($0) }
            // "four cups, no, three cups of broth" names only the unit, so look for the food just after it.
            let subject = foods.isEmpty ? following(correction.moment.time) : foods
            return subject.contains { lineStems.contains($0) }
        }
    }

    /// Stems of the words shortly after a correction.
    private func following(_ time: TimeInterval) -> [String] {
        guard let start = transcript.words.firstIndex(where: { $0.start >= time }) else { return [] }
        return transcript.words[start...].prefix(14).flatMap { Words.significant(in: $0.text) }
    }

    private func firstMention(of name: String) -> SpokenMoment? {
        if isWritten { return nil }
        let wanted = Words.significant(in: name.split(separator: ",").first.map(String.init) ?? name)
        let index = transcript.words.firstIndex { word in
            Words.stems(in: word.text).contains { wanted.contains($0) }
        }
        guard let index else { return nil }
        // Start at the beginning of the sentence if it is close, so the quote reads naturally.
        var start = index
        while start > 0, index - start < 2, !",.;:!?…".contains(transcript.words[start - 1].text.last ?? " ") {
            start -= 1
        }
        let words = transcript.words[start..<min(transcript.words.count, index + 3)]
        let quote = words.map(\.text).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: ",.;: "))
        return SpokenMoment(quote: quote, time: transcript.words[start].start)
    }

    /// Things people rarely measure. Saying "you didn't say how much salt" every time would be noise.
    private func isStaple(_ name: String) -> Bool {
        let staples: Set<String> = [
            "salt", "pepper", "water", "oil", "ice", "sal", "pimienta", "agua", "aceite", "hielo",
        ]
        return Words.stems(in: name).contains { staples.contains($0) }
    }

    // MARK: - Was it said?

    private func isStemSaid(_ stem: String) -> Bool {
        stemSet.contains(stem) || stemSet.contains { Words.related($0, stem) }
    }

    private func wasSaid(_ text: String) -> Bool { Words.stems(in: text).allSatisfy(isStemSaid) }

    /// The words appear next to each other, in order.
    private func isSaid(_ phrase: [String]) -> Bool {
        stems.indices.contains { stems[$0...].starts(with: phrase) }
    }

    /// Steps are reworded, so only a good part has to match.
    private func wasMostlySaid(_ text: String) -> Bool {
        let words = Words.significant(in: text)
        guard !words.isEmpty else { return false }
        return Double(words.count(where: isStemSaid)) / Double(words.count) >= 0.5
    }
}

extension SelfCorrections {
    static func isUnit(_ stem: String) -> Bool {
        [
            "cup", "tablespoon", "teaspoon", "pound", "ounce", "can", "taza", "cucharada", "cucharadita", "libra",
            "kilo",
            "gram", "gramo", "lata", "quart", "liter", "litro", "of", "de", "minute", "minuto",
        ].contains(stem)
    }
}
