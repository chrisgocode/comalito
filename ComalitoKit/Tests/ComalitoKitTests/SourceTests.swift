import Foundation
import Testing

@testable import ComalitoKit

/// Recipes read from pages, captions and photos.
@MainActor @Suite struct SourceTests {
    private let address = URL(string: "https://www.example.com/fajitas")!

    @Test(arguments: [
        ("1 1/2 lb (680g) chicken thighs, diced", "1½ lb", "chicken thighs, diced (680 g)"),
        ("200g/7oz spaghetti", "200 g", "spaghetti (7oz)"),
        ("2 large eggs", "2", "large eggs"),
        ("1 (14 oz) can black beans", "1 can", "black beans (14 oz)"),
        ("2-3 cloves of garlic", "2–3 cloves", "garlic"),
        ("▢ ½ tsp. kosher salt", "½ tsp", "kosher salt"),
        ("2 T olive oil", "2 tbsp", "olive oil"),
        ("2 cucharadas de aceite", "2 cucharadas", "aceite"),
        ("1 taza de arroz", "1 taza", "arroz"),
        ("400ml coconut milk", "400 ml", "coconut milk"),
        ("¼ cup / 65 ml lime juice", "¼ cup", "lime juice (65 ml)"),
        ("2 garlic cloves (, minced)", "2", "garlic cloves, minced"),
        ("2 x 400g tins plum tomatoes", "2 tins", "plum tomatoes (400 g)"),
        ("1 cup plus 2 tablespoons granulated sugar", "1⅛ cups", "granulated sugar"),
        ("750 g - 1.2 kg / 1.5 – 2.5 lb skirt steak (Note 1)", "750–1200 g", "skirt steak (1.5–2.5 lb)"),
        ("1 jalapeno ((fresh), finely minced))", "1", "jalapeno (fresh), finely minced"),
        ("½ teaspoon salt", "½ tsp", "salt"),
        ("Salt and pepper, to taste", "", "Salt and pepper, to taste"),
    ])
    func `a written line becomes an amount and a food`(line: String, amount: String, name: String) {
        let ingredient = Ingredient(line: line)
        #expect(ingredient.amount == amount)
        #expect(ingredient.name == name)
    }

    @Test func `a page that describes its recipe is copied exactly`() throws {
        let page = RecipePage(
            title: "Fajitas | Example",
            data: [
                "{\"@type\":\"WebSite\",\"name\":\"Example\"}",
                """
                {"@graph":[{"@type":"Article"},{"@type":["Recipe"],"name":"Chicken Fajitas Recipe",
                "author":[{"@type":"Person","name":"Nagi"}],"recipeYield":["4","4 servings"],
                "recipeIngredient":["1 lb chicken","2 tbsp lime juice &amp; zest"],
                "recipeInstructions":[{"@type":"HowToSection","name":"Chicken","itemListElement":[
                {"@type":"HowToStep","text":"Marinate the chicken for 30 minutes."}]},
                {"@type":"HowToStep","text":"<p>Sear until <b>golden</b>.</p>"}]}]}
                """,
            ]
        )
        let recipe = try #require(page.recipe(from: address))
        #expect(recipe.title == "Chicken Fajitas")
        #expect(recipe.from == "Nagi")
        #expect(recipe.servings == 4)
        #expect(recipe.ingredients.map(\.name) == ["chicken", "lime juice & zest"])
        #expect(recipe.steps.map(\.text) == ["Marinate the chicken for 30 minutes.", "Sear until golden."])
        #expect(recipe.steps.map(\.minutes) == [30, nil])
        #expect(recipe.link == address.absoluteString)
    }

    @Test func `a yield in cookies isn't a number of people`() {
        let json = """
            {"@type":"Recipe","name":"Cookies","recipeYield":"24 cookies","recipeIngredient":["1 cup flour"],
            "recipeInstructions":"Mix.\\nBake for 10 minutes."}
            """
        let recipe = RecipePage(data: [json]).recipe(from: address)
        #expect(recipe?.servings == nil)
        #expect(recipe?.steps.count == 2)
    }

