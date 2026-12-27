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

    init(transcript: Transcript, resolved: SelfCorrections.Result) {
        self.transcript = transcript
        corrections = resolved.corrections
        resolvedText = resolved.text
        keys = transcript.words.flatMap { word in
            word.text.hasPrefix("£") ? [Words.key(word.text.dropFirst()), "pounds"] : [Words.key(word.text)]
        }
        stems = keys.map { Words.stem($0) }
        stemSet = Set(stems.flatMap { $0.split(separator: "-").map(String.init) + [$0] })
        numbers = SpokenNumber.all(in: keys)
    }

    /// `finished` is false while the model is still writing: the lines are checked, but nothing is flagged as missing.
    func check(_ written: WrittenRecipe, finished: Bool = true) -> RecipeDraft {
        var content = RecipeContent()
        content.title = DishName.tidied(written.title)
        content.servings = servings(written.servings)
        let from = written.from.trimmed(to: 100)
        content.from = !from.isEmpty && wasSaid(from) ? from : nil

        let spoken = SpokenIngredients(text: resolvedText, names: written.ingredients.map(\.name))
        var flags: [RecipeDraft.Flag] = []
        var seen: [String: Int] = [:]
        for item in written.ingredients {
            guard let line = ingredient(item, spoken) else { continue }
            let name = Words.significant(in: line.name).joined(separator: " ")
            if let index = seen[name] {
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
        DishName.isSaid(name, in: keys, foods: foods.map(\.name), mustBeIntroduced: mustBeIntroduced)
    }

    private func ingredient(_ item: WrittenRecipe.Ingredient, _ spoken: SpokenIngredients) -> Ingredient? {
        var name = item.name.trimmed(to: 200)
        let nameStems = Words.stems(in: name)
        guard !nameStems.isEmpty, Words.significant(in: name).contains(where: isStemSaid) || wasSaid(name) else {
            return nil
        }

        let unit = item.unit.trimmed(to: 40)
        let unitStems = Words.stems(in: unit)
        // The model sometimes repeats the food as its own unit ("5 tortillas tortillas"), or makes a unit up.
        let isRealUnit =
            !unitStems.isEmpty && unitStems.allSatisfy(isStemSaid) && !unitStems.allSatisfy(nameStems.contains)

        var amount = ""
        if let said = spoken.amount(of: name) {
            amount = said
        } else if let quantity = Amount(item.quantity), numbers.contains(quantity.low.hundredths) {
            amount = quantity.number
            if isRealUnit { amount = Amount.display("\(amount) \(unit)") }
        } else if isRealUnit {
            // "a pinch", "to taste"
            amount = keys.contains("a") && isSaid(["a"] + Words.stems(in: unit)) ? "1 \(unit)" : unit
        }

        let preparation = item.preparation.trimmed(to: 90)
        let isRealPreparation = !preparation.isEmpty && spoken.isPreparation(preparation, of: name)
        if isRealPreparation, !Words.stems(in: preparation).allSatisfy(nameStems.contains) {
            name += ", \(preparation)"
        }
        return Ingredient(amount: amount, name: name)
    }

    private func step(_ item: WrittenRecipe.Step) -> Step? {
        let text = Self.withoutFiller(item.text.trimmed(to: 4000))
        guard !text.isEmpty, wasMostlySaid(text) else { return nil }
        let written = StepReader.minutes(in: text)
        let fromModel = item.minutes > 0 && numbers.contains(Double(item.minutes)) && mentionsMinutes(item.minutes)
        return Step(text: text, minutes: written ?? (fromModel ? item.minutes : nil))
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
            if !Words.stems(in: sentence).contains(where: Self.servingCues.contains) { kept += sentence }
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
