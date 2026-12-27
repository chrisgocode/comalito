import Foundation
import NaturalLanguage

extension RecipePage {
    /// The recipe exactly as the page gives it, without any model. Nothing if the page doesn't describe one.
    func recipe(from address: URL) -> RecipeContent? {
        let found = data.lazy.compactMap { json -> [String: Any]? in
            // Some sites leave raw line breaks inside their JSON.
            let clean = json.replacing(/[\u{0}-\u{1F}]/, with: " ")
            return Self.recipe(in: try? JSONSerialization.jsonObject(with: Data(clean.utf8)))
        }
        .first
        var content = RecipeContent(link: address.absoluteString)
        if let found {
            content.title = Self.plain(found["name"])
            content.ingredients = Self.strings(found["recipeIngredient"] ?? found["ingredients"])
                .flatMap { $0.split(separator: "\n") }.map(String.init)
                // Some sites put their headings in the list: "***-BBQ Sauce-".
                .filter { !$0.contains(/^\s*(?:\*+|-+|=+).*[-*=:]\s*$/) }.map { Ingredient(line: $0) }
            content.steps = Self.steps(found["recipeInstructions"])
            content.servings = Self.servings(found["recipeYield"] ?? found["yield"])
            content.from = Self.author(found["author"])
        } else {
            content.ingredients = ingredients.map { Ingredient(line: Self.plain($0)) }
            content.steps = steps.map { Step(text: Self.plain($0)) }
        }
        if content.title.isEmpty { content.title = Self.plain(title) }
        content.title = content.title.replacing(/\s+(?:recipe|receta)$/.ignoresCase(), with: "")
        content.steps = content.steps.map { Step(id: $0.id, text: $0.text, minutes: StepReader.minutes(in: $0.text)) }
        content.rim = .suggested(title: content.title, ingredients: content.ingredients)
        content = content.tidied()
        // Half a recipe is better written from the page's words.
        return content.ingredients.isEmpty || content.steps.isEmpty ? nil : content
    }

    /// The words to write a recipe from: a video's caption, or else what the page says.
    var words: String {
        let isVideo = Self.isVideoSite(url)
        let captions = [caption, Self.withoutLikes(about)].filter { !$0.isEmpty }
        var longest = captions.max { $0.count < $1.count } ?? ""
        if let comments, !comments.isEmpty { longest += "\n\(comments)" }
        if !spoken.isEmpty { return "\(longest)\n\(spoken)" }
        return isVideo ? longest : (text.count > longest.count ? text : longest)
    }

