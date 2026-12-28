import Foundation
import SwiftData
import Synchronization
import Testing

@testable import ComalitoKit

@MainActor func temporaryLibrary(account: String? = "me") throws -> Library {
    let folder = URL.temporaryDirectory.appending(path: "ComalitoTests/\(UUID())")
    return try Library(folder: folder, accountID: account)
}

func arroz(_ title: String = "Arroz con pollo", garlic: String = "4") -> RecipeContent {
    RecipeContent(
        title: title,
        ingredients: [
            Ingredient(
                id: UUID(uuidString: "6F1C2B9A-5D0E-4C1B-9A57-2D1E8B7C4F10") ?? UUID(),
                amount: garlic,
                name: "garlic cloves"
            )
        ]
    )
}

@MainActor @Suite struct LibraryTests {
    private func serverRecipe(_ id: UUID, version: UUID, title: String, cursor: Int) throws -> Wire.PullReply {
        let json = """
            {"epoch":"1","cursor":\(cursor),"more":false,"items":[
              {"kind":"version","id":"\(version)","recipeId":"\(id)","parentId":null,"schema":1,"reason":null,"createdAt":5,
               "content":{"title":"\(title)","ingredients":[],"steps":[],"notes":"","rim":"tomato"}},
              {"kind":"something new","id":"x"},
              {"kind":"recipe","id":"\(id)","versionId":"\(version)","forkedRecipeId":null,"forkedVersionId":null,
               "forkedName":null,"createdAt":5,"updatedAt":6,"deletedAt":null}]}
            """
        return try JSONDecoder().decode(Wire.PullReply.self, from: Data(json.utf8))
    }

    @Test func `keeps every edit with its reason`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.saveRecipe(id, arroz(garlic: "4"))
        try library.saveRecipe(id, arroz(garlic: "5"), reason: "Mamá said more")
        #expect(try library.saveRecipe(id, arroz(garlic: "5"), reason: "Nothing changed") == nil)

