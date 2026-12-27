import ComalitoKit
import SwiftData
import SwiftUI

/// The days ahead and what is for dinner. A planned dish waits on its comal; once cooked, its plate is there.
struct WeekView: View {
    var today: Day
    var plan: (Day) -> Void

    @Environment(AppModel.self) private var model
    @Query private var plans: [PlanRecord]
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }) private var recipes: [RecipeRecord]
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]
    @Query(filter: #Predicate<PersonRecord> { $0.leftAt == nil }, sort: \PersonRecord.joinedAt)
    private var people: [PersonRecord]
    @State private var showsNextWeek = false
    @State private var filled: [UUID] = []
    @State private var isShopping = false
    @State private var cooked: PlanRecord?

    /// How long a dish nobody marked as cooked is still asked about.
    private static let daysKept = 3

    init(today: Day, plan: @escaping (Day) -> Void) {
        self.today = today
        self.plan = plan
        let first = today.adding(-Self.daysKept).text
        _plans = Query(
            filter: #Predicate { $0.deletedAt == nil && $0.dayText >= first },
            sort: [SortDescriptor(\PlanRecord.dayText), SortDescriptor(\PlanRecord.title)]
        )
        // A day earlier, because it is the start of a day somewhere else.
        let since = today.adding(-Self.daysKept - 1).date
        _plates = Query(filter: #Predicate { $0.cookedAt >= since })
    }

    var body: some View {
        let me = model.library.me
        let titles = Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = Served.all(meals.prefix { Day($0.cookedAt) >= today.adding(-Self.daysKept) }.map(\.self), plates)
        let dishes = plans.map { plan in
            let meal = recent.first { meal in
                Day(meal.cookedAt) == plan.day
                    && (plan.recipeID == nil ? meal.title == plan.title : meal.recipeID == plan.recipeID)
            }
            // Their own meal says it better, and may have been deleted since.
            let other = plan.cookedByID == me ? nil : plan.cookedByID
            return Dish(
                plan: plan,
                recipe: plan.recipeID.flatMap { titles[$0] },
                meal: meal,
                cookedBy: meal.map { $0.cookID ?? me } ?? other
            )
        }
        let byDay = Dictionary(grouping: dishes, by: \.plan.day)
        let missed = (1...Self.daysKept).reversed().map { today.adding(-$0) }
            .filter { byDay[$0]?.contains { !$0.isCooked } == true }
        // Cooked today without a plan.
        let extra = recent.filter { meal in
            Day(meal.cookedAt) == today && !dishes.contains { $0.meal?.id == meal.id }
        }
        let empty = (0..<7).map { today.adding($0) }
            .filter { byDay[$0] == nil && ($0 != today || extra.isEmpty) }
        VStack(alignment: .leading, spacing: 0) {
            if plans.isEmpty {
                Message(
                    title: "What’s for dinner this week?",
                    text: recipes.isEmpty
                        ? "Write down what you’ll cook. Recipes you save can be planned here too."
                        : "Pick from your own recipes, or fill the week with ones you like and haven’t had lately."
                ) {}
                .padding(.top, 8)
            }
            actions(empty: empty).padding(.vertical, 12)
            ForEach(missed) { day in
                DayRow(day: day, today: today) {
                    ForEach((byDay[day] ?? []).filter { !$0.isCooked }) { row($0) }
                }
            }
            ForEach((0..<(showsNextWeek ? 14 : 7)).map { today.adding($0) }) { day in
                DayRow(day: day, today: today) {
                    ForEach(byDay[day] ?? []) { row($0) }
                    if day == today { ForEach(extra) { CookedDish(dish: $0, isShared: people.count > 1) } }
                    if byDay[day] == nil, day != today || extra.isEmpty {
                        Button {
                            plan(day)
                        } label: {
                            Image(systemName: "plus").font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Plan \(day.name(from: today))")
                    }
                }
            }
            if !showsNextWeek {
                Button("Show next week") { withAnimation { showsNextWeek = true } }
                    .buttonStyle(.secondaryFill).padding(.top, 16)
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $isShopping) { AddGroceriesSheet(plans: toShop) }
        .sheet(item: $cooked) { plan in
            MealEditor(
                meal: nil,
                recipe: plan.recipeID.flatMap { model.library.recipe($0) },
                title: plan.title,
                day: plan.day == today ? nil : plan.day
            )
        }
    }

    struct Dish: Identifiable {
        var plan: PlanRecord
        var recipe: RecipeRecord?
        /// This person's meal, or the plate somebody else shows.
        var meal: Served?
        /// Also known when whoever cooked it doesn't show their plate.
        var cookedBy: UUID?
        var id: UUID { plan.id }
        var isCooked: Bool { meal != nil || cookedBy != nil }
    }

    private func row(_ dish: Dish) -> some View {
        PlannedDish(
            dish: dish,
            today: today,
            people: people.count > 1 ? people : [],
            cook: { cooked = dish.plan },
            swap: ideas(1).isEmpty ? nil : { swap(dish.plan) },
            addAnother: { plan(dish.plan.day) }
        )
    }

    // MARK: - Filling and shopping

    private var toShop: [PlanRecord] { plans.filter { $0.day >= today }.shoppable(in: model.library) }

    @ViewBuilder private func actions(empty: [Day]) -> some View {
        let canUndo = filled.contains { id in plans.contains { $0.id == id } }
        let canFill = !empty.isEmpty && !ideas(1).isEmpty
        if canUndo || canFill || !toShop.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(canUndo: canUndo, empty: canFill ? empty : []) }
                VStack(alignment: .leading, spacing: 8) { buttons(canUndo: canUndo, empty: canFill ? empty : []) }
            }
            .buttonStyle(.secondaryFill)
        }
    }

    @ViewBuilder private func buttons(canUndo: Bool, empty: [Day]) -> some View {
        if canUndo {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                withAnimation {
                    _ = model.save { for id in filled { try model.library.removePlan(id) } }
                    filled = []
                }
            }
        } else if !empty.isEmpty {
            Button("Fill the week", systemImage: "shuffle") { fill(empty) }
        }
        if !toShop.isEmpty {
            // The full words wouldn't fit beside Fill the week.
            Button("Groceries", systemImage: "cart") { isShopping = true }
                .accessibilityLabel("Add to groceries")
        }
    }

    private func ideas(_ count: Int) -> [UUID] {
        // What somebody else made lately counts too, without stars.
        let cooked = Dictionary(grouping: Served.all(meals, plates), by: \.recipeID)
        let dinners = recipes.filter { $0.leftHomeAt == nil && WeekIdeas.isDinner($0.title) }.map { recipe in
            WeekIdeas.Dish(
                id: recipe.id,
                rim: recipe.content.rim,
                cooked: (cooked[recipe.id] ?? []).map { ($0.cookedAt, $0.stars) }
            )
        }
        var random = SystemRandomNumberGenerator()
        return WeekIdeas.fill(count, from: dinners, taken: Set(plans.compactMap(\.recipeID)), using: &random)
    }

    private func fill(_ days: [Day]) {
        withAnimation {
            _ = model.save {
                filled = []
                for (day, id) in zip(days, ideas(days.count)) {
                    guard let recipe = model.library.recipe(id) else { continue }
                    filled.append(try model.library.plan(recipe: recipe, on: day))
                }
            }
        }
    }

    private func swap(_ old: PlanRecord) {
        guard let recipe = ideas(1).first.flatMap({ model.library.recipe($0) }) else { return }
        withAnimation {
            _ = model.save {
                let new = try model.library.plan(recipe: recipe, on: old.day)
                try model.library.removePlan(old.id)
                if let index = filled.firstIndex(of: old.id) { filled[index] = new }
            }
        }
    }
}

