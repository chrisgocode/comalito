import Foundation

/// Where a dish's name comes from: what was said, then what someone called the recording, then a suggestion.
enum DishName {
    /// Whether the speaker gives the dish this name. It isn't enough that the words were said: a model also picks up
    /// foods, side dishes and misheard words. So the name has to open the recording, or follow words such as
    /// "this is" or "recipe for".
    /// With `mustBeIntroduced` only such words count.
    static func isSaid(
        _ title: String,
        in keys: [String],
        foods: [String],
        mustBeIntroduced: Bool = false
    ) -> Bool {
        let name = Words.stems(in: title)
        let significant = Words.significant(in: title)
        guard !significant.isEmpty else { return false }
        let stems = keys.map { Words.stem($0) }
        let foods = foods.flatMap { Words.stems(in: $0) }
        let isOnlyFoods = significant.allSatisfy { word in foods.contains { Words.related($0, word) } }
        let isLoose = !mustBeIntroduced && (!isOnlyFoods || name.count > 1)
        let cues = introductions + (isLoose ? making : [])
        return stems.indices.contains { index in
            guard stems[index...].starts(with: name) else { return false }
            // "Okay, so, my mom's birria. You take…"
            if !mustBeIntroduced, !isOnlyFoods, keys[..<index].allSatisfy(openers.contains) { return true }
            let before = " " + keys[max(0, index - 6)..<index].joined(separator: " ") + " "
            return cues.contains { before.contains(" \($0) ") }
        }
    }

    // "Llama" alone is also a flame.
    private static let introductions = [
        "recipe", "called", "call it", "call this", "this is", "these are", "here is", "here's", "here’s", "that is",
        "that's", "that’s", "receta", "se llama", "se llaman", "le llama", "le llaman", "le llamo", "le llamamos",
        "nombre", "esta es", "este es", "estas son", "estos son", "asi es", "asi queda", "asi quedan", "asi quedo",
    ]
    private static let making = [
        "make", "making", "hacer", "haciendo", "hago", "hacemos", "preparar", "preparando", "preparo",
    ]
    private static let openers: Set<String> = [
        "ok", "okay", "so", "um", "uh", "well", "hi", "hello", "today", "the", "my", "mom's", "mom’s", "bueno", "pues",
        "este", "hola", "hoy", "mira", "el", "la", "los", "las", "mi", "",
    ]

    /// Whether a suggestion really describes this recipe.
    static func fits(_ name: String, foods: [String]) -> Bool {
        let foods = foods.flatMap { Words.significant(in: $0) }
        return Words.significant(in: name).contains { word in foods.contains { Words.related($0, word) } }
    }

    /// "Receta de pollo con verduras" becomes "Pollo con verduras". "Receta de la abuela" stays.
    static func tidied(_ title: String) -> String {
        let start = /^(?:receta de (?!(?:la|las|el|los|mi|mis|tu|su)\b)|recipe for (?!(?:the|my)\b))/.ignoresCase()
        let name = title.trimmed(to: 200).replacing(start, with: "")
        // Captions like to shout. "BLT" is only an abbreviation.
        let isShouted = name.count > 5 && name.contains(where: \.isLetter) && !name.contains(where: \.isLowercase)
        return capitalized(isShouted ? name.lowercased() : name)
    }

    /// Reads a one-line answer to "what is this dish called?". Nothing if there was no name.
    static func answer(_ text: String) -> String? {
        let marks = CharacterSet(charactersIn: "\"“”«».,:*").union(.whitespacesAndNewlines)
        let name = text.trimmingCharacters(in: marks)
        let words = Words.stems(in: name)
        guard !words.isEmpty, words.count <= 10, words != ["none"], !name.contains(where: \.isNewline) else {
            return nil
        }
        // "Así queda el pollo de mi tía" names "Pollo de mi tía".
        return tidied(name.replacing(/^(?:the|el|la|los|las)\s+/.ignoresCase(), with: ""))
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).localizedUppercase + text.dropFirst() }

    // MARK: - Names of recordings

    /// The name someone gave a recording, or nothing if a phone made it up: "New Recording 12", a date, an address.
    static func fromFile(_ file: String) -> String? {
        var name = file.replacing("_", with: " ").precomposedStringWithCanonicalMapping
        if UUID(uuidString: name.trimmingCharacters(in: .whitespaces)) != nil { return nil }
        // Dates and times, and what is added to a second copy.
        name = name.replacing(/\d{1,4}[-.\/]\d{1,2}[-.\/]\d{1,4}|\d{1,2}[.:]\d{2}(?:[.:]\d{2})?|\d{5,}/, with: " ")
        name = name.replacing(/(?:\s*\(\d+\)|\s+\d{1,3}|\s+(?i:copy|copia))+\s*$/, with: "")
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: .init(charactersIn: " -–.,"))
        let words = name.split { !$0.isLetter && !$0.isNumber }.map { Words.key($0) }.filter { !$0.isEmpty }
        let hasMeaning = words.contains { word in
            word.count > 1 && !generic.contains(word) && !word.contains(where: \.isNumber)
        }
        let isPlace = words.contains(where: streets.contains) || words.contains { $0.count > 2 && Int($0) != nil }
        guard hasMeaning, !isPlace else { return nil }
        return capitalized(name).trimmed(to: 200)
    }

    private static let generic: Set<String> = [
        "new", "my", "a", "the", "of", "at", "am", "pm", "recording", "recordings", "record", "rec", "voice", "memo",
        "memos", "note", "notes", "audio", "aud", "sound", "file", "clip", "track", "untitled", "message", "whatsapp",
        "ptt", "wa", "recipe", "nueva", "nuevo", "mi", "el", "la", "de", "a", "las", "grabacion", "grabaciones",
        "nota", "notas", "voz", "mensaje", "archivo", "sonido", "sin", "titulo", "receta",
    ]
    private static let streets: Set<String> = [
        "street", "st", "avenue", "ave", "road", "rd", "boulevard", "blvd", "drive", "lane", "ln", "highway", "hwy",
        "parkway", "pkwy", "calle", "avenida", "av", "calzada", "carretera", "colonia", "bulevar", "privada",
    ]
}

extension RecipeDraft {
    /// Uses the recording's own name if the dish's name wasn't said.
    mutating func use(recordingName name: String?) {
        guard let name else { return }
        recordingName = name
        guard content.title.isEmpty || nameCheck != nil else { return }
        let suggestion = content.title
        let isAboutTheDish = DishName.fits(name, foods: [suggestion] + content.ingredients.map(\.name))
        content.title = name
        content.rim = .suggested(title: name, ingredients: content.ingredients)
        // "Pollo de mamá" goes with a chicken recipe. "Casa de mamá" may be where it was recorded.
        nameCheck = isAboutTheDish || isEmpty ? nil : .fromRecording(suggestion: suggestion.isEmpty ? nil : suggestion)
    }
}