        let recipe = try #require(library.recipe(id))
        let changes = library.changes(in: recipe)
        #expect(changes.map(\.change.new) == ["5"])
        #expect(changes.map(\.reason) == ["Mamá said more"])
        #expect(library.nextBatch().ids.count == 2)
    }

    @Test func `an edit waiting to be sent is not overwritten by the server`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.saveRecipe(id, arroz("Mine"))
        try library.apply(serverRecipe(id, version: UUID(), title: "Theirs", cursor: 2))
        #expect(library.recipe(id)?.title == "Mine")
        #expect(library.cursor == 2)
    }

    @Test func `an edit that lost shows the winner and stays in reach`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        let mine = try #require(try library.saveRecipe(id, arroz("Mine")))
        try library.apply(serverRecipe(id, version: UUID(), title: "Theirs", cursor: 2))
        let sent = library.nextBatch().ids
        try library.record(sent.map { .init(id: $0, status: .conflict, code: nil) })
        try library.settleRecipes()

        let recipe = try #require(library.recipe(id))
        #expect(recipe.title == "Theirs")
        #expect(recipe.conflictVersionID == mine)
        #expect(library.version(mine)?.content.title == "Mine")
    }

    @Test func `a refused change is parked and the rest continue`() throws {
        let library = try temporaryLibrary()
        try library.saveRecipe(UUID(), arroz("First"))
        try library.saveRecipe(UUID(), arroz("Second"))
        let ids = library.nextBatch().ids
        try library.record([.init(id: ids[0], status: .rejected, code: "invalid")])
        #expect(library.nextBatch().ids == [ids[1]])
        #expect(library.refusedChanges == 1)
    }

    @Test func `a restored server gets everything again`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.saveRecipe(id, arroz(garlic: "4"))
        try library.saveRecipe(id, arroz(garlic: "5"))
        try library.saveMeal(UUID(), .init(recipeID: id))
        #expect(try library.adopt(epoch: "1") == false)
        try library.record(library.nextBatch().ids.map { .init(id: $0, status: .applied, code: nil) })
        #expect(library.nextBatch().ids.isEmpty)

        #expect(try library.adopt(epoch: "2"))
        #expect(library.nextBatch().ids.count == 3)
        #expect(library.cursor == 0)
    }

    @Test func `a meal and the change for next time are saved together`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        let cooked = try #require(try library.saveRecipe(id, arroz(garlic: "4")))
        let meal = UUID()
        try library.saveMeal(meal, .init(recipeID: id, stars: 4), nextTime: (arroz(garlic: "6"), "More"))
        #expect(library.meal(meal)?.versionID == cooked)
        #expect(library.meal(meal)?.title == "Arroz con pollo")
        #expect(library.recipe(id)?.content.ingredients.first?.amount == "6")
    }

    private func serverMeal(_ meal: MealRecord, state: String) throws -> Wire.PullReply {
        let json = """
            {"epoch":"1","cursor":9,"more":false,"items":[
              {"kind":"meal","id":"\(meal.id)","photoId":null,"schema":4,"updatedAt":\(meal.updatedAt.milliseconds),
               "deletedAt":null,"shareState":"\(state)","refusal":null,
               "content":{"title":"\(meal.title)","cookedAt":\(meal.cookedAt.milliseconds),"note":"\(meal.note)",
                          "rim":"steel","audience":"followers","caption":"\(meal.caption)"}}]}
            """
        return try JSONDecoder().decode(Wire.PullReply.self, from: Data(json.utf8))
    }

    @Test func `a shared meal is checked again only when others would see something else`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        var entry = Library.MealEntry(title: "Tacos", audience: .followers, caption: "For the whole block")
        try library.saveMeal(id, entry)
        let meal = try #require(library.meal(id))
        #expect(meal.sharing == .checking && library.isWaitingForMealChecks)
        for change in library.nextBatch().ids { try library.record([.init(id: change, status: .applied, code: nil)]) }
        try library.apply(serverMeal(meal, state: "followers"))
        #expect(meal.sharing == .followers && !library.isWaitingForMealChecks)

        entry = Library.MealEntry(meal)
        entry.note = "Too much salt"
        try library.saveMeal(id, entry)
        #expect(meal.sharing == .followers)
        entry.caption = "For everyone"
        try library.saveMeal(id, entry)
        #expect(meal.sharing == .checking)

        // Deleting the account keeps it on this phone. Another account doesn't show it to anybody by itself.
        let next = try temporaryLibrary(account: nil)
        try next.absorb(library)
        #expect(next.meal(id)?.sharing == .onlyMe)
        #expect(next.meal(id)?.caption == "For everyone")
    }

    @Test func `recipes made before signing in move over with their files and are sent`() throws {
        let local = try temporaryLibrary(account: nil)
        let account = try temporaryLibrary()
        let id = UUID()
        try local.saveRecipe(id, arroz(garlic: "4"))
        try local.saveRecipe(id, arroz(garlic: "5"), reason: "More")
        let photo = try local.addPhoto(large: Data([1]), small: Data([2]))
        try local.saveMeal(UUID(), .init(recipeID: id, photoID: photo))
        let memo = UUID()
        try Data([3]).write(to: local.memoURL(memo))
        try local.addMemo(memo, duration: 1)
        #expect(local.nextBatch().ids.isEmpty)

        try account.absorb(local)
        let moved = try #require(account.recipe(id))
        #expect(account.changes(in: moved).map(\.reason) == ["More"])
        #expect(account.nextBatch().ids.count == 3)
        #expect(account.pendingUploads().count == 2)
        #expect(try Data(contentsOf: account.photoURL(photo, .small)) == Data([2]))
        #expect(try Data(contentsOf: account.memoURL(memo)) == Data([3]))
        #expect(local.recipe(id) == nil)
        #expect(!FileManager.default.fileExists(atPath: local.memoURL(memo).path))
    }

    @Test func `a deleted recipe can come back for 30 days`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.saveRecipe(id, arroz())
        try library.deleteRecipe(id)
        try library.eraseOldDeletions(now: .now.addingTimeInterval(29 * 86_400))
        try library.restoreRecipe(id)
        #expect(library.recipe(id)?.deletedAt == nil)

        try library.deleteRecipe(id)
        try library.eraseOldDeletions(now: .now.addingTimeInterval(31 * 86_400))
        #expect(library.recipe(id) == nil)
    }

    @Test func `remembers what others see until it is taken back`() throws {
        let library = try temporaryLibrary()
        let (id, photo) = (UUID(), UUID())
        let version = try #require(try library.saveRecipe(id, arroz()))
        let json = """
            {"epoch":"1","cursor":3,"more":false,"items":[{"kind":"publication","id":"\(id)","state":"public",
             "refusal":null,"liveVersionId":"\(version)","livePhotoId":"\(photo)","hidden":0}]}
            """
        try library.apply(try JSONDecoder().decode(Wire.PullReply.self, from: Data(json.utf8)))
        let recipe = try #require(library.recipe(id))
        #expect(recipe.publication == .isPublic)
        #expect((recipe.liveVersionID, recipe.livePhotoID) == (version, photo))

        try library.setPublication("private", for: id)
        #expect((recipe.liveVersionID, recipe.livePhotoID) == (nil, nil))
    }
}

