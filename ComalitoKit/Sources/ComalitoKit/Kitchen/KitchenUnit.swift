import Foundation

/// A measuring word and what it measures.
struct KitchenUnit: Equatable, Sendable {
    enum Measure: Equatable, Sendable {
        /// In millilitres.
        case volume(Double)
        /// In grams.
        case weight(Double)
        /// "Dozen", or no word at all.
        case number(Double)
        /// Too little to count next to a real amount.
        case trace
        /// A can, a bag, a slice.
        case other
    }

    /// Amounts are given back the way they were written.
    enum System: Sendable { case cups, tazas, metric }

    /// The same for "tablespoons", "Tbsp." and "tbs".
    var key: String
    var measure: Measure
    var system: System

    private static let read = Remembered<KitchenUnit>()

    init(_ text: String) {
        self = Self.read.value(for: text) {
            let key = Self.key(text)
            let (measure, system) = Self.known[key] ?? (.other, .cups)
            return KitchenUnit(key: key, measure: measure, system: system)
        }
    }

    private init(key: String, measure: Measure, system: System) {
        self.key = key
        self.measure = measure
        self.system = system
    }

    /// Sizes say nothing about how many: "2 large" eggs are two.
    static func key(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let words = text.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(Words.stem)
            .filter { !$0.isEmpty && !sizes.contains($0) }
        let word = words.joined(separator: " ")
        return same[word] ?? words.first.map { same[$0] ?? $0 } ?? ""
    }

    private static let sizes: Set<String> = [
        "large", "medium", "small", "big", "whole", "heaping", "heaped", "scant", "level", "generous", "extra", "good",
        "grande", "mediano", "mediana", "chico", "chica", "pequeno", "pequena", "entero", "entera", "x", "colmada",
        "rasa", "piece", "pieza", "of", "de",
    ]
    private static let same = [
        "teaspoon": "tsp", "tablespoon": "tbsp", "tb": "tbsp", "tbs": "tbsp", "tbl": "tbsp", "c": "cup", "gram": "g",
        "gramo": "g", "gr": "g", "kilo": "kg", "kilogram": "kg", "kilogramo": "kg", "kgs": "kg", "ounce": "oz",
        "onza": "oz", "pound": "lb", "lbs": "lb", "libra": "lb", "liter": "l", "litre": "l", "litro": "l", "lt": "l",
        "milliliter": "ml", "millilitre": "ml", "mililitro": "ml", "cda": "cucharada", "cdita": "cucharadita",
        "cdta": "cucharadita", "fl oz": "floz", "fluid ounce": "floz", "fl": "floz", "pt": "pint", "qt": "quart",
        "gal": "gallon", "vaso": "taza", "diente": "clove", "lata": "can", "tin": "can", "manojo": "bunch",
        "ramo": "bunch", "ramillete": "bunch", "rebanada": "slice", "cabeza": "head", "barra": "stick",
        "barrita": "stick",
        "paquete": "package", "packet": "package", "pack": "package", "pkg": "package", "pkt": "package",
        "bolsa": "bag",
        "frasco": "jar", "docena": "dozen", "galon": "gallon", "puñado": "handful", "punado": "handful", "hoja": "leaf",
        "leave": "leaf",
        "pizca": "pinch", "gajo": "wedge", "botella": "bottle", "caja": "box", "sobre": "envelope", "trozo": "chunk",
        "ramita": "sprig", "tallo": "stalk", "filete": "fillet", "tira": "strip", "rasher": "slice", "bch": "bunch",
        "loave": "loaf", "inche": "inch", "in": "inch", "centimeter": "cm", "dash": "pinch", "chorrito": "drizzle",
    ]
    private static let known: [String: (Measure, System)] = [
        "tsp": (.volume(5), .cups), "tbsp": (.volume(15), .cups), "cup": (.volume(240), .cups),
        "floz": (.volume(30), .cups), "pint": (.volume(480), .cups), "quart": (.volume(960), .cups),
        "gallon": (.volume(3840), .cups), "cucharadita": (.volume(5), .tazas), "cucharada": (.volume(15), .tazas),
        "taza": (.volume(240), .tazas), "ml": (.volume(1), .metric), "cl": (.volume(10), .metric),
        "dl": (.volume(100), .metric), "l": (.volume(1000), .metric), "mg": (.weight(0.001), .metric),
        "g": (.weight(1), .metric), "kg": (.weight(1000), .metric), "oz": (.weight(28.35), .cups),
        "lb": (.weight(453.6), .cups), "": (.number(1), .cups), "dozen": (.number(12), .cups),
        "pinch": (.trace, .cups), "drizzle": (.trace, .cups), "splash": (.trace, .cups), "drop": (.trace, .cups),
        "sprinkle": (.trace, .cups),
    ]

