import ComalitoKit
import SwiftData
import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }, sort: \RecipeRecord.title) private var recipes:
        [RecipeRecord]
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]
    @State private var text = ""
    @State private var friends: [PublicRecipe] = []

    private struct Match: Identifiable {
        var recipe: RecipeRecord
        var detail: String?
        var id: UUID { recipe.id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if text.isEmpty {
                        Text("Search by name, ingredient, notes or who told you.")
                            .type(.body).foregroundStyle(Color.secondaryInk)
                    } else {
                        results
                    }
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, 8)
            }
            .background(Color.ground)
            .navigationTitle("Search")
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: RecipeRecord.self) { RecipeView(recipe: $0) }
            .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
            .navigationDestination(for: PublicRecipe.self) { PublicRecipeView(recipe: $0) }
            .navigationDestination(for: Destination.self) { $0.screen }
        }
        .searchable(text: $text)
        .task(id: text) {
            friends = []
            guard text.count >= 2, model.session.account != nil else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            // Offline, the local results are still there.
            friends = (try? await model.session.api.searchFriendsRecipes(text)) ?? []
        }
    }

    @ViewBuilder private var results: some View {
        let cooked = Dictionary(grouping: Served.all(meals, plates), by: { $0.recipeID })
        let found = recipes.compactMap(match)
        let foundMeals = meals.filter { $0.note.contains(search: text) || $0.title.contains(search: text) }.prefix(20)
        if found.isEmpty, foundMeals.isEmpty, friends.isEmpty {
            Text("Nothing for “\(text)”.").type(.body).foregroundStyle(Color.secondaryInk)
        }
        if !found.isEmpty {
            SectionTitle("Recipes")
            ForEach(found) { match in
                NavigationLink(value: match.recipe) {
                    RecipeRow(recipe: match.recipe, meals: cooked[match.recipe.id] ?? [], detail: match.detail)
                }
                .buttonStyle(.plain)
            }
        }
        if !foundMeals.isEmpty {
            SectionTitle("Meals").padding(.top, 20).padding(.bottom, 8)
            ForEach(foundMeals) { meal in
                NavigationLink(value: meal) { MealRow(dish: .mine(meal)) }.buttonStyle(.plain)
            }
        }
        if !friends.isEmpty {
            SectionTitle("People you follow").padding(.top, 20).padding(.bottom, 8)
            ForEach(friends) { recipe in
                NavigationLink(value: recipe) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dish: recipe.content.title).type(.dishName)
                        Text(recipe.author.name).type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                }
            }
        }
    }

    /// A match outside the name is quoted, so it is clear why it is here.
    private func match(_ recipe: RecipeRecord) -> Match? {
        if recipe.title.contains(search: text) || recipe.from?.contains(search: text) == true {
            return Match(recipe: recipe)
        }
        let content = recipe.content
        if let line = content.ingredients.first(where: { $0.name.contains(search: text) }) {
            return Match(recipe: recipe, detail: [Amount.display(line.amount), line.name].joined(separator: " "))
        }
        if content.notes.contains(search: text) {
            return Match(
                recipe: recipe,
                detail: String(localized: "In the notes: “\(content.notes.excerpt(around: text))”")
            )
        }
        return nil
    }
}

extension String {
    /// Ignores case and accents, so "jamon" finds "jamón".
    func contains(search text: String) -> Bool {
        range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    func excerpt(around text: String) -> String {
        guard let found = range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) else { return self }
        let start = index(found.lowerBound, offsetBy: -18, limitedBy: startIndex) ?? startIndex
        let end = index(found.upperBound, offsetBy: 24, limitedBy: endIndex) ?? endIndex
        return (start == startIndex ? "" : "…") + self[start..<end] + (end == endIndex ? "" : "…")
    }
}