@MainActor @Suite struct MemoPipelineTests {
    private func hear(_ words: Transcript) -> @Sendable (URL) -> AsyncThrowingStream<Transcriber.Listening, any Error> {
        { _ in
            AsyncThrowingStream {
                $0.yield(.heard(words))
                $0.yield(.done(words))
                $0.finish()
            }
        }
    }

    private func write(_ draft: RecipeDraft) -> @Sendable (Transcript) -> AsyncThrowingStream<RecipeDraft, any Error> {
        { _ in
            AsyncThrowingStream {
                $0.yield(draft)
                $0.finish()
            }
        }
    }

    private func settled(_ id: UUID, in library: Library, until isDone: (MemoRecord) -> Bool) async throws -> MemoRecord
    {
        for _ in 0..<200 {
            if let memo = library.memo(id), isDone(memo) { return memo }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(library.memo(id))
    }

    @Test func `continues where it stopped once the speech model arrives`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        let draft = RecipeDraft(content: arroz())
        let noLanguage = MemoPipeline.Models(
            listen: { _ in AsyncThrowingStream { $0.finish(throwing: Transcriber.Failure.unavailable) } },
            write: write(draft)
        )
        MemoPipeline(library: library, models: noLanguage).resume()
        var memo = try await settled(id, in: library) { $0.problem != nil }
        #expect((memo.stage, memo.problem) == (.recorded, .waitingForSpeechModel))

        let words = Transcript(text: "four garlic cloves", language: "en")
        MemoPipeline(library: library, models: .init(listen: hear(words), write: write(draft))).resume()
        memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(memo.draft == draft)
        #expect(memo.problem == nil)
    }