    static func isVideoSite(_ address: String) -> Bool {
        guard let host = URL(string: address)?.host()?.lowercased() else { return false }
        return host.contains("pinterest.")
            || videoSites.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    private static let videoSites = [
        "tiktok.com", "instagram.com", "youtube.com", "youtu.be", "facebook.com", "fb.watch", "threads.com",
        "threads.net", "x.com", "twitter.com",
    ]

    /// `6,764 likes, 29 comments - rosa on September 29: "Tinga…"` is only about the last part.
    private static func withoutLikes(_ text: String) -> String {
        guard
            let match = text.firstMatch(of: /^[^"“]{0,160}\b(?:likes|comments|Me gusta|comentarios)\b[^"“]{0,160}["“]/)
        else {
            return text
        }
        return String(text[match.range.upperBound...].replacing(/["”]\.?\s*$/, with: ""))
    }

    // MARK: - Reading schema.org

    private static func recipe(in value: Any?) -> [String: Any]? {
        if let list = value as? [Any] { return list.lazy.compactMap { recipe(in: $0) }.first }
        guard let object = value as? [String: Any] else { return nil }
        let types = strings(object["@type"])
        if types.contains(where: { $0.hasSuffix("Recipe") }) { return object }
        // Sorted, so the same page always gives the same recipe.
        return object.sorted { $0.key < $1.key }.lazy.compactMap { recipe(in: $0.value) }.first
    }

    private static func strings(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.flatMap { strings($0) } }
        let text = plain(value)
        return text.isEmpty ? [] : [text]
    }

    private static func steps(_ value: Any?) -> [Step] {
        if let list = value as? [Any] {
            return list.flatMap { steps($0) }
        }
        if let object = value as? [String: Any] {
            if let parts = object["itemListElement"] { return steps(parts) }
            return steps(object["text"] ?? object["name"])
        }
        let lines = plain(value).split(separator: "\n").map(String.init)
        return lines.flatMap(paragraph).map { Step(text: $0) }
    }

    /// A whole recipe in one paragraph is cut into steps of a sentence or two.
    private static func paragraph(_ line: String) -> [String] {
        let text = line.replacing(/^(?:step\s*|paso\s*)?\d{1,2}[.):]\s+/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        guard text.count > 420 else { return text.isEmpty ? [] : [text] }
        var steps: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence?.trimmingCharacters(in: .whitespaces), !sentence.isEmpty else { return }
            if let last = steps.last, last.count + sentence.count < 180 {
                steps[steps.count - 1] = "\(last) \(sentence)"
            } else {
                steps.append(sentence)
            }
        }
        return steps
    }

    /// "4", "Serves 4" or 4. "24 cookies" isn't how many people it feeds.
    private static func servings(_ value: Any?) -> Int? {
        strings(value).lazy.compactMap { text in
            guard let number = text.firstMatch(of: /\d+/).flatMap({ Int($0.output) }), number > 0 else { return nil }
            let isBare = text.allSatisfy { $0.isNumber || $0.isWhitespace }
            let isPeople = text.contains(/serv|people|person|porcion|ración|raciones|portion/.ignoresCase())
            return isBare || isPeople ? number : nil
        }
        .first
    }

    private static func author(_ value: Any?) -> String? {
        if let list = value as? [Any] { return list.lazy.compactMap { author($0) }.first }
        let name = plain((value as? [String: Any])?["name"] ?? value)
        return name.isEmpty || name.count > 40 || name.contains("http") || name.contains("@") ? nil : name
    }

    /// Text without markup: "Salt &amp; pepper<br>" is "Salt & pepper".
    static func plain(_ value: Any?) -> String {
        let text: String
        switch value {
        case let string as String: text = string
        case let number as NSNumber: text = number.stringValue
        default: return ""
        }
        // Entities can be escaped twice, and can hide tags.
        return unescaped(unescaped(text))
            .replacing(/<\s*(?:br|\/p|\/li|\/div)[^>]*>/.ignoresCase(), with: "\n")
            .replacing(/<[^>]+>/, with: "")
            .split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func unescaped(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(#x?[0-9a-fA-F]{1,6}|[a-zA-Z]{2,8}[0-9]{0,2});/) { match in
            let name = String(match.1)
            if name.hasPrefix("#") {
                let isHex = name.lowercased().hasPrefix("#x")
                let code = UInt32(name.dropFirst(isHex ? 2 : 1), radix: isHex ? 16 : 10)
                return code.flatMap(Unicode.Scalar.init).map(String.init) ?? ""
            }
            return entities[name] ?? String(match.0)
        }
    }

    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "deg": "°", "frac12": "½",
        "frac14": "¼", "frac34": "¾", "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘", "ldquo": "“",
        "rdquo": "”", "hellip": "…", "times": "×", "eacute": "é", "aacute": "á", "iacute": "í", "oacute": "ó",
        "uacute": "ú", "ntilde": "ñ", "Eacute": "É", "Ntilde": "Ñ", "uuml": "ü", "egrave": "è", "agrave": "à",
        "ccedil": "ç", "ocirc": "ô", "icirc": "î", "iexcl": "¡", "iquest": "¿",
    ]
}

extension Transcript {
    /// Words that were written, not said: a caption, a page or a photo. Lines stay lines.
    public init(written text: String) {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2000)))
        let words = text.split(separator: "\n", omittingEmptySubsequences: true).flatMap { line in
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            return words.enumerated().map { Word($1 + ($0 == words.count - 1 ? "\n" : ""), at: 0) }
        }
        self.init(words: words, language: recognizer.dominantLanguage?.rawValue ?? "en")
        isWritten = true
    }
}
