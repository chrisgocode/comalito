import ComalitoKit
import SwiftUI

/// Photos of public recipes, kept in Caches so the last recipes still have them offline.
extension AppModel {
    func publicPhotos(of recipe: PublicRecipe) -> PhotoLoader {
        let api = session.api
        return PhotoLoader { id, size in
            let file = URL.cachesDirectory.appending(path: "public-\(id.uuidString.lowercased())-\(size.rawValue)")
            if let data = try? Data(contentsOf: file) { return data }
            guard let data = try? await api.recipePhoto(recipe.recipeId, size) else { return nil }
            try? data.write(to: file, options: .atomic)
            return data
        }
    }

    /// The person's own copy, if they made one.
    func copy(of recipe: PublicRecipe, in recipes: [RecipeRecord]) -> RecipeRecord? {
        recipes.first { $0.forkedRecipeID == recipe.recipeId }
    }

    func makeItMine(_ recipe: PublicRecipe) {
        signedIn(for: .makeItMine) { [self] in _ = save { try copy(recipe) } }
    }

    @discardableResult
    func copy(_ recipe: PublicRecipe) throws -> RecipeRecord? {
        let id = UUID()
        let source = Library.ForkSource(
            recipeID: recipe.recipeId,
            versionID: recipe.versionId,
            name: recipe.author.name
        )
        try library.saveRecipe(id, recipe.content, forkedFrom: source)
        return library.recipe(id)
    }

    /// Returns whether it worked. What they shared is gone from the home page at once.
    func block(_ person: UUID) async -> Bool {
        do {
            try await session.api.setBlocked(person, true)
            await feed?.refresh()
            return true
        } catch {
            problem = "That didn’t work. Check your connection and try again."
            return false
        }
    }

    func follow(_ person: Person, _ follows: Bool, then: @escaping () -> Void) {
        signedIn(for: .follow(person.name)) { [self] in
            do {
                try await session.api.setFollowing(person.id, follows)
                then()
            } catch {
                problem = "That didn’t work. Check your connection and try again."
            }
        }
    }
}

struct PublicPlate: View {
    var recipe: PublicRecipe
    var diameter: CGFloat
    @Environment(AppModel.self) private var model

    var body: some View {
        Plate(photoID: recipe.photoId, crop: recipe.crop, rim: recipe.content.rim, diameter: diameter)
            .environment(\.photos, model.publicPhotos(of: recipe))
    }
}

/// Somebody's recipe on their profile.
struct PublicRecipeRow: View {
    var recipe: PublicRecipe
    var mine: RecipeRecord?
    var showsAuthor = true

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                NavigationLink(value: recipe) {
                    VStack(alignment: .leading, spacing: 5) {
                        if showsAuthor { Text(recipe.author.name).type(.supporting).fontWeight(.semibold) }
                        Text(dish: recipe.content.title).type(.draftName)
                        Text(ingredients).type(.supporting).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if let mine {
                    Label(
                        "Yours since \(mine.createdAt.formatted(.dateTime.day().month(.wide)))",
                        systemImage: "checkmark"
                    )
                    .type(.supporting).fontWeight(.semibold).foregroundStyle(Color.herb).frame(minHeight: 34)
                } else if recipe.author.id != model.session.account?.userID {
                    Button("Make it mine") { model.makeItMine(recipe) }
                        .buttonStyle(SmallActionStyle()).padding(.top, 4)
                }
            }
            if !typeSize.isAccessibilitySize {
                NavigationLink(value: recipe) { PublicPlate(recipe: recipe, diameter: 172) }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    .padding(.trailing, -(36 + Space.margin))
            }
        }
        .foregroundStyle(Color.ink)
        .padding(.vertical, 8)
    }

    private var ingredients: String {
        let names = recipe.content.ingredients.prefix(4).map {
            $0.name.split(separator: ",").first.map(String.init) ?? $0.name
        }
        let list = names.joined(separator: ", ")
        return list.prefix(1).localizedUppercase + list.dropFirst()
    }
}

/// Dark capsule, 44 high.
struct SmallActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.button).foregroundStyle(Color.onAction)
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(Color.action, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}