    @Test func `a video's words are its caption, without the likes`() {
        let page = RecipePage(
            url: "https://www.instagram.com/reel/abc/",
            about: "6,764 likes, 29 comments - rosa on September 29, 2026: \"Tinga: 2 tomatoes, 1 onion\". ",
            text: "Log in Sign up. A long page about cookies, privacy and everything else that isn't the recipe at all."
        )
        #expect(page.words == "Tinga: 2 tomatoes, 1 onion")
    }

    @Test(arguments: [
        "Look at this! https://vm.tiktok.com/ZM123/ so good", "https://vm.tiktok.com/ZM123/",
    ])
    func `finds the link in shared text`(text: String) {
        #expect(RecipeSource.link(in: text)?.absoluteString == "https://vm.tiktok.com/ZM123/")
        #expect(RecipeSource.link(in: text).flatMap(RecipeSource.site) == "tiktok.com")
    }

    // MARK: - Captions that only say where the recipe is

    private let reel = RecipePage(
        url: "https://www.instagram.com/reel/abc/",
        caption: """
            smoky chipotle meatballs 🌶️🧄

            this recipe is perfect for an easy dinner, served with a creamy lime mayo

            recipe is on my blog rosacooks.com (link in bio) 🩵

            #meatballs #dinner
            """
    )

    @Test func `a caption leads to the cook's site and the right recipe there`() {
        #expect(reel.leads.map(\.absoluteString) == ["https://rosacooks.com"])
        #expect(reel.searches == ["smoky chipotle meatballs"])
        #expect(!reel.tellsAmounts)
        let links = [
            ("/tag/chipotle-meatballs/", "Smoky Chipotle Meatballs"), ("/category/dinner/", "Dinner"),
            ("/tomato-orzo-meatball-soup/", "Tomato Orzo Meatball Soup"), ("/chipotle-meatballs/", ""),
            ("/about/", "About"),
        ]
        .map { RecipePage.PageLink(url: "https://rosacooks.com\($0.0)", text: $0.1) }
        #expect(reel.best(of: links)?.path() == "/chipotle-meatballs/")
        #expect(reel.best(of: Array(links.prefix(3))) == nil)
    }

    @Test(arguments: [
        ("Full recipe: https://rosacooks.com/flan\nMy pans: https://amzn.to/1", ["https://rosacooks.com/flan"]),
        ("My music: https://one.example\nMy camera: https://two.example", []),
        ("So good! Follow me on https://www.tiktok.com/@rosa", []),
    ])
    func `only follows links about the recipe`(caption: String, leads: [String]) {
        let page = RecipePage(url: "https://www.youtube.com/watch?v=1", caption: caption)
        #expect(page.leads.map(\.absoluteString) == leads)
    }

    @Test func `the recipe on the cook's site is copied, and its link kept`() async throws {
        let library = try temporaryLibrary()
        var models = models(page: reel)
        let json = """
            {"@type":"Recipe","name":"Chipotle Meatballs","recipeIngredient":["***-Meatballs-","1 lb ground beef"],
            "recipeInstructions":"Mix.\\nBake for 20 minutes."}
            """
        models.follow = { _ in RecipePage(url: "https://rosacooks.com/chipotle-meatballs/", data: [json]) }
        models.watch = { _ in WatchedVideo(words: "never needed") }
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        MemoPipeline(library: library, models: models).process(id)
        let draft = try #require(try await drafted(id, in: library).draft)
        #expect(draft.content.ingredients.map(\.name) == ["ground beef"])
        #expect(draft.content.link == "https://rosacooks.com/chipotle-meatballs/")
        #expect(draft.source?.url == address)
    }