/// The date beside whatever is on it.
private struct DayRow<Dishes: View>: View {
    var day: Day
    var today: Day
    @ViewBuilder var dishes: Dishes

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout =
            isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(spacing: 0) {
            Rectangle().fill(Color.line).frame(height: 0.5)
            layout {
                VStack(alignment: .leading, spacing: -2) {
                    Text(day == today ? String(localized: "Today") : day.date.formatted(.dateTime.weekday()))
                        .type(.supporting)
                        .foregroundStyle(day == today ? Color.ink : Color.secondaryInk)
                    Text(day.date.formatted(.dateTime.day())).type(.screenTitle)
                }
                .foregroundStyle(day < today ? Color.secondaryInk : Color.ink)
                .frame(width: isLarge ? nil : 60, alignment: .leading)
                .padding(.top, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.name(from: today))
                .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) { dishes }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
        }
    }
}

private struct PlannedDish: View {
    var dish: WeekView.Dish
    var today: Day
    /// Everyone who could cook. Nobody to choose from when one person is alone.
    var people: [PersonRecord]
    var cook: () -> Void
    /// Nothing when there is no other idea.
    var swap: (() -> Void)?
    var addAnother: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isDue: Bool { !dish.isCooked && dish.plan.day <= today }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let recipe = dish.recipe {
                    NavigationLink(value: recipe) { name }.buttonStyle(.plain)
                } else {
                    name
                }
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis").frame(width: 36, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("More for \(dish.plan.title)")
                .padding(.trailing, -8)
            }
            if isDue {
                Button("Cooked it", action: cook).buttonStyle(.secondaryFill).padding(.bottom, 12)
            }
        }
    }

    private var name: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dish: dish.recipe?.title ?? dish.plan.title).type(.dishName)
                if let detail { Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize, dish.recipe != nil || dish.meal != nil {
                Comal(meal: dish.meal, title: dish.plan.title, diameter: 56)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 72)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: String? {
        let me = model.library.me
        if dish.isCooked {
            guard !people.isEmpty else { return String(localized: "Cooked") }
            return dish.cookedBy == me
                ? String(localized: "You cooked it")
                : String(localized: "Cooked by \(model.library.called(dish.cookedBy))")
        }
        if let cook = dish.plan.cookID, people.contains(where: { $0.id == cook }) {
            return cook == me
                ? String(localized: "You cook") : String(localized: "\(model.library.called(cook)) cooks")
        }
        guard let recipe = dish.recipe else { return nil }
        return (dish.plan.servings ?? recipe.content.servings).map { String(localized: "Serves \($0)") }
    }

    /// Not a picker, because its label doesn't show in a menu, and a section around it loses its own.
    private var whoCooks: some View {
        Section("Who cooks on \(dish.plan.day.date.formatted(.dateTime.weekday(.wide)))") {
            // This person first.
            ForEach(people.sorted { first, _ in first.id == model.library.me }) { person in
                Toggle(model.library.called(person.id), isOn: cooks(person.id))
            }
            Toggle("Nobody yet", isOn: cooks(nil))
        }
    }

    private func cooks(_ person: UUID?) -> Binding<Bool> {
        Binding(
            get: { dish.plan.cookID == person },
            set: { _ in _ = model.save { try model.library.setCook(dish.plan.id, person) } }
        )
    }

    @ViewBuilder private var menu: some View {
        if !dish.isCooked {
            if !people.isEmpty { whoCooks }
            if let recipe = dish.recipe, recipe.isMine, !recipe.isAtHome, !people.isEmpty {
                Button("Put in our cookbook", systemImage: "book") {
                    _ = model.save { try model.library.setAtHome([recipe.id], true) }
                }
            }
            if let swap, dish.recipe != nil { Button("Something else", systemImage: "shuffle", action: swap) }
            Menu("Move to", systemImage: "calendar") {
                ForEach((0..<14).map { today.adding($0) }.filter { $0 != dish.plan.day }) { day in
                    Button(day.name(from: today)) {
                        withAnimation { _ = model.save { try model.library.movePlan(dish.plan.id, to: day) } }
                    }
                }
            }
        }
        if dish.plan.day >= today { Button("Plan another", systemImage: "plus", action: addAnother) }
        Button("Remove", systemImage: "trash", role: .destructive) {
            withAnimation { _ = model.save { try model.library.removePlan(dish.plan.id) } }
        }
    }
}

/// Something cooked today that wasn't planned.
private struct CookedDish: View {
    var dish: Served
    var isShared: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch dish {
            case .mine(let meal): NavigationLink(value: meal) { label }
            case .theirs(let plate): NavigationLink(value: Destination.plate(plate.id)) { label }
            }
        }
        .buttonStyle(.plain)
    }

    private var detail: String {
        if let cook = dish.cookID { return String(localized: "Cooked by \(model.library.called(cook))") }
        return isShared ? String(localized: "You cooked it") : String(localized: "Cooked")
    }

    private var label: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dish: dish.title).type(.dishName)
                Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Comal(meal: dish, title: dish.title, diameter: 56).padding(.trailing, 32)
        }
        .padding(.vertical, 8).frame(minHeight: 72).contentShape(.rect)
    }
}

extension Day {
    /// "Today", "Tomorrow", "Monday", then "Monday, 11 January".
    func name(from today: Day) -> String {
        if self == today { return String(localized: "Today") }
        if self == today.adding(1) { return String(localized: "Tomorrow") }
        if self > today, self < today.adding(7) { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
