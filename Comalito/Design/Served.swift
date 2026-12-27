import ComalitoKit
import SwiftUI

/// A dish somebody cooked: this person's meal, or what somebody else at home shows of theirs.
enum Served: Hashable, Identifiable {
    case mine(MealRecord)
    case theirs(PlateRecord)

    var id: UUID {
        switch self {
        case .mine(let meal): meal.id
        case .theirs(let plate): plate.id
        }
    }

    var recipeID: UUID? {
        switch self {
        case .mine(let meal): meal.recipeID
        case .theirs(let plate): plate.recipeID
        }
    }

    var title: String {
        switch self {
        case .mine(let meal): meal.title
        case .theirs(let plate): plate.title
        }
    }

    var cookedAt: Date {
        switch self {
        case .mine(let meal): meal.cookedAt
        case .theirs(let plate): plate.cookedAt
        }
    }

    var photoID: UUID? {
        switch self {
        case .mine(let meal): meal.photoID
        case .theirs(let plate): plate.photoID
        }
    }

    var crop: PhotoCrop? {
        switch self {
        case .mine(let meal): meal.crop
        case .theirs(let plate): plate.crop
        }
    }

    var rim: Rim {
        switch self {
        case .mine(let meal): meal.rim
        case .theirs(let plate): plate.rim
        }
    }

    /// Only their own. Nobody sees somebody else's.
    var stars: Int? {
        if case .mine(let meal) = self { meal.stars } else { nil }
    }

    /// Nothing for this person's own.
    var cookID: UUID? {
        if case .theirs(let plate) = self { plate.userID } else { nil }
    }

    /// Everyone's, newest first.
    static func all(_ meals: [MealRecord], _ plates: [PlateRecord]) -> [Served] {
        guard !plates.isEmpty else { return meals.map(Served.mine) }
        return (meals.map(Served.mine) + plates.map(Served.theirs)).sorted { $0.cookedAt > $1.cookedAt }
    }
}

extension Library {
    /// "Mamá", or that they left.
    func called(_ id: UUID?) -> String {
        if id == me { return String(localized: "You") }
        return name(of: id) ?? String(localized: "Someone who left")
    }

    /// Everybody at home except this person.
    var others: [PersonRecord] { people.filter { $0.id != me } }

    /// "Mamá and Beto". Nothing for somebody who is alone.
    var othersNames: String? {
        let names = others.compactMap(\.name)
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }
}