    /// Small to large, with how much of the smallest each is. The words people measure with every day.
    static func ladder(_ system: System, isWeight: Bool) -> [(unit: String, size: Double)] {
        switch (system, isWeight) {
        case (.cups, false): [("tsp", 5), ("tbsp", 15), ("cup", 240)]
        case (.tazas, false): [("cucharadita", 5), ("cucharada", 15), ("taza", 240)]
        case (.metric, false): [("ml", 1), ("l", 1000)]
        case (.metric, true): [("g", 1), ("kg", 1000)]
        case (_, true): [("oz", 28.35), ("lb", 453.6)]
        }
    }
}

extension Amount {
    /// "1 cup plus 2 tbsp" and "2 cups + 1 can" are two amounts each.
    static func parts(_ text: String) -> [Amount] {
        read.value(for: text) {
            text.split(separator: /\s*\+\s*|\s+plus\s+/).compactMap { Amount(String($0)) }
        }
    }

    private static let read = Remembered<[Amount]>()

    static func + (left: Amount, right: Amount) -> Amount {
        let high = left.high == nil && right.high == nil ? nil : (left.high ?? left.low) + (right.high ?? right.low)
        return Amount(low: left.low + right.low, high: high, unit: left.unit)
    }

    /// Up to the next whole one, or half, or quarter. A little over is not worth another one.
    func roundedUp(to step: Double = 1) -> Amount {
        func up(_ value: Double) -> Double { max(((value / step) - 0.1).rounded(.up), 1) * step }
        let (low, high) = (up(low), high.map(up))
        return Amount(low: low, high: high == low ? nil : high, unit: unit)
    }
}

/// Adds up amounts of one food, however they were measured.
struct Tally {
    /// What was measured one way, in millilitres, grams or pieces.
    private struct Sum {
        var amount: Amount
        var system: KitchenUnit.System
        /// The words that were used.
        var units: Set<String>
        var isConverted = false
    }

    private enum Way: Hashable { case volume, weight, pieces, other(String) }

    private let food: Food?
    private var order: [Way] = []
    private var sums: [Way: Sum] = [:]
    /// What comes out of a whole one, for each recipe. One egg gives a yolk and a white.
    private var parts: [UUID: [String: Amount]] = [:]
    private var usesPack = false
    /// Something was turned into something else, so the amount no longer reads as it was written.
    private(set) var isConverted = false
    private var trace: String?

    init(food: Food?) { self.food = food }

    var isEmpty: Bool { order.isEmpty && parts.isEmpty && trace == nil }

    /// How many whole ones a part takes, or nothing if it can't be said.
    static func wholes(_ amount: Amount, of part: FoodName.Part, times count: Double) -> Amount? {
        let factor: Double
        switch KitchenUnit(amount.unit).measure {
        case .number(let size): factor = size * count
        case .volume(let size):
            guard let one = part.millilitres else { return nil }
            factor = size / one
        case .trace, .weight, .other: return nil
        }
        let whole = amount.scaled(by: factor)
        return whole.low > part.most ? nil : whole
    }

