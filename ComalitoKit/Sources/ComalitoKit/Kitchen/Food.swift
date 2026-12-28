import Foundation
import Synchronization

/// What was worked out from a text, so that it's done once. A list is put together on every redraw, from the same few
/// hundred names and amounts.
final class Remembered<Value: Sendable>: Sendable {
    private let values = Mutex<[String: Value]>([:])

    func value(for text: String, _ make: () -> Value) -> Value {
        if let found = values.withLock({ $0[text] }) { return found }
        let made = make()
        values.withLock {
            // Far more than one list needs. Starting over is cheaper than keeping track of age.
            if $0.count >= 4000 { $0.removeAll(keepingCapacity: true) }
            $0[text] = made
        }
        return made
    }
}

/// A food as a shop sells it, whatever a recipe calls it.
struct Food: Sendable {
    /// A name in the form that suits the amount.
    struct Name: Sendable {
        var one: String
        var several: String

        func callAsFunction(_ count: Double?) -> String { count.map { $0 <= 1 } == true ? one : several }
    }

    struct Pack: Sendable {
        var name: Name
        var spanish: Name
        /// In pieces, or in millilitres for what isn't bought by the piece.
        var holds: Double
        /// Nobody sells half a can, but half a stick of butter is fine.
        var step: Double
    }

    var id: String
    var name: Name
    var spanish: Name
    var isCounted = false
    var pieceGrams: Double?
    var pieceMillilitres: Double?
    var pieceName: Name?
    var spanishPieceName: Name?
    var cupGrams: Double?
    var pack: Pack?
    var units: [String: Double] = [:]
    /// Weight wins over number when recipes disagree.
    var isWeighed = false
    var isHerb = false
    var isSpice = false
    /// In a can or a carton anyway, so one from a can isn't another thing.
    var isOnShelf = false
}

/// What a name on the list means.
struct FoodName: Sendable {
    /// Comes out of a whole one, so two recipes' worth of it may need fewer than it seems.
    struct Part: Sendable {
        var name: String
        var millilitres: Double?
        /// More than this many is a carton, not a squeezed orange.
        var most: Double
    }

    var id: String
    var food: Food?
    var part: Part?
    /// Three cups of cooked rice are one of rice.
    var swells = 1.0
    /// Words that narrow it down: "unsalted".
    var kinds: Set<String> = []
    var isSpanish = false
    var isFresh = false
    var isCanned = false
    /// "Juice of 2 lemons".
    var count: Double?

    // MARK: - Reading

    private static let known = Remembered<FoodName>()

    static func of(_ name: String) -> FoodName { known.value(for: name) { read(name) } }

    private static func read(_ name: String) -> FoodName {
        var words = words(in: name)
        var result = FoodName(id: "")
        if words.count > 2, let at = words.dropFirst().firstIndex(where: { SpokenNumber.read([$0]) != nil }),
            at < words.count - 1
        {
            result.count = SpokenNumber.read([words[at]])?.value
            words.remove(at: at)
        }
        words.removeAll { $0.first?.isNumber == true && !$0.hasSuffix("%") }
        result.isFresh = !fresh.isDisjoint(with: words)
        result.isCanned = !canned.isDisjoint(with: words)
        words.removeAll(where: canned.contains)
        // "Vegetable or canola oil", "butter or oil": either will do.
        if let or = words.firstIndex(where: { $0 == "or" || $0 == "o" || $0 == "u" }), or > 0, or < words.count - 1 {
            let first = Array(words[..<or])
            words = match(first) == nil && match(first + words.suffix(1)) != nil ? first + words.suffix(1) : first
        }
        // Fresh oregano is a plant, not the jar.
        let found = match(words).flatMap { found in
            result.isFresh && Lexicon.shared.foods[found.entry.food]?.isSpice == true ? nil : found
        }
        guard let found else {
            // Nothing in the table. Say it plainly, with what narrows it down kept apart.
            let plain = words.filter { !noise.contains($0) && !kinds.contains($0) }
            let bare = without(cuts: plain)
            result.kinds = Set(words.filter { kinds.contains($0) })
            result.id = (bare.isEmpty ? words : bare).joined(separator: " ")
            if result.isFresh, Lexicon.shared.entries[result.id] != nil { result.id = "fresh \(result.id)" }
            result.isSpanish = name.contains(/\bde\b/)
            return result
        }
        result.id = found.entry.food
        result.food = Lexicon.shared.foods[found.entry.food]
        result.part = found.entry.part
        result.swells = found.entry.swells
        result.kinds = found.kinds
        result.isSpanish = found.entry.isSpanish
        return result
    }