    @Test func `a caption's link that ends somewhere else is not the recipe`() {
        let caption = RecipePage(
            url: address.absoluteString,
            caption: "Chipotle meatballs by Rosa. Recipe: rosacooks.com/1"
        )
        let amounts = "Rosa's chipotle meatballs: 1 lb beef, 2 tbsp oil, 3 cloves garlic"
        func page(_ url: String, _ title: String, _ about: String) -> RecipePage {
            RecipePage(url: url, title: title, text: about)
        }
        #expect(caption.isAnswered(by: page("https://rosacooks.com/1", "Chipotle meatballs", amounts)))
        #expect(!caption.isAnswered(by: page("https://www.youtube.com/@rosa", "Chipotle meatballs", amounts)))
        #expect(!caption.isAnswered(by: page("https://rosacooks.com/1", "Rosa: page not found", "Try our recipes")))
        #expect(!caption.isAnswered(by: page("https://rosacooks.com/1", "Lemon cake", amounts)))
    }

    @Test func `a recipe that is only in the video is taken from it`() async throws {
        let library = try temporaryLibrary()
        var page = reel
        page.video = "https://cdn.example/reel.mp4"
        var models = models(page: page)
        models.follow = { _ in nil }
        models.watch = { _ in WatchedVideo(words: "mix a pound of beef with one egg") }
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        MemoPipeline(library: library, models: models).process(id)
        let words = try #require(try await drafted(id, in: library).transcript?.text)
        #expect(words.hasPrefix("smoky chipotle"))
        #expect(words.contains("a pound of beef"))
    }

    // MARK: - Written lists

