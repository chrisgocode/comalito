import Foundation
import SwiftData

extension Library {
    private struct Export: Encodable {
        struct Recipe: Encodable {
            var id: UUID
            var recipe: RecipeContent
            var recording: String?
            var createdAt: Date
            var updatedAt: Date
            var changes: [Change]
        }

        struct Change: Encodable {
            var what: String
            var old: String?
            var new: String?
            var why: String?
            var date: Date
        }

        struct Meal: Encodable {
            var dish: String
            var recipeID: UUID?
            var cookedAt: Date
            var stars: Int?
            var note: String
            /// What it said to whoever could see it.
            var caption: String?
            var photo: String?
        }

        struct Planned: Encodable {
            var day: Day
            var dish: String
            var recipeID: UUID?
            var servings: Int?
        }

        struct ToBuy: Encodable {
            var name: String
            var amount: String
            var isBought: Bool
            var recipe: String?
        }

        var recipes: [Recipe]
        var meals: [Meal]
        var planned: [Planned]
        var groceries: [ToBuy]
    }

    /// Writes everything on this phone to one `.zip`: a readable file, the photos and the recordings.
    /// Photos not downloaded to this phone yet are left out.
    public func export() async throws -> URL {
        let everything = Export(
            recipes: fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.deletedAt == nil })).map { recipe in
                Export.Recipe(
                    id: recipe.id,
                    recipe: recipe.content,
                    recording: recipe.memoID.map { "memos/\($0.uuidString.lowercased()).m4a" },
                    createdAt: recipe.createdAt,
                    updatedAt: recipe.updatedAt,
                    changes: changes(in: recipe).map {
                        Export.Change(
                            what: $0.change.name,
                            old: $0.change.old,
                            new: $0.change.new,
                            why: $0.reason,
                            date: $0.date
                        )
                    }
                )
            },
            meals: fetch(FetchDescriptor<MealRecord>(predicate: #Predicate { $0.deletedAt == nil })).map { meal in
                Export.Meal(
                    dish: meal.title,
                    recipeID: meal.recipeID,
                    cookedAt: meal.cookedAt,
                    stars: meal.stars,
                    note: meal.note,
                    caption: meal.caption.nonEmpty,
                    photo: meal.photoID.map { "photos/" + photoURL($0, .large).lastPathComponent }
                )
            },
            planned: fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.deletedAt == nil })).map {
                Export.Planned(day: $0.day, dish: $0.title, recipeID: $0.recipeID, servings: $0.servings)
            },
            groceries: fetch(FetchDescriptor<GroceryRecord>(predicate: #Predicate { $0.deletedAt == nil })).map {
                Export.ToBuy(name: $0.name, amount: $0.amount, isBought: $0.isChecked, recipe: $0.recipeTitle)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try await Self.pack(encoder.encode(everything), with: folder)
    }

    @concurrent private static func pack(_ recipes: Data, with library: URL) async throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = work.appending(path: "Comal")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try recipes.write(to: folder.appending(path: "recipes.json"))
        for name in ["photos", "memos"] {
            try files.copyItem(at: library.appending(path: name), to: folder.appending(path: name))
        }
        let result = work.appending(path: "Comal.zip")
        var problem: NSError?
        var copy = Result<Void, any Error>.success(())
        // Asking to read a folder "for uploading" is how the system makes a zip.
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { zip in
            copy = Result { try files.copyItem(at: zip, to: result) }
        }
        if let problem { throw problem }
        try copy.get()
        try files.removeItem(at: folder)
        return result
    }
}
