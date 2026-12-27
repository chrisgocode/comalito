import Foundation
import Testing

@testable import ComalitoKit

/// Groceries and planned meals.
@MainActor @Suite struct KitchenTests {
    @Test(arguments: [
        ("chicken broth", "", Aisle.pantry), ("caldo de pollo", "", .pantry), ("chicken thighs, diced", "lb", .meat),
        ("tomatoes", "", .produce), ("crushed tomatoes", "can", .pantry), ("coconut milk", "", .pantry),
        ("whole milk", "cup", .dairy), ("garlic powder", "tsp", .spices), ("garlic", "cloves", .produce),
        ("dried oregano", "tsp", .spices), ("corn tortillas", "", .bakery), ("queso fresco", "", .dairy),
        ("jugo de limón", "", .produce), ("black pepper", "", .spices), ("red bell pepper", "", .produce),
        ("ground beef", "lb", .meat), ("chiles guajillo", "", .spices), ("frozen peas", "", .frozen),
        ("green beans", "", .produce), ("pinto beans", "lb", .pantry), ("napkins", "", .household),
        ("mystery", "", .other),
    ])
    func `finds the aisle`(name: String, unit: String, aisle: Aisle) {
        #expect(Aisle.of(name, unit: unit) == aisle)
    }

    @Test(arguments: [
        ("4", "garlic cloves, minced", 1.0, "4 cloves", "garlic"),
        ("1 cup", "finely chopped cilantro", 2, "2 cups", "cilantro"),
        ("½", "cebolla picada", 1, "½", "cebolla"),
        ("1 can", "chopped tomatoes (14 oz)", 1, "1 can", "chopped tomatoes"),
        ("some", "salt, to taste", 3, "", "salt"),
        ("2", "dientes de ajo", 1, "2 dientes", "ajo"),
    ])
    func `says what to buy, not how to cut it`(
        amount: String,
        name: String,
        factor: Double,
        toBuy: String,
        food: String
    ) {
        let item = Grocery(Ingredient(amount: amount, name: name), scaledBy: factor)
        #expect(item.amount == toBuy)
        #expect(item.name == food)
    }

    @Test(arguments: [
        (["1 cup", "4 tbsp"], "1¼ cups"), (["2 tsp", "1 tsp"], "1 tbsp"), (["2", "½"], "2½"),
        (["2 cups", "1 can"], "2 cups + 1 can"), (["500 g", "700 g"], "1200 g"), (["1 lb", "8 oz"], "1½ lb"),
        (["1 lb", "1 oz"], "17 oz"), (["2–3 cloves", "4 cloves"], "6–7 cloves"), (["", "some", "3"], "3"),
        (["1 tablespoon", "2 tbsp"], "3 tbsp"), (["1 taza", "2 tazas"], "3 tazas"), (["", ""], ""),
    ])
    func `amounts add up`(amounts: [String], total: String) {
        #expect(Amount.total(amounts) == total)
    }

    @Test func `the same food for two recipes is one line, until it is bought`() {
        let lines = GroceryLine.lines([
            Grocery(name: "onion", amount: "1", recipeTitle: "Arroz"),
            Grocery(name: "rice", amount: "2 cups", recipeTitle: "Arroz"),
            Grocery(name: "large onions", amount: "2", recipeTitle: "Pozole"),
            Grocery(name: "red onion", amount: "1", recipeTitle: "Pozole"),
            Grocery(name: "onion", amount: "5", isChecked: true),
        ])
        #expect(lines.map(\.name) == ["onions", "rice", "red onion", "onion"])
        #expect(lines.map(\.amount) == ["3", "2 cups", "1", "5"])
        #expect(lines.first?.recipes == ["Arroz", "Pozole"])
    }

    @Test func `groceries remember the aisle someone chose`() throws {
        let library = try temporaryLibrary()
        let tostadas = Grocery(name: "tostadas", amount: "1 bag")
        try library.addGroceries([tostadas])
        try library.moveGroceries([tostadas.id], to: .pantry)
        try library.removeGroceries([tostadas.id])
        try library.addGroceries([Grocery(name: "tostadas")])
        #expect(library.nextBatch().ids.count == 4)
        let last = try #require(library.nextBatch().payloads.last)
        #expect(String(decoding: last, as: UTF8.self).contains(#""aisle":"pantry""#))
    }