    /// Speech says a food before or after its amount, now and again. A list says it once, exactly.
    @Test func `amounts, times and heat from a written list stay as they are`() {
        let list = """
            Cheese puffs
            6-7 heaping tbsp cornstarch
            4-5 oz mozzarella
            2 cloves garlic, minced
            1 can (14.5 oz) tomatoes
            1/2 tsp salt
            600ml oil
            For the dip
            1 clove garlic
            1. Simmer 10-12 mins (18 if whole).
            2. Fry in oil at 350°F for 1 1/2 hours over medium heat.
            """
        let written = WrittenRecipe(
            title: "CHEESE PUFFS",
            ingredients: [
                .init(quantity: "6-7 heaping tbsp", name: "cornstarch"), .init(quantity: "4-5 oz", name: "mozzarella"),
                .init(quantity: "2 cloves", name: "garlic, minced"),
                .init(quantity: "1 can (14.5 oz)", name: "tomatoes"),
                .init(quantity: "1/2 tsp", name: "salt"), .init(quantity: "600 ml", name: "oil"),
                .init(quantity: "1 clove", name: "garlic"), .init(quantity: "3 cups", name: "caviar"),
            ],
            steps: [
                .init(text: "Simmer 10-12 mins (18 if whole)."),
                .init(text: "Fry in oil at 350°F for 1 1/2 hours over medium heat."),
            ]
        )
        let draft = RecipeWriter.check(written, against: Transcript(written: list))
        let content = draft.content
        #expect(content.title == "Cheese puffs")
        #expect(draft.nameCheck == nil)
        #expect(
            content.ingredients.map { "\($0.amount) \($0.name)" } == [
                "6–7 heaping tbsp cornstarch", "4–5 oz mozzarella", "2 cloves garlic, minced",
                "1 can (14.5 oz) tomatoes",
                "½ tsp salt", "600 ml oil", "1 clove garlic",
            ]
        )
        #expect(content.steps.map(\.text) == written.steps.map(\.text))
    }

    @Test func `an amount that a list doesn't give is read from its line or left open`() {
        let list = "2 tbsp olive oil\nPepper\n6. Heat vegetable oil and add pepper"
        let written = WrittenRecipe(
            ingredients: [
                .init(quantity: "5 cups", name: "olive oil"), .init(name: "vegetable oil"),
                .init(quantity: "9 g", name: "pepper"),
            ],
            steps: [.init(text: "Heat vegetable oil and add pepper")]
        )
        let foods = RecipeWriter.check(written, against: Transcript(written: list)).content.ingredients
        #expect(foods.map(\.amount) == ["2 tbsp", "some", "some"])
    }

    // MARK: - Videos without words

    @Test(arguments: [
        (
            [("Shop my knives", "https://amzn.to/1"), ("My recipes", "https://rosacooks.com/")],
            ["https://rosacooks.com/"]
        ),
        ([("", "https://substack.com/@Rosa")], ["https://rosa.substack.com"]),
        ([("Travel deal", "https://trips.example/deal/1"), ("", "https://www.youtube.com/@rosa")], []),
    ])
    func `a bio leads to where the cook keeps recipes`(bio: [(String, String)], leads: [String]) {
        let links = bio.map { RecipePage.PageLink(url: $0.1, text: $0.0) }
        #expect(RecipePage.leads(inBio: links).map(\.absoluteString) == leads)
    }

    @Test func `the cook's name doesn't make another of their pages the recipe`() {
        let caption = RecipePage(
            url: "https://www.instagram.com/reel/1",
            title: "Rosa Marín on Instagram",
            caption: "Lime chili steak. Recipe on my Substack"
        )
        let links = [
            RecipePage.PageLink(url: "https://rosa.example/p/who-is-rosa-marin", text: "Who is Rosa Marín"),
            RecipePage.PageLink(url: "https://rosa.example/p/lime-chili-steak", text: "Lime chili steak"),
        ]
        #expect(caption.best(of: links)?.lastPathComponent == "lime-chili-steak")
    }

    private var silent: RecipePage {
        var page = RecipePage(url: "https://www.instagram.com/reel/1", caption: "Would you eat this? #asmr")
        page.video = "https://cdn.example/reel.mp4"
        return page
    }

    @Test func `a silent video is worked out from its pictures, which are then erased`() async throws {
        let library = try temporaryLibrary()
        var models = models(page: silent)
        models.watch = { _ in WatchedVideo(stills: [Data([1]), Data([2])]) }
        let memos = MemoPipeline(library: library, models: models)
        memos.looker = {
            { pictures, _ in
                #expect(pictures.count == 2)
                return RecipeDraft(
                    seen: WrittenRecipe(title: "Fries", ingredients: [.init(quantity: "2", name: "potatoes")])
                )
            }
        }
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        memos.process(id)
        let draft = try #require(try await drafted(id, in: library).draft)
        #expect(draft.isFromPictures == true)
        #expect(draft.content.notes.contains("estimates"))
        _ = try library.finishMemo(id, as: draft.content, openFlags: [])
        #expect(library.stills(ofMemo: id).isEmpty)
    }

    @Test func `pictures wait until the person agrees`() async throws {
        let library = try temporaryLibrary()
        var models = models(page: silent)
        models.watch = { _ in WatchedVideo(stills: [Data([1])]) }
        let memos = MemoPipeline(library: library, models: models)
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        memos.process(id)
        #expect(try await drafted(id, in: library).problem == .needsPictures)
        while memos.work[id] != nil { try await Task.sleep(for: .milliseconds(10)) }
        memos.looker = {
            { _, _ in RecipeDraft(seen: WrittenRecipe(title: "Fries", ingredients: [.init(name: "potatoes")])) }
        }
        memos.start(id)
        #expect(try await drafted(id, in: library).draft?.content.title == "Fries")
    }

    // MARK: - From source to draft

    private func models(
        page: RecipePage = RecipePage(),
        photoText: String = ""
    ) -> MemoPipeline.Models {
        var models = MemoPipeline.Models(
            listen: { _ in AsyncThrowingStream { $0.finish(throwing: Transcriber.Failure.unavailable) } },
            write: { words in
                AsyncThrowingStream {
                    $0.yield(RecipeDraft(content: RecipeContent(title: "Written", steps: [Step(text: words.text)])))
                    $0.finish()
                }
            }
        )
        models.open = { _ in page }
        models.read = { _ in photoText }
        return models
    }

    private func drafted(_ id: UUID, in library: Library) async throws -> MemoRecord {
        for _ in 0..<200 {
            if let memo = library.memo(id), memo.stage == .drafted || memo.problem != nil { return memo }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(library.memo(id))
    }

    @Test func `a caption is written as a recipe and keeps its link, also when written again`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        let caption = "Tinga: two tomatoes, one onion and a whole shredded chicken, cook it all for twenty minutes"
        let memos = MemoPipeline(
            library: library,
            models: models(page: RecipePage(url: "https://tiktok.com/1", caption: caption))
        )
        memos.process(id)
        var memo = try await drafted(id, in: library)
        #expect(memo.transcript?.isWritten == true)
        #expect(memo.draft?.content.steps.first?.text == caption + "\n")
        #expect(memo.draft?.content.link == address.absoluteString)
        while !memos.work.isEmpty { try await Task.sleep(for: .milliseconds(5)) }

        try memos.writeAgain(id)
        memo = try await drafted(id, in: library)
        #expect(memo.draft?.source?.url == address)
        let recipe = try library.finishMemo(id, as: try #require(memo.draft?.content), openFlags: [])
        #expect(library.recipe(recipe)?.content.link == address.absoluteString)
    }

    @Test func `a page without a recipe says so and stays`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, from: .link(address))
        MemoPipeline(library: library, models: models(page: RecipePage(caption: "So good 😍"))).process(id)
        #expect(try await drafted(id, in: library).problem == .nothingHeard)
    }

    @Test func `trying a page without a recipe again opens it again`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        let praise =
            "So good that I made them twice this week, and the kids asked for more. The full recipe is on my site!"
        let shared = RecipePage(url: address.absoluteString, caption: praise)
        try library.addMemo(id, from: .link(address, page: shared))
        var nothing = models(page: shared)
        nothing.write = { _ in
            AsyncThrowingStream {
                $0.yield(RecipeDraft(content: RecipeContent()))
                $0.finish()
            }
        }
        MemoPipeline(library: library, models: nothing).process(id)
        #expect(try await drafted(id, in: library).problem == .nothingHeard)

        let caption = "Tinga: two tomatoes, one onion and a whole shredded chicken, cook it all for twenty minutes"
        let memos = MemoPipeline(library: library, models: models(page: RecipePage(caption: caption)))
        memos.start(id)
        let draft = try #require(try await drafted(id, in: library).draft)
        #expect(draft.content.steps.first?.text.hasPrefix("Tinga") == true)
        #expect(draft.source?.url == address)
    }

    @Test func `photos are read together and erased with their recipe's draft`() async throws {
        let library = try temporaryLibrary()
        let id = UUID()
        try library.addMemo(id, from: .photo, photos: [Data([1]), Data([2])])
        #expect(library.photoURLs(ofMemo: id).count == 2)
        let card = "Flan: six eggs, one can of condensed milk, one can of evaporated milk, and vanilla. Bake it."
        MemoPipeline(library: library, models: models(photoText: card)).process(id)
        #expect(try await drafted(id, in: library).draft?.content.title == "Written")
        try library.deleteMemo(id)
        #expect(library.photoURLs(ofMemo: id).isEmpty)
    }

    @Test(arguments: [
        ("Mira esto https://vm.tiktok.com/ZM123/", RecipeSource.Kind.link),
        ("Flan: six eggs and a can of milk", .words),
        ("https://a.com " + String(repeating: "Beat the eggs with the milk. ", count: 20), .words),
    ])
    func `shared text is a link, unless the recipe is in the text`(text: String, kind: RecipeSource.Kind) {
        #expect(RecipeSource.shared(text).kind == kind)
    }

    @Test func `what the share sheet leaves is taken once, files included`() async throws {
        let library = try temporaryLibrary()
        let inbox = Inbox(folder: library.folder.appending(path: "inbox"))
        let photo = library.folder.appending(path: "shared.heic")
        try Data([7]).write(to: photo)
        try inbox.add(.link(address))
        let item = try inbox.add(.photo, files: [photo])
        #expect(inbox.items().map(\.source.kind) == [.link, .photo])

        try await library.take(item, from: inbox)
        // Stopped before the inbox was emptied, so it comes by again.
        try await library.take(item, from: inbox)
        #expect(library.openMemos().map(\.id) == [item.id])
        #expect(try Data(contentsOf: #require(library.photoURLs(ofMemo: item.id).first)) == Data([7]))
        #expect(inbox.items().map(\.source.kind) == [.link])
    }
}

