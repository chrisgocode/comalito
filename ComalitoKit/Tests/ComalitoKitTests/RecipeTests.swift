import Foundation
import Testing

@testable import ComalitoKit

@Suite struct AmountTests {
    @Test(
        arguments: [
            ("2 cups", 1.5, "3 cups"), ("1 cup", 2, "2 cups"), ("2 cups", 0.5, "1 cup"), ("1/2", 1, "½"),
            ("1 1/2 lb", 2, "3 lb"), ("1½ tazas", 1, "1½ tazas"), ("200g", 1.25, "250 g"), ("2-3", 2, "4–6"),
            ("1 cup", 1.0 / 3, "⅓ cup"), ("one and a half cups", 1, "1½ cups"), ("12", 1.25, "15"), ("some", 3, "some"),
            ("to taste", 2, "to taste"), ("", 2, ""), ("tres cuartos taza", 1, "¾ taza"),
        ] as [(String, Double, String)]
    )
    func `scales as a cook would write it`(text: String, factor: Double, expected: String) {
        #expect(Amount.display(text, scaledBy: factor) == expected)
    }

    @Test func `steps down without reaching zero`() throws {
        var amount = try #require(Amount("1 cup"))
        amount = amount.stepped(up: false)
        #expect(amount.text == "½ cup")
        for _ in 0..<5 { amount = amount.stepped(up: false) }
        #expect(amount.low > 0)
    }
}

@Suite struct RecipeChangeTests {
    private let broth = Ingredient(amount: "3 cups", name: "chicken broth")
    private let garlic = Ingredient(amount: "4", name: "garlic cloves")
    private let step = Step(text: "Boil it.")

    private var original: RecipeContent {
        RecipeContent(title: "Arroz", ingredients: [broth, garlic], steps: [step])
    }

    @Test func `moves a shared unit to the name`() {
        var new = original
        new.ingredients[0].amount = "3 1/2 cups"
        let expected = RecipeChange(id: broth.id, name: "cups chicken broth", old: "3", new: "3½")
        #expect(RecipeChange.between(original, new) == [expected])
    }

    @Test func `reports added, removed and reworded lines`() {
        var new = original
        let olives = Ingredient(amount: "½ cup", name: "olives")
        new.ingredients = [broth, olives]
        new.steps[0].text = "Simmer it."
        #expect(
            RecipeChange.between(original, new) == [
                RecipeChange(id: olives.id, name: "cup olives", old: nil, new: "½"),
                RecipeChange(id: garlic.id, name: "garlic cloves", old: "4", new: nil),
                RecipeChange(id: step.id, isStep: true, name: "", old: "Boil it.", new: "Simmer it."),
            ]
        )
    }

    @Test func `ignores order and spelling of the same amount`() {
        var new = original
        new.ingredients.reverse()
        new.ingredients[1].amount = "3  cup"
        #expect(RecipeChange.between(original, new).isEmpty)
    }
}

@Suite struct StepReaderTests {
    @Test(arguments: [
        ("Cook for 20 minutes.", 20), ("Simmer an hour, covered", 60), ("Bake 1½ hours", 90),
        ("Déjalo media hora", 30), ("Hierve una hora y media", 90), ("Fry five min", 5), ("Cook 10-12 minutes", 12),
        ("Bake for one hour and a half", 90), ("Rest half an hour", 30),
    ])
    func `reads durations`(text: String, minutes: Int) {
        #expect(StepReader.minutes(in: text) == minutes)
    }

    @Test(arguments: ["Heat to 350 degrees", "Add 2 cups of broth", "Cook until soft"])
    func `finds no duration where there is none`(text: String) {
        #expect(StepReader.minutes(in: text) == nil)
    }

    @Test func `lists the ingredients a step mentions`() {
        let recipe = RecipeContent(ingredients: [
            Ingredient(name: "chicken thighs, bone in"), Ingredient(name: "long-grain rice"),
            Ingredient(name: "tomatoes"), Ingredient(name: "small white onion"),
        ])
        let step = Step(text: "Blend the tomato and the onion. Pour over the rice.")
        #expect(
            StepReader.ingredients(for: step, in: recipe).map(\.name) == [
                "long-grain rice", "tomatoes", "small white onion",
            ]
        )
    }

    @Test func `a step about chicken leaves out the chicken broth`() {
        let recipe = RecipeContent(ingredients: [
            Ingredient(amount: "6", name: "chicken thighs"), Ingredient(amount: "3 cups", name: "chicken broth"),
        ])
        let names = { (text: String) in StepReader.ingredients(for: Step(text: text), in: recipe).map(\.name) }
        #expect(names("Salt the chicken and brown it.") == ["chicken thighs"])
        #expect(names("Pour in the broth.") == ["chicken broth"])
    }

    @Test(arguments: [
        ("Salsa verde", Rim.herb), ("Frijoles de la olla", .bean), ("Agua de jamaica", .jamaica), ("Toast", .steel),
    ])
    func `suggests a rim`(title: String, rim: Rim) {
        #expect(Rim.suggested(title: title, ingredients: []) == rim)
    }
}
