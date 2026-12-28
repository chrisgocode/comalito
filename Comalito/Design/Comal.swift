import ComalitoKit
import SwiftUI

/// The iron itself: dark, round, with a thin lip.
struct Iron: View {
    var diameter: CGFloat

    var body: some View {
        Circle()
            .fill(Color.iron)
            .strokeBorder(Color.lip, lineWidth: max(2, diameter * 0.022))
            .frame(width: diameter, height: diameter)
    }
}

/// A recipe in a list: its comal with the latest plate, or its first letter if it was never cooked.
struct Comal: View {
    var meal: MealRecord?
    var title: String
    var diameter: CGFloat = 108
    /// How much is off the right edge, so the letter sits in the middle of what shows.
    var hidden: CGFloat = 0

    var body: some View {
        ZStack {
            Iron(diameter: diameter)
            if let meal {
                Plate(meal, diameter: diameter * 0.82)
            } else {
                Text(title.prefix(1).localizedUppercase)
                    .font(.system(size: diameter * 0.37, weight: .semibold).width(.expanded))
                    .foregroundStyle(Color.onIron)
                    .offset(x: -hidden / 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Every time a recipe was cooked, stacked where they always were.
struct ComalPile: View {
    /// Newest first.
    var meals: [MealRecord]
    var recipeID: UUID
    var diameter: CGFloat = 240

    var body: some View {
        let shown = Array(meals.prefix(12))
        let plate = diameter * Self.share(shown.count)
        ZStack {
            Iron(diameter: diameter)
            ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { index, meal in
                Plate(meal, label: label(meal, isNewest: index == 0), diameter: plate)
                    .padding(2)
                    .background(Color.iron, in: .circle)
                    .offset(offset(index, of: shown.count, plate: plate))
                    .transition(.scale(scale: 1.3).combined(with: .opacity))
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private func label(_ meal: MealRecord, isNewest: Bool) -> String? {
        guard isNewest, meal.photoID == nil else { return nil }
        return meal.cookedAt.formatted(.dateTime.day().month(.abbreviated))
    }

    private static func share(_ count: Int) -> CGFloat {
        switch count {
        case ...1: 0.74
        case 2: 0.60
        case 3: 0.55
        case ...6: 0.49
        case ...9: 0.45
        default: 0.40
        }
    }

    /// The newest is left of the middle. Older ones turn by the golden angle from a start fixed by the recipe,
    /// counted from the oldest, so adding a meal never moves the others.
    private func offset(_ index: Int, of count: Int, plate: CGFloat) -> CGSize {
        if count == 1 { return CGSize(width: -diameter * 0.02, height: 0) }
        if index == 0 { return CGSize(width: -diameter * 0.06, height: diameter * 0.01) }
        let start = Double(recipeID.uuid.0) / 256 * 360
        let turn = Angle.degrees(start + Double(meals.count - index) * 137.5).radians
        let reach = diameter / 2 - plate / 2 - diameter * 0.04
        return CGSize(width: cos(turn) * reach, height: sin(turn) * reach)
    }
}