/// Opens real pages. Run with `COMALITO_TEST_PAGES="https://… https://…" swift test --filter RealPageTests`.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["COMALITO_TEST_PAGES"] != nil), .serialized)
struct RealPageTests {
    @Test(
        arguments: ProcessInfo.processInfo.environment["COMALITO_TEST_PAGES"]?.split(separator: " ").map(String.init)
            ?? []
    )
    func `reads something from the page`(address: String) async throws {
        let url = try #require(URL(string: address))
        let start = Date.now
        var page = try await PageLoader.read(url)
        print("LEADS \(page.leads) \(page.searches) amounts \(page.tellsAmounts) video \(page.video != nil)")
        if page.recipe(from: url) == nil, let there = await PageLoader.follow(page) { page = there }
        print("TOOK \(Date.now.timeIntervalSince(start)) \(page.url)")
        if let recipe = page.recipe(from: url) {
            print("EXACT \(address)\n  \(recipe.title) | \(recipe.from ?? "-") | serves \(recipe.servings ?? 0)")
            for line in recipe.ingredients { print("  [\(line.amount)] \(line.name)") }
            for step in recipe.steps { print("  * \(step.minutes ?? 0) \(step.text.prefix(100))") }
        } else {
            print("WORDS \(address)\n  \(page.title)\n  \(page.words.prefix(500))")
        }
        #expect(page.recipe(from: url) != nil || page.words.count > 40)
    }