    /// Only a whole name counts, so an egg noodle is never an egg. Words that change nothing are taken away step by
    /// step, because some of them do matter for some foods: crushed tomatoes come in a can.
    private static func match(_ words: [String]) -> (entry: Lexicon.Entry, kinds: Set<String>)? {
        func look(_ words: [String], _ kinds: Set<String>) -> (Lexicon.Entry, Set<String>)? {
            Lexicon.shared.entries[words.joined(separator: " ")].map { ($0, kinds.union($0.kinds)) }
        }
        if let found = look(words, []) { return found }
        let quiet = words.filter { !noise.contains($0) }
        if let found = look(quiet, []) { return found }
        let general = Set(quiet.filter { kinds.contains($0) })
        let plain = quiet.filter { !kinds.contains($0) }
        return look(plain, general) ?? look(without(cuts: plain), general)
    }

    private static func without(cuts words: [String]) -> [String] { words.filter { !cuts.contains($0) } }

    // MARK: - Words

    static func words(in name: String) -> [String] {
        let text = name.contains("(") ? name.replacing(/\s*\([^)]*\)/, with: "") : name
        return words(only: text.contains(",") ? head(of: text).head : text)
    }

    private static func words(only text: String) -> [String] {
        var words: [String] = []
        for part in text.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "/" || $0 == "–" }) {
            let isShare = part.last == "%"
            let stem = Words.stem(part)
            guard !stem.isEmpty, !small.contains(stem) else { continue }
            words.append(isShare ? stem + "%" : same[stem] ?? stem)
            // Two words that are one idea: "bone in", "low sodium".
            if words.count > 1, let pair = pairs["\(words[words.count - 2]) \(words[words.count - 1])"] {
                words.removeLast(2)
                words.append(pair)
            }
        }
        return words
    }

    /// What comes after a comma says how to prepare it, except in "boneless, skinless chicken".
    static func head(of name: String) -> (head: String, rest: String) {
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let count = parts.prefix { part in
            words(only: part).allSatisfy { kinds.contains($0) || noise.contains($0) || cuts.contains($0) }
        }
        .count
        guard count < parts.count else { return (parts.first ?? name, parts.dropFirst().joined(separator: ", ")) }
        return (parts[...count].joined(separator: " "), parts[(count + 1)...].joined(separator: ", "))
    }

    private static let small: Set<String> = [
        "of", "from", "the", "a", "an", "and", "de", "del", "la", "el", "los", "las", "y", "en", "e",
    ]
    private static let same = [
        "chily": "chile", "chilli": "chile", "chilly": "chile", "chili": "chile", "yoghurt": "yogurt", "leave": "leaf",
        "enlatada": "enlatado", "molida": "molido", "seca": "seco", "loave": "loaf", "halve": "half",
    ]
    private static let pairs = [
        "bone in": "bonein", "con hueso": "bonein", "sin hueso": "boneless", "sin piel": "skinless",
        "skin on": "skinon",
        "con piel": "skinon", "sin sal": "unsalted", "con sal": "salted", "low sodium": "lowsodium",
        "reduced sodium": "lowsodium", "less sodium": "lowsodium", "bajo sodio": "lowsodium", "low salt": "lowsodium",
        "full fat": "fullfat", "low fat": "lowfat", "reduced fat": "lowfat", "fat free": "nonfat", "non fat": "nonfat",
        "extra virgin": "virgin", "virgen extra": "virgin", "extra virgen": "virgin", "extra large": "large",
        "room temperature": "fresh", "sin azucar": "unsweetened", "good quality": "fresh", "high quality": "fresh",
        "free range": "fresh", "grass fed": "fresh", "half half": "halfhalf",
    ]
    /// These narrow any food down. "Boneless" and "bone-in" are two things to buy.
    private static let kinds: Set<String> = [
        "bonein", "boneless", "skinless", "skinon", "unsalted", "salted", "lowsodium", "fullfat", "lowfat", "nonfat",
        "virgin", "unsweetened", "sweetened", "lean",
    ]
    private static let noise: Set<String> = [
        "fresh", "freshly", "large", "medium", "small", "big", "extra", "ripe", "whole", "organic", "raw", "uncooked",
        "good", "quality", "cold", "warm", "chilled", "frio", "fria", "about", "approximately", "additional", "some",
        "piece", "heaping", "scant", "level",
        "optional", "fresco", "fresca", "grande", "mediano", "mediana", "chico", "chica", "maduro", "madura",
        "pequeno", "pequena", "organico", "organica", "crudo", "cruda", "entero", "entera",
    ]
    /// Ways to cut or handle it, which a shop doesn't ask about.
    private static let cuts: Set<String> = Grocery.cuts.union([
        "crushed", "smashed", "shredded", "crumbled", "julienned", "halved", "quartered", "trimmed", "rinsed",
        "drained",
        "seeded", "deseeded", "deveined", "pitted", "washed", "pressed", "thawed", "juiced", "zested", "separated",
        "torn", "pounded", "mashed", "cored", "stemmed", "chunk", "cube", "bite", "size", "sized", "thin", "thick",
        "finely", "desmenuzado", "desmenuzada", "deshebrado", "deshebrada", "lavado", "lavada", "batido", "batida",
        "partido", "partida", "machacado", "machacada", "desvenado", "desvenada", "limpio", "limpia", "suave",
    ])
    private static let fresh: Set<String> = ["fresh", "fresco", "fresca", "sprig", "leaf", "hoja", "rama", "ramita"]
    private static let canned: Set<String> = ["canned", "tinned", "enlatado"]
}

