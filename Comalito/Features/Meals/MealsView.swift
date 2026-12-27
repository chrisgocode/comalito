import ComalitoKit
import SwiftData
import SwiftUI

struct MealsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @State private var today = Day()
    @State private var isAdding = false
    @State private var planning: Day?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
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
        .onChange(of: scenePhase) { if scenePhase == .active { today = Day() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Day()
        }
    }

    @ViewBuilder private var cooked: some View {
        if let newest = meals.first {
            NavigationLink(value: newest) { NewestMeal(meal: newest) }.buttonStyle(.plain).padding(.top, 8)
            MealGrid(meals: Array(meals.dropFirst()))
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
                text: "When you cook something, add a photo or just the date. Only you can see your meals."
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
    var meals: [MealRecord]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let months = Dictionary(grouping: meals) {
            Calendar.current.dateInterval(of: .month, for: $0.cookedAt)?.start ?? $0.cookedAt
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(months.keys.sorted(by: >), id: \.self) { month in
                Text(title(month)).type(.section).foregroundStyle(Color.ink)
                    .padding(.top, 24).padding(.bottom, 12)
                    .accessibilityAddTraits(.isHeader)
                if typeSize.isAccessibilitySize {
                    ForEach(months[month] ?? []) { meal in
                        NavigationLink(value: meal) { MealRow(meal: meal) }.buttonStyle(.plain)
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                        ForEach(months[month] ?? []) { meal in
                            NavigationLink(value: meal) { cell(meal) }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func title(_ month: Date) -> String {
        let isThisYear = Calendar.current.isDate(month, equalTo: .now, toGranularity: .year)
        return month.formatted(isThisYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    private func cell(_ meal: MealRecord) -> some View {
        VStack(spacing: 7) {
            Plate(meal, label: meal.photoID == nil ? meal.title : nil, diameter: 108)
            Text(meal.cookedAt.formatted(.dateTime.weekday(.abbreviated).day()))
                .type(.supporting).foregroundStyle(Color.secondaryInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(meal.title), \(meal.cookedAt.formatted(date: .complete, time: .omitted))")
    }
}

/// A meal in a list.
struct MealRow: View {
    var meal: MealRecord

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dish: meal.title).type(.dishName)
                Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Plate(meal, diameter: 64)
        }
        .foregroundStyle(Color.ink)
        .frame(minHeight: 76)
        .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let day = meal.cookedAt.formatted(.dateTime.day().month(.wide))
        return meal.note.isEmpty ? day : "\(day). “\(meal.note)”"
    }
}

/// Every time one recipe was cooked.
struct RecipeMealsView: View {
    @Query private var meals: [MealRecord]

    init(recipeID: UUID) {
        let id: UUID? = recipeID
        _meals = Query(
            filter: #Predicate { $0.recipeID == id && $0.deletedAt == nil },
            sort: \MealRecord.cookedAt,
            order: .reverse
        )
    }

    var body: some View {
        ScrollView { MealGrid(meals: meals).padding(.horizontal, Space.margin) }
            .background(Color.ground)
            .navigationTitle("Cooked \(meals.count.times)")
            .navigationBarTitleDisplayMode(.inline)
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
