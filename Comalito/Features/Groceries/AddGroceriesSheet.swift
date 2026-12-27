import ComalitoKit
import SwiftData
import SwiftUI

/// What a recipe or a week needs, to untick what is in the kitchen already.
struct AddGroceriesSheet: View {
    private enum Source {
        case recipe(RecipeRecord)
        case plans([PlanRecord])
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<GroceryRecord> { $0.deletedAt == nil }) private var listed: [GroceryRecord]
    private let source: Source
    @State private var servings: Int?
    @State private var lines: [GroceryLine] = []
    @State private var chosen: Set<String> = []
    @State private var isReady = false

    init(recipe: RecipeRecord, servings: Int?) {
        source = .recipe(recipe)
        _servings = State(initialValue: servings ?? recipe.content.servings)
    }

    init(plans: [PlanRecord]) { source = .plans(plans.sorted { $0.dayText < $1.dayText }) }

    var body: some View {
        let staples = lines.filter(isStaple)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heading.padding(.bottom, 12)
                    ForEach(lines.filter { !isStaple($0) }) { row($0) }
                    if !staples.isEmpty {
                        SectionTitle("You probably have").padding(.top, 22).padding(.bottom, 4)
                        ForEach(staples) { row($0) }
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 24)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) {
                Button(action: save) {
                    Text(chosen.isEmpty ? "I have everything" : "Add \(chosen.count.things)")
                        .contentTransition(.numericText())
                }
                .buttonStyle(.primary)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 4)
            }
            .navigationTitle("Add to groceries")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
        .onAppear { if !isReady { start() } }
        .onChange(of: servings) { lines = GroceryLine.lines(items) }
    }

    @ViewBuilder private var heading: some View {
        switch source {
        case .recipe(let recipe):
            VStack(alignment: .leading, spacing: 10) {
                Text(dish: recipe.title).type(.draftName)
                if let count = servings {
                    ServingsStepper(servings: Binding(get: { count }, set: { servings = $0 }))
                }
            }
        case .plans(let plans):
            Text(plans.map(\.title).formatted(.list(type: .and))).type(.supporting)
                .foregroundStyle(Color.secondaryInk)
        }
    }

    private func row(_ line: GroceryLine) -> some View {
        let isChosen = chosen.contains(line.id)
        return GroceryRow(name: line.name, amount: line.amount, detail: detail(line), isChecked: isChosen) {
            if isChosen { chosen.remove(line.id) } else { chosen.insert(line.id) }
        }
    }

    private func detail(_ line: GroceryLine) -> String? {
        if isListed(line) { return String(localized: "On your list already") }
        guard case .plans = source else { return nil }
        return line.recipes.formatted(.list(type: .and))
    }

    private func isStaple(_ line: GroceryLine) -> Bool { line.items.first?.isStaple == true }

    /// For this same recipe. Onions for another one are still needed.
    private func isListed(_ line: GroceryLine) -> Bool {
        guard case .recipe(let recipe) = source else { return false }
        let mine = listed.filter { $0.recipeID == recipe.id && !$0.isChecked }
        return GroceryLine.lines(mine.map(\.item)).contains { $0.id == line.id }
    }

    private var items: [Grocery] {
        switch source {
        case .recipe(let recipe): model.library.groceries(for: recipe, servings: servings)
        case .plans(let plans):
            plans.flatMap { plan in
                plan.recipeID.flatMap { model.library.recipe($0) }
                    .map { model.library.groceries(for: $0, servings: plan.servings, planID: plan.id) } ?? []
            }
        }
    }

    private func start() {
        isReady = true
        lines = GroceryLine.lines(items)
        chosen = Set(lines.filter { !isStaple($0) && !isListed($0) }.map(\.id))
    }

    private func save() {
        let isSaved = model.save {
            try model.library.addGroceries(lines.filter { chosen.contains($0.id) }.flatMap(\.items))
            if case .plans(let plans) = source { try model.library.markPlansShopped(plans.map(\.id)) }
        }
        if isSaved { dismiss() }
    }
}

extension Int {
    /// "1 thing" or "7 things".
    fileprivate var things: String { self == 1 ? String(localized: "1 thing") : String(localized: "\(self) things") }
}