/// `FoodTable`, ready to look things up in. Read once, when the first grocery is.
struct Lexicon: Sendable {
    struct Entry: Sendable {
        var food: String
        var part: FoodName.Part?
        var swells = 1.0
        var kinds: Set<String> = []
        var isSpanish = false
    }

    static let shared = Lexicon(FoodTable.text)

    private(set) var foods: [String: Food] = [:]
    private(set) var entries: [String: Entry] = [:]
    /// Mistakes in the table, for its test.
    private(set) var problems: [String] = []

    init(_ table: String) {
        for line in table.split(separator: "\n") {
            add(line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) })
        }
    }

    private mutating func add(_ fields: [String]) {
        let names = Self.pair(fields[0])
        let id = FoodName.words(in: names.0.one).joined(separator: " ")
        var food = Food(id: id, name: names.0, spanish: names.1)
        var kinds: [[String]] = []
        // Names that mean this food only together with a kind: a red pepper, but not pepper.
        var kinded: [String] = []
        var english = [names.0.one, names.0.several]
        var spanish = [names.1.one, names.1.several]
        var others: [(String, Entry)] = []
        for field in fields.dropFirst() {
            let (word, rest) = Self.split(field, at: " ")
            let list = rest.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            switch word {
            case "also": english += list
            case "es": spanish += list
            case "each":
                food.isCounted = true
                for size in rest.split(separator: " ") {
                    if size.hasSuffix("ml") {
                        food.pieceMillilitres = Double(size.dropLast(2))
                    } else {
                        food.pieceGrams = Double(size.dropLast())
                    }
                }
            case "as": (food.pieceName, food.spanishPieceName) = Self.pair(rest)
            case "cup": food.cupGrams = Double(rest.dropLast())
            case "pack":
                let words = rest.split(separator: " ").map(String.init)
                let names = Self.pair(words[0])
                food.pack = .init(
                    name: names.0,
                    spanish: names.1,
                    holds: Double(words[1]) ?? 1,
                    step: words.count > 2 ? Double(words[2]) ?? 1 : 1
                )
            case "units":
                for unit in list {
                    let (name, size) = Self.split(unit, at: ":")
                    food.units[KitchenUnit.key(name)] = Double(size)
                }
            case "kinded": kinded += list
            case "kinds": kinds += list.map(FoodName.words)
            case "part":
                let (head, names) = Self.split(rest, at: ":")
                let words = head.split(separator: " ")
                let millilitres = words.first { $0.hasSuffix("ml") }.flatMap { Double($0.dropLast(2)) }
                let most = words.first { $0.hasPrefix("max") }.flatMap { Double($0.dropFirst(3)) } ?? 12
                let part = FoodName.Part(name: String(words[0]), millilitres: millilitres, most: most)
                for name in names.split(separator: ",") {
                    let isSpanish = name.contains(/yema|clara|jugo|zumo|ralladura|cáscara/)
                    others.append((String(name), Entry(food: id, part: part, isSpanish: isSpanish)))
                }
            case "times":
                let (size, names) = Self.split(rest, at: ":")
                for name in names.split(separator: ",") {
                    let isSpanish = name.contains("cocido")
                    others.append((String(name), Entry(food: id, swells: Double(size) ?? 1, isSpanish: isSpanish)))
                }
            case "herb":
                // Bought by the bunch, which is about a cup once chopped.
                food.isCounted = true
                food.isHerb = true
                food.pieceMillilitres = 240
                food.pieceGrams = 60
                (food.pieceName, food.spanishPieceName) = Self.pair("bunch/bunches/manojo/manojos")
                food.units = ["sprig": 0.05, "leaf": 0.02, "handful": 0.25, "stem": 0.05, "stalk": 0.05, "package": 1]
                english += ["\(names.0.one) leaf", "\(names.0.one) sprig", "sprig \(names.0.one)"]
                spanish += ["hoja de \(names.1.one)", "rama de \(names.1.one)", "ramita de \(names.1.one)"]
            case "spice": food.isSpice = true
            case "shelf": food.isOnShelf = true
            case "weighed": food.isWeighed = true
            default: problems.append("Unknown field: \(field)")
            }
        }
        if food.isSpice {
            english += english.flatMap { ["ground \($0)", "dried \($0)", "dry \($0)", "\($0) powder"] }
            spanish += spanish.flatMap { ["\($0) molido", "\($0) seco", "\($0) en polvo"] }
        }
        foods[id] = food
        if food.isHerb { addDried(food) }
        for name in english { set(name, Entry(food: id)) }
        for name in spanish where !name.isEmpty { set(name, Entry(food: id, isSpanish: true)) }
        for (name, entry) in others { set(name, entry) }
        guard !kinds.isEmpty else { return }
        for name in english + spanish + kinded where !name.isEmpty {
            let words = FoodName.words(in: name)
            let isSpanish = spanish.contains(name) && !english.contains(name)
            for kind in kinds {
                let entry = Entry(food: id, kinds: [kind.joined(separator: " ")], isSpanish: isSpanish)
                for key in [kind + words, words + kind] where entries[key.joined(separator: " ")] == nil {
                    entries[key.joined(separator: " ")] = entry
                }
            }
        }
    }

    /// A jar of dried thyme and a bunch of thyme are two things.
    private mutating func addDried(_ herb: Food) {
        let (name, spanish) = (herb.name.one, herb.spanish.one)
        let dried = Food(
            id: "dried \(herb.id)",
            name: .init(one: "dried \(name)", several: "dried \(name)"),
            spanish: .init(one: "\(spanish) seco", several: "\(spanish) seco"),
            isSpice: true
        )
        foods[dried.id] = dried
        for name in ["dried \(name)", "dry \(name)", "dried \(name) leaf", "ground \(name)"] where herb.id != "cilantro"
        {
            set(name, Entry(food: dried.id))
        }
        for name in ["\(spanish) seco", "\(spanish) seca"] { set(name, Entry(food: dried.id, isSpanish: true)) }
    }

    private mutating func set(_ name: String, _ entry: Entry) {
        let key = FoodName.words(in: name).joined(separator: " ")
        guard !key.isEmpty else { return }
        if let old = entries[key] {
            if old.food != entry.food { problems.append("\(name) is both \(old.food) and \(entry.food)") }
            return
        }
        entries[key] = entry
    }

    /// "clove/cloves/diente/dientes"
    private static func pair(_ text: String) -> (Food.Name, Food.Name) {
        let names = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        func name(_ index: Int) -> Food.Name {
            Food.Name(one: names[index], several: names[index + 1].isEmpty ? names[index] : names[index + 1])
        }
        return (name(0), name(2))
    }

    private static func split(_ text: String, at mark: Character) -> (String, String) {
        guard let at = text.firstIndex(of: mark) else { return (text, "") }
        return (String(text[..<at]), text[text.index(after: at)...].trimmingCharacters(in: .whitespaces))
    }
}
