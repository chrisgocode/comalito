import ComalitoKit
import SwiftData
import SwiftUI

/// Chooses a dish for a day: one of the person's recipes, or whatever they type.
struct PlanDishSheet: View {
    var today: Day
    @State private var day: Day

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }, sort: \RecipeRecord.title)
    private var recipes: [RecipeRecord]
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @State private var text = ""

    init(today: Day, day: Day) {
        self.today = today
        _day = State(initialValue: day)
    }

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let cooked = Dictionary(grouping: meals, by: \.recipeID)
        let found = recipes.filter { typed.isEmpty || $0.title.contains(search: typed) }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    FormRow(title: "Day") {
                        Menu {
                            Picker("Day", selection: $day) {
                                ForEach((0..<14).map { today.adding($0) }) { Text($0.name(from: today)).tag($0) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(day.name(from: today))
                                Image(systemName: "chevron.up.chevron.down").font(.footnote)
                                    .foregroundStyle(Color.secondaryInk)
                            }
                            .foregroundStyle(Color.ink).frame(minHeight: 44)
                        }
                    }
                    TextField("Search, or type anything", text: $text, prompt: .hint("Search, or type anything"))
                        .type(.body).tint(Color.live)
                        .submitLabel(.done)
                        .padding(14)
                        .background(Color.fill, in: .rect(cornerRadius: 10))
                        .padding(.vertical, 14)
                    if !typed.isEmpty, !found.contains(where: { $0.title.lowercased() == typed.lowercased() }) {
                        Button {
                            save { try model.library.plan(title: typed, on: day) }
                        } label: {
                            Label("Plan “\(typed)”", systemImage: "plus").type(.button)
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(found) { recipe in
                        let last = cooked[recipe.id]?.first
                        Button {
                            save { try model.library.plan(recipe: recipe, on: day) }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(dish: recipe.title).type(.dishName)
                                    Text(last.map { "Last cooked \($0.cookedAt.dayAndMonth)" } ?? "Not cooked yet")
                                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Comal(meal: last.map(Served.mine), title: recipe.title, diameter: 56)
                            }
                            .padding(.vertical, 6).frame(minHeight: 68).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.ground)
            .navigationTitle("Plan a meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
    }

    private func save(_ plan: () throws -> UUID) {
        if model.save({ _ = try plan() }) { dismiss() }
    }
}

/// Chooses a day for a recipe.
struct PlanDaySheet: View {
    var title: String
    var servings: Int?
    /// Somebody else's recipe becomes this person's own only once a day is chosen.
    var recipe: () throws -> RecipeRecord?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<PlanRecord> { $0.deletedAt == nil }) private var plans: [PlanRecord]

    var body: some View {
        let today = Day()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(dish: title).type(.draftName).padding(.bottom, 12)
                    ForEach((0..<14).map { today.adding($0) }) { day in
                        let there = plans.filter { $0.day == day }.map(\.title)
                        Button {
                            let isSaved = model.save {
                                guard let recipe = try recipe() else { return }
                                try model.library.plan(recipe: recipe, on: day, servings: servings)
                            }
                            if isSaved { dismiss() }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(day.name(from: today)).type(.body)
                                if !there.isEmpty {
                                    Text(there.formatted(.list(type: .and))).type(.supporting)
                                        .foregroundStyle(Color.secondaryInk)
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(Color.line).frame(height: 0.5)
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .navigationTitle("Plan it for")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentsMessages()
    }
}

extension Date {
    var dayAndMonth: String { formatted(.dateTime.day().month(.wide)) }
}