    @Test func `an imported recording keeps its name until the recipe needs it`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60, name: "arroz_de_papá")
        #expect(library.memo(id)?.draft?.content.title == "Arroz de papá")

        let draft = RecipeDraft(content: arroz(), nameCheck: .suggested)
        let words = Transcript(text: "dos tazas de arroz", language: "es")
        MemoPipeline(library: library, models: .init(listen: hear(words), write: write(draft))).process(id)
        let memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(memo.draft?.content.title == "Arroz de papá")
        #expect(memo.draft?.content.ingredients == draft.content.ingredients)
    }

    @Test func `keeps the words when the recipe can't be written here`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        let words = Transcript(text: "four garlic cloves", language: "en")
        let models = MemoPipeline.Models(
            listen: hear(words),
            write: { _ in AsyncThrowingStream { $0.finish(throwing: RecipeWriter.Failure.unavailable) } }
        )
        MemoPipeline(library: library, models: models).process(id)
        let memo = try await settled(id, in: library) { $0.problem != nil }
        #expect((memo.stage, memo.problem) == (.transcribed, .cannotWrite))
        #expect(memo.transcript == words)
    }

    @Test func `the server writes first, the phone when it can't, and again when asked`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60, name: "arroz_de_papá")
        var fromServer = arroz()
        fromServer.notes = "From the server"
        let words = Transcript(text: "dos tazas de arroz", language: "es")
        let memos = MemoPipeline(
            library: library,
            models: .init(listen: hear(words), write: write(.init(content: arroz(), nameCheck: .suggested))),
            retryDelays: [.milliseconds(1)]
        )
        var sent: [Transcript] = []
        memos.server = {
            {
                sent.append($0)
                throw URLError(.networkConnectionLost)
            }
        }
        memos.process(id)
        var memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(sent == [words, words])
        #expect(memo.draft?.content.notes == arroz().notes)
        while !memos.work.isEmpty { try await Task.sleep(for: .milliseconds(5)) }

        memos.server = { { _ in RecipeDraft(content: fromServer, nameCheck: .suggested) } }
        try memos.writeAgain(id)
        memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(memo.draft?.content.notes == "From the server")
        #expect(memo.draft?.content.title == "Arroz de papá")
    }

    @Test func `continues by itself once Apple Intelligence is switched on`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        let isOff = Mutex(true)
        let models = MemoPipeline.Models(
            listen: hear(Transcript(text: "four garlic cloves", language: "en")),
            write: { [write = write(.init(content: arroz()))] transcript in
                isOff.withLock { $0 }
                    ? AsyncThrowingStream { $0.finish(throwing: RecipeWriter.Failure.switchedOff) } : write(transcript)
            },
            obstacle: { isOff.withLock { $0 } ? .switchedOff : nil }
        )
        let memos = MemoPipeline(library: library, models: models)
        memos.process(id)
        _ = try await settled(id, in: library) { $0.problem == .appleIntelligenceOff }
        while !memos.work.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        memos.resumePaused()
        #expect(memos.work.isEmpty)

        isOff.withLock { $0 = false }
        memos.resumePaused()
        let memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(memo.problem == nil)
    }

    @Test func `a phone that is busy in the background pauses the recipe, and it continues later`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        let words = Transcript(text: "four garlic cloves", language: "en")
        let isBusy = Mutex(true)
        let models = MemoPipeline.Models(
            listen: hear(words),
            write: { [write = write(.init(content: arroz()))] transcript in
                isBusy.withLock { $0 }
                    ? AsyncThrowingStream { $0.finish(throwing: RecipeWriter.Failure.busy) } : write(transcript)
            }
        )
        let memos = MemoPipeline(library: library, models: models, retryDelays: [.milliseconds(1)])
        var stops: [MemoRecord.Stage?] = []
        memos.onStop = { stops.append(library.memo($0)?.stage) }
        memos.process(id)
        while memos.paused.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect((library.memo(id)?.stage, library.memo(id)?.problem) == (.transcribed, nil))

        isBusy.withLock { $0 = false }
        memos.resumePaused()
        _ = try await settled(id, in: library) { $0.stage == .drafted }
        while !memos.work.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(memos.paused.isEmpty)
        #expect(stops == [.transcribed, .drafted])
    }

    @Test(.timeLimit(.minutes(1))) func `pausing halfway saves nothing wrong and starts again cleanly`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        let words = Transcript(text: "four garlic cloves", language: "en")
        let attempts = Mutex(0)
        let models = MemoPipeline.Models(
            listen: { [hear = hear(words)] url in
                // The first time it never ends.
                attempts.withLock {
                    $0 += 1; return $0
                } == 1 ? AsyncThrowingStream { _ in } : hear(url)
            },
            write: write(.init(content: arroz()))
        )
        let memos = MemoPipeline(library: library, models: models, retryDelays: [])
        memos.process(id)
        while attempts.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        memos.pause(id)
        #expect((library.memo(id)?.stage, library.memo(id)?.problem) == (.recorded, nil))
        #expect((memos.work.isEmpty, memos.paused) == (true, [id]))

        memos.resumePaused()
        let memo = try await settled(id, in: library) { $0.stage == .drafted }
        #expect(memo.stage == .drafted)
    }

    @Test func `a half checked draft is kept, and never replaces the saved recipe`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, duration: 60)
        try MemoPipeline(
            library: library,
            models: .init(listen: hear(.init(words: [], language: "en")), write: write(.init(content: .init())))
        )
        .writeByHand(id)
        let flag = RecipeDraft.Flag(id: UUID(), reason: .missingAmount, moment: nil)
        try library.keepDraft(id, arroz("Half done"), openFlags: [flag])
        #expect(
            library.memo(id)?.draft
                == RecipeDraft(content: arroz("Half done"), flags: [flag], isByHand: true)
        )

        _ = try library.finishMemo(id, as: arroz("Done"), openFlags: [])
        try library.keepDraft(id, arroz("Too late"), openFlags: [])
        #expect(library.memo(id)?.draft?.content.title == "Done")
    }
}
