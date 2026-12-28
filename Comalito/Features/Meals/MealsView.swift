import ComalitoKit
import SwiftData
import SwiftUI

struct MealsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @Query private var households: [HouseholdRecord]
    @State private var today = Day()
    @State private var isAdding = false
    @State private var planning: Day?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HouseholdName().padding(.leading, -5).padding(.top, -8).padding(.bottom, 10)
                    Picker("Show", selection: $model.mealsPage) {
                        Text("This week").tag(AppModel.MealsPage.week)
                        Text("Cooked").tag(AppModel.MealsPage.cooked)
                    }
                    .pickerStyle(.segmented)
                    .padding(.bottom, 6)
                    switch model.mealsPage {
                    case .week: WeekView(today: today) { planning = $0 }
                    case .cooked: cooked
                    }
                }
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 24)
            }
            .talkBar()
            .background(Color.ground)
            .navigationTitle("Meals")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    switch model.mealsPage {
                    case .week: Button("Plan a meal", systemImage: "plus") { planning = today }
                    case .cooked: Button("Add a meal", systemImage: "plus") { isAdding = true }
                    }
                }
            }
            .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
            .navigationDestination(for: RecipeRecord.self) { RecipeView(recipe: $0) }
            .navigationDestination(for: Destination.self) { $0.screen }
        }
        .sheet(isPresented: $isAdding) { MealEditor(meal: nil, recipe: nil) }
        .sheet(item: $planning) { PlanDishSheet(today: today, day: $0) }
        .task(id: households.isEmpty) { if !households.isEmpty { await model.session.sync?.followHome() } }
        .onChange(of: scenePhase) { if scenePhase == .active { today = Day() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Day()
        }
    }

    @ViewBuilder private var cooked: some View {
        if let newest = meals.first {
            NavigationLink(value: newest) { NewestMeal(meal: newest) }.buttonStyle(.plain).padding(.top, 8)
            MealGrid(dishes: meals.dropFirst().map(Served.mine))
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 28) {
            if !typeSize.isAccessibilitySize {
                Plate(rim: .tomato, diameter: 250)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, -56)
            }
            Message(
                title: "Nothing cooked yet",
                text: households.isEmpty
                    ? "When you cook something, add a photo or just the date. You decide who sees it."
                    : "When you cook something, add a photo or just the date."
            ) {
                Button("Add a meal") { isAdding = true }.buttonStyle(.primary).padding(.top, 8)
            }
        }
    }
}

private struct NewestMeal: View {
    var meal: MealRecord
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if typeSize.isAccessibilitySize {
                date
            } else {
                ZStack(alignment: .bottomLeading) {
                    Plate(meal, diameter: 226)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, -(28 + Space.margin))
                    date
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(dish: meal.title).type(.draftName).multilineTextAlignment(.leading)
                if let stars = meal.stars { Stars(count: stars) }
                if !meal.note.isEmpty { Text(meal.note).type(.supporting).multilineTextAlignment(.leading) }
            }
        }
        .foregroundStyle(Color.ink)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var date: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(meal.cookedAt.formatted(.dateTime.day())).type(.mealDate)
            Text(meal.cookedAt.formatted(.dateTime.weekday(.wide))).type(.supporting)
            Text(meal.cookedAt.formatted(.dateTime.month(.wide))).type(.supporting)
        }
        .foregroundStyle(Color.ink)
    }
}

/// Meals by month, three across, without empty days.
struct MealGrid: View {
    /// Newest first.
    var dishes: [Served]
    /// Whose each one is.
    var showsCooks = false

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let months = Dictionary(grouping: dishes) {
            Calendar.current.dateInterval(of: .month, for: $0.cookedAt)?.start ?? $0.cookedAt
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(months.keys.sorted(by: >), id: \.self) { month in
                Text(title(month)).type(.section).foregroundStyle(Color.ink)
                    .padding(.top, 24).padding(.bottom, 12)
                    .accessibilityAddTraits(.isHeader)
                if typeSize.isAccessibilitySize {
                    ForEach(months[month] ?? []) { dish in
                        link(dish) { MealRow(dish: dish, cook: showsCooks ? model.library.called(cook(dish)) : nil) }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                        ForEach(months[month] ?? []) { dish in link(dish) { cell(dish) } }
                    }
                }
            }
        }
    }

    private func cook(_ dish: Served) -> UUID? { dish.cookID ?? model.library.me }

    @ViewBuilder private func link(_ dish: Served, @ViewBuilder label: () -> some View) -> some View {
        switch dish {
        case .mine(let meal): NavigationLink(value: meal, label: label).buttonStyle(.plain)
        case .theirs(let plate):
            NavigationLink(value: Destination.plate(plate.id), label: label).buttonStyle(.plain)
        }
    }

    private func title(_ month: Date) -> String {
        let isThisYear = Calendar.current.isDate(month, equalTo: .now, toGranularity: .year)
        return month.formatted(isThisYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    private func cell(_ dish: Served) -> some View {
        let cook = model.library.called(cook(dish))
        return VStack(spacing: 7) {
            Plate(dish, label: dish.photoID == nil ? dish.title : nil, diameter: 108)
            VStack(spacing: 1) {
                if showsCooks { Text(cook).fontWeight(.semibold).foregroundStyle(Color.ink).lineLimit(1) }
                Text(dish.cookedAt.formatted(.dateTime.weekday(.abbreviated).day())).foregroundStyle(Color.secondaryInk)
            }
            .type(.supporting)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [
                dish.title, showsCooks ? cook : nil,
                dish.cookedAt.formatted(date: .complete, time: .omitted),
            ].compactMap(\.self).joined(separator: ", ")
        )
    }
}

/// A meal in a list.
struct MealRow: View {
    var dish: Served
    /// Who made it, when that isn't obvious.
    var cook: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dish: dish.title).type(.dishName)
                Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Plate(dish, diameter: 64)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 76)
        .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let day = dish.cookedAt.formatted(.dateTime.day().month(.wide))
        let when = cook.map { "\($0), \(day)" } ?? day
        guard case .mine(let meal) = dish, !meal.note.isEmpty else { return when }
        return "\(when). “\(meal.note)”"
    }
}

