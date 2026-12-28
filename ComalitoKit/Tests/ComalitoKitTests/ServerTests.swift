import Foundation
import SwiftData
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
        #expect(two.library.recipe(id)?.questions.map(\.mine) == ["9"])
        #expect(lost.flatMap { two.library.version($0) }?.content.ingredients.first?.amount == "9")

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
        let post = try #require(try await luz.api.posts().posts.first)
        #expect((post.kind, post.title, post.ingredients) == (.recipe, "Arroz con pollo", 1))
        let shared = try #require(try await luz.api.post(id).recipe)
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

    @Test func `a shared meal reaches followers, who like it and answer with their plate`() async throws {
        let (rosa, luz) = (try await Phone("rosa\(name)"), try await Phone("luz\(name)"))
        _ = try await rosa.api.saveProfile(name: "Rosa Medina", handle: "rosa\(name)")
        _ = try await luz.api.saveProfile(name: "Luz Herrera", handle: "luz\(name)")
        try await luz.api.setFollowing(rosa.account.userID, true)
        #expect(try await rosa.api.followers().map(\.name) == ["Luz Herrera"])

        let picture = Data([0xff, 0xd8, 0xff, 1])
        let photo = try rosa.library.addPhoto(large: picture, small: picture)
        let id = UUID()
        try rosa.library.saveMeal(
            id,
            .init(title: "Tacos", stars: 2, note: "Secret", photoID: photo, audience: .followers, caption: "For all")
        )
        let meal = try #require(rosa.library.meal(id))
        for _ in 0..<50 where meal.sharing != .followers {
            await rosa.sync.sync()
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(meal.sharing == .followers)
        let post = try #require(try await luz.api.posts().posts.first)
        #expect((post.id, post.author.name, post.caption, post.state) == (id, "Rosa Medina", "For all", nil))
        #expect(try await luz.api.postPhoto(id, .small) == picture)

        try await luz.api.setLiked(id, true)
        let plate = PhotoFiles.Prepared(large: picture, small: picture, crop: .centred)
        let mine = NewReply(id: UUID(), text: "Mine, with fish", photoId: UUID(), crop: plate.crop)
        try await luz.api.send(mine, to: id, photo: plate)
        try await rosa.api.send(NewReply(id: UUID(), text: "Lovely", answers: mine.id), to: id)
        let seen = try await rosa.api.post(id)
        #expect((seen.likers, seen.otherLikes, seen.post.state) == (["Luz Herrera"], 1, "followers"))
        #expect(seen.replies.map(\.text) == ["Mine, with fish", "Lovely"])
        #expect(seen.replies.last?.answersId == mine.id)
        #expect(try await rosa.api.replyPhoto(mine.id, on: id, .large) == picture)
        try await luz.api.removeReply(mine.id, from: id)
        #expect(try await rosa.api.post(id).replies.isEmpty)
    }

    /// Elena started it, Beto joined.
    private func kitchen() async throws -> (elena: Phone, beto: Phone) {
        let (elena, beto) = (try await Phone("elena\(name)"), try await Phone("beto\(name)"))
        try beto.library.addGroceries([Grocery(name: "milk", amount: "1 gallon")])
        try await elena.sync.startHousehold(UUID(), name: "Casa Marín", you: "Elena")
        let token = try #require(try await elena.api.invite().token)
        #expect(try await beto.api.invitation(token) == Invitation(household: "Casa Marín", invitedBy: "Elena"))
        try await beto.sync.join(token, you: "Beto")
        await elena.sync.sync()
        #expect(elena.library.people.map(\.name) == ["Elena", "Beto"])
        return (elena, beto)
    }

    private func groceries(_ phone: Phone) -> [Grocery] {
        phone.library.fetch(FetchDescriptor<GroceryRecord>(predicate: #Predicate { $0.deletedAt == nil })).map(\.item)
            .sorted { $0.name < $1.name }
    }

    @Test func `a household shares its groceries and its week`() async throws {
        let (elena, beto) = try await kitchen()
        // What Beto had on the list came along.
        let milk = try #require(groceries(elena).first)
        #expect(groceries(elena).count == 1)
        #expect(milk.home?.addedBy == beto.account.userID)

        // Elena corrects the amount while Beto, without signal, ticks it.
        try elena.library.rewriteGroceries([milk.id], as: Grocery(name: "milk", amount: "2 gallons"))
        try beto.library.checkGroceries([milk.id], true)
        await elena.sync.sync()
        for phone in [beto, elena] { await phone.sync.sync() }
        for phone in [elena, beto] {
            let item = try #require(groceries(phone).first)
            #expect((item.amount, item.isChecked) == ("2 gallons", true))
            #expect(item.home?.checkedBy == beto.account.userID)
        }

        let dinner = try elena.library.plan(title: "Leftovers", on: Day())
        try elena.library.setCook(dinner, beto.account.userID)
        for phone in [elena, beto] { await phone.sync.sync() }
        #expect(beto.library.plan(dinner)?.cookID == beto.account.userID)
        try beto.library.saveMeal(UUID(), .init(title: "Leftovers"))
        for phone in [beto, elena] { await phone.sync.sync() }
        #expect(elena.library.plan(dinner)?.cookedByID == beto.account.userID)
        #expect(elena.library.refusedChanges + beto.library.refusedChanges == 0)
    }

    @Test func `a cookbook has names on its changes, and leaving keeps everything`() async throws {
        let (elena, beto) = try await kitchen()
        let id = UUID()
        try elena.library.saveRecipe(id, arroz(garlic: "3"), reason: nil)
        try elena.library.saveRecipe(id, arroz(garlic: "4"), reason: "A secret from before")
        try elena.library.setAtHome([id], true)
        for phone in [elena, beto] { await phone.sync.sync() }
        let his = try #require(beto.library.recipe(id))
        #expect(!his.isMine && his.isAtHome && his.isNewAtHome)
        #expect(beto.library.changes(in: his).isEmpty)

        // A copy of his own says whose it was, and stays out of the cookbook.
        let copy = try #require(try beto.library.keepCopy(of: id).flatMap(beto.library.recipe))
        #expect(copy.isMine && !copy.isAtHome && copy.from == "Elena")
        try beto.library.deleteRecipe(copy.id)

        // Both change it at the same time, in different places.
        try beto.library.saveRecipe(id, arroz(garlic: "5"), reason: "Mamá said more")
        try elena.library.saveRecipe(id, arroz("Arroz de Elena", garlic: "4"))
        for phone in [beto, elena, elena, beto] { await phone.sync.sync() }
        for phone in [elena, beto] {
            let recipe = try #require(phone.library.recipe(id))
            #expect(recipe.content == arroz("Arroz de Elena", garlic: "5"))
            #expect(recipe.questions.isEmpty && recipe.conflictVersionID == nil)
            let change = try #require(phone.library.changes(in: recipe).first)
            #expect(change.reason == "Mamá said more")
            #expect(change.author == (phone.account == beto.account ? .me : .person("Beto")))
        }

        // Beto cooks it. Elena sees the plate and its photo, and nothing he wrote about it.
        let photo = try beto.library.addPhoto(large: Data([0xff, 0xd8, 0xff, 1]), small: Data([0xff, 0xd8, 0xff, 2]))
        let meal = UUID()
        try beto.library.saveMeal(meal, .init(recipeID: id, stars: 2, note: "Too salty", photoID: photo))
        for phone in [beto, elena] { await phone.sync.sync() }
        for _ in 0..<50 where !beto.library.pendingUploads().isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let plates = elena.library.fetch(FetchDescriptor<PlateRecord>())
        #expect(plates.map(\.userID) == [beto.account.userID])
        #expect(try await elena.api.platePhoto(meal, .small) == Data([0xff, 0xd8, 0xff, 2]))

        // Beto is removed while he changes it again on a phone without signal.
        try beto.library.saveRecipe(id, arroz("Arroz de Beto", garlic: "8"))
        try await elena.sync.removeFromHousehold(beto.account.userID)
        await beto.sync.sync()
        #expect(beto.sync.removedFrom == "Casa Marín")
        #expect(beto.library.household == nil)
        #expect(beto.library.recipe(id)?.deletedAt != nil)
        let kept = beto.library.fetch(FetchDescriptor<RecipeRecord>(predicate: #Predicate { $0.deletedAt == nil }))
        #expect(kept.map(\.content.title) == ["Arroz de Beto"])
        #expect(kept.allSatisfy { $0.isMine && !$0.isAtHome })
        #expect(beto.library.meal(meal)?.recipeID == kept.first?.id)
        #expect(groceries(beto).count == 1)
        #expect(beto.library.refusedChanges == 0)

        await elena.sync.sync()
        #expect(elena.library.fetch(FetchDescriptor<PlateRecord>()).isEmpty)
        #expect(elena.library.recipe(id)?.content == arroz("Arroz de Elena", garlic: "5"))

        // He comes back. The list isn't doubled, and a copy of what is in the cookbook is recognised.
        let same = UUID()
        try beto.library.saveRecipe(same, arroz("Arroz de Elena", garlic: "5"))
        let token = try #require(try await elena.api.invite().token)
        try await beto.sync.join(token, you: "Beto")
        await elena.sync.sync()
        #expect(groceries(beto).count == 1 && groceries(elena).count == 1)
        let own = kept + [try #require(beto.library.recipe(same))]
        #expect(beto.library.alreadyAtHome(own) == [same])
    }
}