    mutating func add(part: String, _ wholes: Amount, for recipe: UUID) {
        isConverted = true
        let sum = parts[recipe]?[part]
        let wholes = Amount(low: wholes.low, high: wholes.high)
        parts[recipe, default: [:]][part] = sum.map { $0 + wholes } ?? wholes
    }

    mutating func add(_ amount: Amount) {
        let unit = KitchenUnit(amount.unit)
        if let food, food.isCounted {
            if let pieces = pieces(unit, of: food) { return add(amount, .pieces, pieces, unit) }
        } else if let food {
            if let pack = food.pack, unit.key == KitchenUnit.key(pack.name.one) {
                usesPack = true
                return add(amount, .volume, pack.holds, unit)
            }
            if let size = food.units[unit.key] { return add(amount, .volume, size, unit, isConverted: true) }
        }
        switch unit.measure {
        case .volume(let size): add(amount, .volume, size, unit)
        case .weight(let size): add(amount, .weight, size, unit)
        case .number(let size): add(amount, .other(""), size, unit)
        case .trace: trace = trace ?? amount.text
        case .other: add(amount, .other(unit.key), 1, unit)
        }
    }

    private mutating func pieces(_ unit: KitchenUnit, of food: Food) -> Double? {
        if let pack = food.pack, unit.key == KitchenUnit.key(pack.name.one) {
            usesPack = true
            return pack.holds
        }
        if let name = food.pieceName, unit.key == KitchenUnit.key(name.one) { return 1 }
        if let size = food.units[unit.key] {
            isConverted = isConverted || size != 1
            return size
        }
        switch unit.measure {
        case .number(let size):
            // "2 celery" are two bunches, "2 garlic" two heads.
            guard food.pieceName != nil, let pack = food.pack else { return size }
            usesPack = true
            return size * pack.holds
        case .volume(let size):
            guard let one = food.pieceMillilitres else { return nil }
            isConverted = true
            return size / one
        case .weight, .trace, .other: return nil
        }
    }

    private mutating func add(
        _ amount: Amount,
        _ way: Way,
        _ size: Double,
        _ unit: KitchenUnit,
        isConverted: Bool = false
    ) {
        let small = amount.scaled(by: size)
        guard var sum = sums[way] else {
            order.append(way)
            sums[way] = Sum(amount: small, system: unit.system, units: [unit.key], isConverted: isConverted)
            return
        }
        sum.amount = sum.amount + small
        sum.units.insert(unit.key)
        sum.isConverted = sum.isConverted || isConverted
        sums[way] = sum
    }

    // MARK: - Saying it

    /// `count` is how many there are, when it's a number of them.
    mutating func total(spanish: Bool) -> (text: String, count: Double?) {
        addParts()
        mergeWeight()
        var count: Double?
        var texts: [String] = []
        for way in order {
            guard let sum = sums[way] else { continue }
            switch way {
            case .pieces:
                let amount = counted(sum, spanish: spanish)
                if amount.unit.isEmpty { count = amount.high ?? amount.low }
                texts.append(amount.text)
            case .volume, .weight: texts.append(measured(sum, isWeight: way == .weight, spanish: spanish).text)
            case .other: texts.append(sum.amount.text)
            }
        }
        if texts.isEmpty, let trace { texts = [trace] }
        return (texts.joined(separator: " + "), count)
    }

    /// Two yolks and three whites are three eggs. For another recipe they are more eggs: nobody keeps the whites
    /// that long, and one too many is better than one too few.
    private mutating func addParts() {
        for parts in parts.values {
            let whole = parts["whole"]
            guard
                let most = parts.filter({ $0.key != "whole" }).values.max(by: {
                    ($0.high ?? $0.low) < ($1.high ?? $1.low)
                })
            else {
                if let whole { add(whole, .pieces, 1, KitchenUnit("")) }
                continue
            }
            add(whole.map { $0 + most } ?? most, .pieces, 1, KitchenUnit(""))
        }
        parts = [:]
    }

