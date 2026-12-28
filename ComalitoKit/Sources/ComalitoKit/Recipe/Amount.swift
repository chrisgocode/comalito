import Foundation

/// An ingredient amount split into a number and the rest, so it can be scaled. "2 cups" is 2 and "cups".
/// Amounts without a number, like "some", stay as written.
public struct Amount: Hashable, Sendable {
    public var low: Double
    /// Set for a range such as "2–3".
    public var high: Double?
    /// The measuring word, or nothing: "cups", "g", "".
    public var unit: String

    public init(low: Double, high: Double? = nil, unit: String = "") {
        self.low = low
        self.high = high
        self.unit = unit
    }

    public init?(_ text: String) {
        let words = Self.spaced(text).split(separator: " ").map(String.init)
        let keys = words.map { $0 == "–" ? "–" : Words.key($0) }
        guard let (low, used) = SpokenNumber.read(keys[...]), low > 0 else { return nil }
        self.low = low
        var rest = used
        if let separator = keys.dropFirst(rest).first, ["–", "to", "or", "a", "o"].contains(separator),
            let (high, more) = SpokenNumber.read(keys[(rest + 1)...]), high > low
        {
            self.high = high
            rest += 1 + more
        }
        unit = words.dropFirst(rest).joined(separator: " ")
    }

    /// "200g" and "2-3" are written without spaces.
    static func spaced(_ text: String) -> String {
        text.replacing(/(\d)\s*[-–]\s*(\d)/) { "\($0.1) – \($0.2)" }
            .replacing(/([\d¼½¾⅓⅔⅛⅜⅝⅞])([a-zA-Z]+)/) { "\($0.1) \($0.2)" }
    }

    /// The number alone, with kitchen fractions: "1½", "2–3".
    public var number: String {
        let low = Self.format(low, metric: isMetric)
        guard let high else { return low }
        return "\(low)–\(Self.format(high, metric: isMetric))"
    }

    public var text: String {
        let word = Self.agree(unit, with: high ?? low)
        return word.isEmpty ? number : "\(number) \(word)"
    }

    public func scaled(by factor: Double) -> Amount {
        Amount(low: low * factor, high: high.map { $0 * factor }, unit: unit)
    }

    /// The next sensible amount up or down, for a stepper. Never reaches zero.
    public func stepped(up: Bool) -> Amount {
        let size: Double
        if isMetric {
            size = low >= 250 ? 50 : low >= 50 ? 25 : 5
        } else if unit.isEmpty {
            size = low == low.rounded() && (low > 1 || up) ? 1 : 0.5
        } else {
            size = up ? (low < 1 ? 0.25 : low < 4 ? 0.5 : 1) : (low <= 0.5 ? 0.25 : low <= 4 ? 0.5 : 1)
        }
        let next = low + (up ? size : -size)
        return Amount(low: next > 0 ? next : low, unit: unit)
    }

    /// `text` tidied for display: "1/2 cup" becomes "½ cup". Anything without a number is unchanged.
    public static func display(_ text: String, scaledBy factor: Double = 1) -> String {
        guard let amount = Amount(text) else { return text }
        return amount.scaled(by: factor).text
    }

    private var isMetric: Bool { ["g", "gr", "gram", "gramo", "ml", "kg", "l"].contains(Words.stem(unit)) }

    static func format(_ value: Double, metric: Bool = false) -> String {
        if metric, value >= 10 { return String(Int(value.rounded())) }
        let whole = value.rounded(.down)
        let part = value - whole
        // Above ten, nobody measures an eighth.
        let choices = SpokenNumber.glyphs.filter { value < 10 || $0.value == 0.5 }
        let nearest = choices.min { abs($0.value - part) < abs($1.value - part) }
        let toWhole = min(part, 1 - part)
        if let nearest, abs(nearest.value - part) < toWhole {
            return whole == 0 ? String(nearest.key) : "\(Int(whole))\(nearest.key)"
        }
        let rounded = Int(value.rounded())
        return rounded == 0 ? "⅛" : String(rounded)
    }

    private static let plurals: [String: String] = [
        "cup": "cups", "tablespoon": "tablespoons", "teaspoon": "teaspoons", "pound": "pounds", "ounce": "ounces",
        "clove": "cloves", "can": "cans", "ear": "ears", "sprig": "sprigs", "stick": "sticks", "slice": "slices",
        "bunch": "bunches", "pinch": "pinches", "handful": "handfuls", "quart": "quarts", "taza": "tazas",
        "cucharada": "cucharadas", "cucharadita": "cucharaditas", "diente": "dientes", "lata": "latas", "rama": "ramas",
        "gallon": "gallons", "pint": "pints", "head": "heads", "stalk": "stalks", "package": "packages", "bag": "bags",
        "bottle": "bottles", "jar": "jars", "box": "boxes", "loaf": "loaves", "wedge": "wedges", "manojo": "manojos",
        "cabeza": "cabezas", "barra": "barras", "paquete": "paquetes", "sobre": "sobres", "rebanada": "rebanadas",
        "bolsa": "bolsas", "frasco": "frascos", "botella": "botellas", "libra": "libras", "kilo": "kilos",
        "pizca": "pizcas", "litro": "litros",
    ]
    private static let singulars = Dictionary(uniqueKeysWithValues: plurals.map { ($0.value, $0.key) })

    private static func agree(_ unit: String, with value: Double) -> String {
        (value > 1 ? plurals[unit] : singulars[unit]) ?? unit
    }
}