    /// The same way as in the app, up to the recipe. Also needs `COMALITO_TEST_SERVER` with a real model.
    @Test(
        .enabled(if: ProcessInfo.processInfo.environment["COMALITO_TEST_SERVER"] != nil),
        arguments: ProcessInfo.processInfo.environment["COMALITO_TEST_PAGES"]?.split(separator: " ").map(String.init)
            ?? []
    )
    func `writes a recipe from the page`(address: String) async throws {
        let server = try #require(URL(string: ProcessInfo.processInfo.environment["COMALITO_TEST_SERVER"] ?? ""))
        let api = API(baseURL: server, account: nil)
        _ = try await api.signInForDevelopment(name: String(UUID().uuidString.prefix(8)))
        let library = try temporaryLibrary()
        let memos = MemoPipeline(library: library)
        memos.server = { { try await api.write($0) } }
        memos.looker = { { try await api.look(at: $0, with: $1) } }
        let id = UUID()
        try library.addMemo(id, from: .link(try #require(URL(string: address))))
        let start = Date.now
        memos.process(id)
        while memos.work[id] != nil { try await Task.sleep(for: .milliseconds(100)) }
        let memo = try #require(library.memo(id))
        let draft = try #require(memo.draft)
        let way = draft.isAsPublished == true ? "COPIED" : draft.isFromPictures == true ? "FROM PICTURES" : "FROM WORDS"
        print(
            "RECIPE \(address)\n  \(way) \(Int(Date.now.timeIntervalSince(start))) s, \(memo.problem?.rawValue ?? "no problem")"
        )
        print("  \(draft.content.title) | serves \(draft.content.servings ?? 0) | \(draft.content.link ?? "-")")
        for line in draft.content.ingredients { print("  [\(line.amount)] \(line.name)") }
        for step in draft.content.steps { print("  * \(step.minutes ?? 0) \(step.text)") }
        print("  NOTES \(draft.content.notes)")
        #expect(memo.stage == .drafted)
    }
}