/// Every time one recipe was cooked, by anybody at home.
struct RecipeMealsView: View {
    @Query private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]

    init(recipeID: UUID) {
        let id: UUID? = recipeID
        _meals = Query(
            filter: #Predicate { $0.recipeID == id && $0.deletedAt == nil },
            sort: \MealRecord.cookedAt,
            order: .reverse
        )
        _plates = Query(filter: #Predicate { $0.recipeID == recipeID })
    }

    var body: some View {
        let dishes = Served.all(meals, plates)
        ScrollView {
            MealGrid(dishes: dishes, showsCooks: !plates.isEmpty)
                .padding(.horizontal, Space.margin).padding(.bottom, 24)
        }
        .background(Color.ground)
        .navigationTitle("Cooked \(dishes.count.times)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What somebody else at home shows of a meal: the photo, the day and their name.
struct PlateView: View {
    @Environment(AppModel.self) private var model
    @Query private var plates: [PlateRecord]

    init(id: UUID) { _plates = Query(filter: #Predicate { $0.id == id }) }

    var body: some View {
        ScrollView {
            if let plate = plates.first {
                VStack(alignment: .leading, spacing: 14) {
                    Plate(.theirs(plate), diameter: 310).frame(maxWidth: .infinity).padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dish: plate.title).type(.screenTitle).accessibilityAddTraits(.isHeader)
                        Text("Cooked by \(model.library.called(plate.userID))").type(.body)
                        Text(plate.cookedAt.formatted(date: .complete, time: .omitted))
                            .type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    if let recipe = model.library.recipe(plate.recipeID), recipe.deletedAt == nil {
                        NavigationLink(value: recipe) { Text("Open the recipe") }.buttonStyle(.secondaryFill)
                    }
                }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.margin)
            } else {
                Message(title: "It isn’t shown any more", text: "Whoever cooked it took it back.") {}
                    .padding(Space.margin)
            }
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}

/// Outlined until it is given, so the difference is more than a shade.
struct Star: View {
    var isGiven: Bool

    var body: some View {
        Image(systemName: isGiven ? "star.fill" : "star")
            .foregroundStyle(isGiven ? Color.ink : Color.secondaryInk)
    }
}

struct Stars: View {
    var count: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...5, id: \.self) { star in
                Star(isGiven: star <= count).font(.footnote)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(count) of 5 stars")
    }
}

struct MealView: View {
    var meal: MealRecord

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var isDeleting = false

    /// Who sees it, and the way to what they said.
    @ViewBuilder private var sharing: some View {
        if let status = meal.sharing.status {
            StatusBox(icon: status.icon, title: status.title, text: status.text) {
                if case .refused = meal.sharing {
                    Button("Edit") { isEditing = true }.buttonStyle(.box).padding(.top, 8)
                }
            }
        }
        if !meal.caption.isEmpty { Text("“\(meal.caption)”").type(.body) }
        if meal.audience == .home || meal.audience == .followers, model.feed != nil {
            NavigationLink(value: Destination.post(meal.id)) { Text("Likes and replies") }.buttonStyle(.secondaryFill)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Plate(meal, diameter: 310).frame(maxWidth: .infinity).padding(.bottom, 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(dish: meal.title).type(.screenTitle).accessibilityAddTraits(.isHeader)
                    Text(meal.cookedAt.formatted(date: .complete, time: .omitted))
                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                if let stars = meal.stars { Stars(count: stars) }
                if !meal.note.isEmpty { Text(meal.note).type(.body) }
                sharing
                if let recipe = meal.recipeID.flatMap({ model.library.recipe($0) }), recipe.deletedAt == nil {
                    NavigationLink(value: recipe) { Text("Open the recipe") }.buttonStyle(.secondaryFill)
                }
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.margin)
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Edit") { isEditing = true }
                Menu("More", systemImage: "ellipsis") {
                    Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                }
                .confirmationDialog("Delete this meal?", isPresented: $isDeleting, titleVisibility: .visible) {
                    Button("Delete meal", role: .destructive) {
                        if model.save({ try model.library.deleteMeal(meal.id) }) { dismiss() }
                    }
                } message: {
                    Text("Its photo is deleted too. The recipe stays.")
                }
            }
        }
        .sheet(isPresented: $isEditing) { MealEditor(meal: meal, recipe: nil) }
    }
}
