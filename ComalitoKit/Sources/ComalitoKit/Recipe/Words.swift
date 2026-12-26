import Foundation

/// Compares words the way people do: ignoring case, accents, punctuation and plurals, in English and Spanish.
enum Words {
    static func key(_ word: some StringProtocol) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .alphanumerics.union(.init(charactersIn: "¼½¾⅓⅔⅛⅜⅝⅞£")).inverted)
    }

    static func stem(_ word: some StringProtocol) -> String {
        let key = key(word)
        guard key.count > 3 else { return key }
        if key.hasSuffix("ies"), key.count > 5 { return key.dropLast(3) + "y" }
        if key.hasSuffix("oes") || key.hasSuffix("ches") || key.hasSuffix("shes") { return String(key.dropLast(2)) }
        if key.hasSuffix("les") || key.hasSuffix("nes") || key.hasSuffix("res"), key.count > 6 {
            return String(key.dropLast(2))
        }
        if key.hasSuffix("s"), !key.hasSuffix("ss") { return String(key.dropLast()) }
        return key
    }

    static func stems(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "/" }).map(stem).filter { !$0.isEmpty }
    }

    /// Stems that say something about the food, leaving out articles, sizes and colours.
    static func significant(in text: String) -> [String] {
        stems(in: text).filter { $0.count > 2 && !minor.contains($0) && Double($0) == nil }
    }

    /// Whether two stems are forms of one word: "chop" and "chopped", "pelar" and "pelado".
    static func related(_ first: String, _ second: String) -> Bool {
        if first == second { return true }
        let shared = first.commonPrefix(with: second).count
        return shared >= 4 && shared >= min(first.count, second.count) - 2
    }

    private static let minor: Set<String> = [
        "the", "and", "with", "for", "into", "from", "some", "little", "bit", "about", "large", "small", "medium",
        "big",
        "fresh", "white", "red", "green", "black", "yellow", "ground", "dried", "whole", "long", "grain", "good", "hot",
        "cold", "warm", "bone", "boneless", "con", "del", "los", "las", "una", "uno", "para", "por", "poco", "grande",
        "chico", "chica", "mediano", "fresco", "fresca", "blanco", "blanca", "rojo", "roja", "seco", "seca", "entero",
        "molido", "molida", "caliente", "fria", "frio", "then", "that", "until", "when",
    ]
}