    @Test func `another phone's tick arrives, but not over a newer one here`() throws {
        let library = try temporaryLibrary()
        let id = UUID()
        func page(checked: Bool, at time: Int, deleted: Bool = false) throws -> Wire.PullReply {
            let json = """
                {"epoch":"1","cursor":2,"more":false,"items":[
                  {"kind":"entry","type":"something new","id":"\(UUID())","schema":1,"content":{},"updatedAt":1},
                  {"kind":"entry","type":"grocery","id":"\(id)","schema":1,"updatedAt":\(time),
                   "deletedAt":\(deleted ? "5" : "null"),
                   "content":{"name":"rice","amount":"","aisle":"moon","checked":\(checked),"addedAt":1}}]}
                """
            return try JSONDecoder().decode(Wire.PullReply.self, from: Data(json.utf8))
        }
        func items() -> [GroceryRecord] {
            library.fetch(.init(predicate: #Predicate<GroceryRecord> { $0.deletedAt == nil }))
        }
        try library.apply(page(checked: true, at: 10))
        #expect(items().map(\.item.isChecked) == [true])
        #expect(items().map(\.item.aisle) == [.other])

        try library.checkGroceries([id], false)
        try library.apply(page(checked: true, at: 20))
        #expect(items().map(\.item.isChecked) == [false])

        try library.apply(page(checked: true, at: 30, deleted: true))
        #expect(items().isEmpty)
    }

    @Test func `plans and groceries made before signing in move over and are sent`() throws {
        let (guest, mine) = (try temporaryLibrary(account: nil), try temporaryLibrary())
        try guest.addGroceries([Grocery(name: "rice")])
        let plan = try guest.plan(title: "Leftovers", on: Day(text: "2026-12-28"))
        try mine.absorb(guest)
        #expect(mine.plan(plan)?.day.text == "2026-12-28")
        #expect(mine.nextBatch().ids.count == 2)
        #expect(guest.plan(plan) == nil)
    }

    @Test func `only recipes with a link need a newer app`() throws {
        let library = try temporaryLibrary()
        let (plain, linked) = (UUID(), UUID())
        try library.saveRecipe(plain, arroz())
        try library.saveRecipe(linked, RecipeContent(title: "Fajitas", link: "https://example.com/fajitas"))
        #expect(library.recipe(plain)?.schema == 1)
        #expect(library.recipe(linked)?.schema == 2)
    }

    @Test func `days keep their date in every time zone`() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let lateSunday = Date(timeIntervalSince1970: 1_798_387_200)  // 27 December 2026, 16:00 UTC
        #expect(Day(lateSunday, calendar: tokyo).text == "2026-12-28")
        #expect(Day(text: "2026-12-31").adding(1).text == "2027-01-01")
        #expect(Day(Day(text: "2026-03-29").date).text == "2026-03-29")
    }

    @Test func `a week is filled with liked dishes that weren't just cooked`() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func dish(_ stars: Int?, daysAgo: Double?, _ rim: Rim = .steel) -> WeekIdeas.Dish {
            .init(id: UUID(), rim: rim, cooked: daysAgo.map { [(now.addingTimeInterval(-$0 * 86_400), stars)] } ?? [])
        }
        let (loved, recent, disliked) = (dish(5, daysAgo: 40), dish(5, daysAgo: 2), dish(1, daysAgo: 40))
        let planned = dish(5, daysAgo: 40)
        var random = SystemRandomNumberGenerator()
        let all = [recent, disliked, planned, loved]
        let one = WeekIdeas.fill(1, from: all, taken: [planned.id], now: now, using: &random)
        #expect(one == [loved.id])
        // With few recipes some days stay empty, rather than repeating.
        let week = WeekIdeas.fill(7, from: all, taken: [planned.id], now: now, using: &random)
        #expect(Set(week) == [loved.id, recent.id, disliked.id])
    }

    @Test(arguments: [
        ("Arroz con pollo", true), ("Pollo en salsa verde", true), ("Tacos de papa", true), ("Pasta with butter", true),
        ("Salsa verde de molcajete", false), ("Tomato sauce", false), ("Carrot cake with walnuts", false),
        ("Galletas de avena", false), ("Agua de jamaica", false),
    ])
    func `only dinners fill a week`(title: String, isDinner: Bool) {
        #expect(WeekIdeas.isDinner(title) == isDinner)
    }

    @Test func `several things typed at once are several things`() {
        let items = Grocery.typed("milk, 2 lb chicken, 1,5 kg papas\nnapkins")
        #expect(items.map(\.name) == ["milk", "chicken", "papas", "napkins"])
        #expect(items.map(\.amount) == ["", "2 lb", "1½ kg", ""])
    }

    /// What earlier releases left on phones: build 8, build 14 with the first groceries, and build 15 with a household.
    @Test(arguments: [("StoreV1", 7, 28, 0), ("StoreV2", 1, 1, 1), ("StoreV3", 1, 2, 1)])
    func `opens a library from an earlier release and keeps everything`(
        release: String,
        recipes: Int,
        meals: Int,
        groceries: Int
    ) throws {
        let folder = URL.temporaryDirectory.appending(path: "ComalitoTests/\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = try #require(Bundle.module.url(forResource: "Fixtures/\(release)/library", withExtension: "store"))
        try FileManager.default.copyItem(at: old, to: folder.appending(path: "library.store"))
        let library = try Library(folder: folder, accountID: "me")
        #expect(library.fetch(.init(predicate: #Predicate<RecipeRecord> { !$0.isAtHome })).count == recipes)
        let cooked = library.fetch(.init(predicate: #Predicate<MealRecord> { $0.deletedAt == nil }))
        #expect(cooked.count == meals)
        #expect(cooked.allSatisfy { $0.audience == nil && $0.sharing == .onlyMe })
        try library.addGroceries([Grocery(name: "rice")])
        #expect(
            library.fetch(.init(predicate: #Predicate<GroceryRecord> { $0.deletedAt == nil })).count == groceries + 1
        )
    }
}
