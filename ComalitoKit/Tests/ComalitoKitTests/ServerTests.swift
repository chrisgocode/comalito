import Foundation
import Testing

@testable import ComalitoKit

/// Two phones and the real server, running locally: `make server`, then `make test-server`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["COMALITO_TEST_SERVER"] != nil))
struct ServerTests {
    private struct Phone {
        let api: API
        let library: Library
        let sync: SyncEngine
        let account: Account

        @MainActor init(_ name: String) async throws {
            let server = try #require(URL(string: ProcessInfo.processInfo.environment["COMALITO_TEST_SERVER"] ?? ""))
            api = API(baseURL: server, account: nil)
            account = try await api.signInForDevelopment(name: name)
            library = try temporaryLibrary(account: account.userID.uuidString)
            sync = SyncEngine(library: library, api: api)
        }
    }

    private let name = String(UUID().uuidString.prefix(8))

    @Test func `two phones end up with the same recipes, meals and photos`() async throws {
        let (one, two) = (try await Phone(name), try await Phone(name))
        let id = UUID()
        try one.library.saveRecipe(id, arroz(garlic: "4"))
        let photo = try one.library.addPhoto(large: Data([0xff, 0xd8, 0xff, 1]), small: Data([0xff, 0xd8, 0xff, 2]))
        try one.library.saveMeal(UUID(), .init(recipeID: id, stars: 5, note: "Mejor", photoID: photo, crop: .centred))
        await one.sync.sync()
        #expect(one.sync.state == .idle)
        #expect(one.library.nextBatch().ids.isEmpty)
        #expect(one.library.refusedChanges == 0)

        await two.sync.sync()
        #expect(two.library.recipe(id)?.content == one.library.recipe(id)?.content)

        // Both edit while apart. The first to arrive wins, and the other edit is kept.
        try one.library.saveRecipe(id, arroz(garlic: "5"), reason: "More")
        try two.library.saveRecipe(id, arroz(garlic: "9"))
        let lost = two.library.recipe(id)?.versionID
        await one.sync.sync()
        await two.sync.sync()
        #expect(two.library.recipe(id)?.content.ingredients.first?.amount == "5")
        #expect(two.library.recipe(id)?.conflictVersionID == lost)

        for _ in 0..<50 where !one.library.pendingUploads().isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(one.library.pendingUploads().isEmpty)
        #expect(try await two.api.data("/v1/photos/\(photo)/small") == Data([0xff, 0xd8, 0xff, 2]))
    }

    @Test func `two phones end up with the same groceries and plans`() async throws {
        let (one, two) = (try await Phone(name), try await Phone(name))
        let (milk, rice) = (Grocery(name: "milk", amount: "1 l"), Grocery(name: "rice"))
        try one.library.addGroceries([milk, rice])
        let dinner = try one.library.plan(title: "Leftovers", on: Day())
        await one.sync.sync()
        await two.sync.sync()
        func list(_ phone: Phone) -> [String: Bool] {
            let records = phone.library.fetch(.init(predicate: #Predicate<GroceryRecord> { $0.deletedAt == nil }))
            return Dictionary(uniqueKeysWithValues: records.map { ($0.name, $0.isChecked) })
        }
        #expect(list(two) == ["milk": false, "rice": false])
        #expect(two.library.plan(dinner)?.day == Day())

        // One shops while the other changes the plan.
        try two.library.checkGroceries([milk.id], true)
        try two.library.removeGroceries([rice.id])
        try one.library.movePlan(dinner, to: Day().adding(1))
        for phone in [two, one, two] { await phone.sync.sync() }
        #expect(list(one) == ["milk": true])
        #expect(two.library.plan(dinner)?.day == Day().adding(1))
        #expect(one.library.refusedChanges + two.library.refusedChanges == 0)

        // A page's recipe reaches both phones, but nobody else.
        let id = UUID()
        var content = arroz(garlic: "4")
        content.link = "https://example.com/arroz"
        try one.library.saveRecipe(id, content)
        await one.sync.sync()
        await two.sync.sync()
        #expect(two.library.recipe(id)?.content.link == content.link)
        _ = try await one.api.saveProfile(name: "Rosa Medina", handle: "page\(name)")
        let recipe = try #require(one.library.recipe(id))
        await #expect(throws: (any Error).self) { try await one.sync.publish(recipe, meal: nil) }
        #expect(recipe.publication == .onlyMe)
    }

    @Test func `publishing, following and making a copy`() async throws {
        let (rosa, luz) = (try await Phone("rosa\(name)"), try await Phone("luz\(name)"))
        let id = UUID()
        try rosa.library.saveRecipe(id, arroz(garlic: "3"))
        let recipe = try #require(rosa.library.recipe(id))
        await #expect(throws: SyncEngine.PublishFailure.needsProfile) { try await rosa.sync.publish(recipe, meal: nil) }
        _ = try await rosa.api.saveProfile(name: "Rosa Medina", handle: "rosa\(name)")
        _ = try await luz.api.saveProfile(name: "Luz Herrera", handle: "luz\(name)")
        try await rosa.sync.publish(recipe, meal: nil)
        #expect(recipe.publication == .checking)
        for _ in 0..<50 where recipe.publication != .isPublic {
            try await Task.sleep(for: .milliseconds(200))
            await rosa.sync.sync()
        }
        #expect(recipe.publication == .isPublic)

        let found = try await luz.api.searchPeople("rosa\(name)")
        try await luz.api.setFollowing(try #require(found.first).id, true)
        let shared = try #require(try await luz.api.feed().recipes.first)
        #expect(shared.content == recipe.content)

        let copy = UUID()
        try luz.library.saveRecipe(
            copy,
            shared.content,
            forkedFrom: .init(recipeID: shared.recipeId, versionID: shared.versionId, name: shared.author.name)
        )
        try luz.library.saveRecipe(copy, arroz(garlic: "3½"), reason: "Bigger pan")
        let mine = try #require(luz.library.recipe(copy))
        try await luz.sync.publish(mine, meal: nil)
        for _ in 0..<50 where mine.publication != .isPublic {
            try await Task.sleep(for: .milliseconds(200))
            await luz.sync.sync()
        }
        let seen = try await rosa.api.recipe(copy)
        #expect(seen.forkedFrom?.name == "Rosa Medina")
        #expect(seen.changesFromOriginal.map(\.new) == ["3½"])
        #expect(seen.changes.map(\.reason) == ["Bigger pan"])
    }
}