    /// Grams and pieces, or grams and cups, become one amount if it is known what one weighs.
    private mutating func mergeWeight() {
        guard let food, let weight = sums[.weight] else { return }
        let other: Way = food.isCounted ? .pieces : .volume
        let grams = food.isCounted ? food.pieceGrams : food.cupGrams.map { $0 / 240 }
        guard var sum = sums[other], let grams else { return }
        isConverted = true
        // Meat and cheese are sold by weight. For what is measured, what came first says how.
        if food.isWeighed || (!food.isCounted && order.first == .weight) {
            sum = Sum(amount: sum.amount.scaled(by: grams) + weight.amount, system: weight.system, units: weight.units)
            sum.isConverted = true
            sums[.weight] = sum
            order.removeAll { $0 == other }
        } else {
            sum.amount = sum.amount + weight.amount.scaled(by: 1 / grams)
            sum.isConverted = true
            sums[other] = sum
            order.removeAll { $0 == .weight }
        }
    }

    private func counted(_ sum: Sum, spanish: Bool) -> Amount {
        guard let food else { return sum.amount }
        var amount = sum.amount
        // An estimate doesn't need a range as well.
        if isConverted { amount = Amount(low: amount.high ?? amount.low) }
        if usesPack, let pack = food.pack {
            return named(amount.scaled(by: 1 / pack.holds).roundedUp(to: pack.step), spanish ? pack.spanish : pack.name)
        }
        amount = amount.roundedUp()
        guard let name = spanish ? food.spanishPieceName : food.pieceName else {
            return Amount(low: amount.low, high: amount.high)
        }
        return named(amount, name)
    }

    private func named(_ amount: Amount, _ name: Food.Name) -> Amount {
        Amount(low: amount.low, high: amount.high, unit: name(amount.high ?? amount.low))
    }

    private func measured(_ sum: Sum, isWeight: Bool, spanish: Bool) -> Amount {
        if !isWeight, usesPack, let pack = food?.pack {
            return named(
                sum.amount.scaled(by: 1 / pack.holds).roundedUp(to: pack.step),
                spanish ? pack.spanish : pack.name
            )
        }
        let ladder = KitchenUnit.ladder(sum.system, isWeight: isWeight)
        // "1 gallon" and "2 cups" of milk are "1¼ gallons".
        let large = sum.units.subtracting(ladder.map(\.unit)).compactMap { unit -> (unit: String, size: Double)? in
            switch KitchenUnit(unit).measure {
            case .volume(let size) where !isWeight: (unit, size)
            case .weight(let size) where isWeight: (unit, size)
            default: nil
            }
        }
        .max { $0.size < $1.size }
        if let large, large.size > (ladder.last?.size ?? 0) || sum.units.count == 1 {
            let amount = sum.amount.scaled(by: 1 / large.size)
            let rounded = sum.units.count == 1 ? amount : amount.roundedUp(to: 0.25)
            return Amount(low: rounded.low, high: rounded.high, unit: large.unit == "floz" ? "fl oz" : large.unit)
        }
        // The largest unit that still gives a number people measure or weigh: not "1.06 lb".
        let isMixed = sum.isConverted || !sum.units.isSubset(of: ladder.map(\.unit))
        let fits =
            ladder.last { unit, size in
                let count = sum.amount.low / size
                switch unit {
                case "cup", "taza": return count >= 0.249
                case "tbsp", "cucharada": return count >= 0.999
                default:
                    return count >= (isMixed ? 0.97 : 0.999)
                        && (isMixed || abs(count * 4 - (count * 4).rounded()) < 0.01)
                }
            } ?? ladder[0]
        let amount = sum.amount.scaled(by: 1 / fits.size)
        let isRound = isMixed && ["lb", "kg", "l"].contains(fits.unit)
        let rounded = isRound ? amount.roundedUp(to: 0.25) : amount
        return Amount(low: rounded.low, high: rounded.high, unit: fits.unit)
    }
}
