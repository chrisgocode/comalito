import Foundation

/// A date without a time, the same wherever the phone is: "2026-12-28".
public struct Day: Codable, Comparable, Hashable, Identifiable, Sendable {
    public private(set) var text: String

    public var id: String { text }

    public init(_ date: Date = .now, calendar: Calendar = .current) {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: calendar.timeZone, from: date)
        text = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }

    init(text: String) { self.text = text }

    /// Noon, so that no change of the clock moves it to another day.
    public var date: Date {
        let numbers = text.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return .distantPast }
        let parts = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: 12)
        return Calendar(identifier: .gregorian).date(from: parts) ?? .distantPast
    }

    public func adding(_ days: Int) -> Day {
        Day(Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: date) ?? date)
    }

    public static func < (first: Day, second: Day) -> Bool { first.text < second.text }

    public init(from decoder: any Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// Fills empty days with the cook's own dishes. No model: what they like, haven't had lately, and isn't the same
/// thing every day.
public struct WeekIdeas {
    public struct Dish: Hashable, Sendable {
        public var id: UUID
        public var rim: Rim
        /// When it was cooked, with the stars it got.
        public var cooked: [(date: Date, stars: Int?)]

        public init(id: UUID, rim: Rim, cooked: [(date: Date, stars: Int?)]) {
            self.id = id
            self.rim = rim
            self.cooked = cooked
        }

        public static func == (first: Dish, second: Dish) -> Bool { first.id == second.id }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// One dish for each day, until there are no more. `taken` are already planned.
    public static func fill(
        _ days: Int,
        from dishes: [Dish],
        taken: Set<UUID>,
        now: Date = .now,
        using random: inout some RandomNumberGenerator
    ) -> [UUID] {
        var left = dishes.filter { !taken.contains($0.id) }
        var picked: [Dish] = []
        while picked.count < days, !left.isEmpty {
            let previous = picked.last?.rim
            let scored = left.map { dish in
                var score = score(dish, now: now) + Double.random(in: 0..<1.5, using: &random)
                if dish.rim == previous, dish.rim != .steel { score -= 2 }
                return (dish, score)
            }
            guard let best = scored.max(by: { $0.1 < $1.1 })?.0 else { break }
            picked.append(best)
            left.removeAll { $0 == best }
        }
        return picked.map(\.id)
    }

    /// Whether a dish could be dinner. A salsa or a cake is only planned by hand.
    public static func isDinner(_ title: String) -> Bool {
        // "Pollo en salsa verde" is chicken.
        let dish = title.split(separator: /\s(?:with|in|and|con|en|y)\s/.ignoresCase()).first.map(String.init) ?? title
        return Set(Words.stems(in: dish)).isDisjoint(with: notDinner)
    }

    private static let notDinner: Set<String> = Set(
        """
        salsa sauce dressing marinade vinaigrette gravy dip jam syrup broth stock guacamole frosting icing glaze
        cake cupcake cheesecake cookies brownies muffin scone bread dough pudding tart fudge candy ice sorbet
        smoothie juice lemonade tea coffee cocktail punch granola butter
        aderezo vinagreta marinada adobo caldillo mermelada jarabe galletas pastelito panque flan gelatina helado
        paleta churro buñuelos concha budin cajeta licuado jugo agua limonada atole champurrado horchata cafe ponche
        """
        .split(whereSeparator: \.isWhitespace).map(Words.stem)
    )

    /// Stars count, and so does waiting: nothing for ten days after it was cooked, then more each week.
    private static func score(_ dish: Dish, now: Date) -> Double {
        let stars = dish.cooked.compactMap(\.stars)
        let liking = stars.isEmpty ? 3.5 : Double(stars.reduce(0, +)) / Double(stars.count)
        guard let last = dish.cooked.map(\.date).max() else { return liking }
        let days = now.timeIntervalSince(last) / 86_400
        return liking + (days < 10 ? -6 : min(days / 14, 3))
    }
}
