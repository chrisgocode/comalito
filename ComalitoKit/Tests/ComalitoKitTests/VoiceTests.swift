import Foundation
import Testing

@testable import ComalitoKit

@Suite struct SelfCorrectionTests {
    @Test(arguments: [
        ("four cloves of garlic, no wait, five cloves of garlic, chopped", "five cloves of garlic, chopped"),
        ("two tomatoes... no, three, and half an onion", "three tomatoes, and half an onion"),
        ("two, no, three tomatoes", "three tomatoes"),
        ("4 cups flour, sorry, I mean 3 cups flour", "3 cups flour"),
        ("dos chiles, no perdón, tres chiles guajillo", "tres chiles guajillo"),
        ("una taza de arroz, digo, dos tazas de arroz", "dos tazas de arroz"),
        ("a cup of milk, actually, two cups of milk", "two cups of milk"),
        ("add £2 of beef", "add 2 pounds of beef"),
    ])
    func `keeps what the speaker settled on`(said: String, meant: String) {
        #expect(SelfCorrections.resolve(Transcript(text: said, language: "en")).text == meant)
    }

    @Test(arguments: [
        "boil two minutes then wait three minutes",
        "no salt, two cups of water and no more than three eggs",
        "two eggs, no sugar, three cups of flour",
        "fry two minutes. No, wait until it is golden",
        "two tomatoes and three onions",
    ])
    func `leaves ordinary speech alone`(said: String) {
        let result = SelfCorrections.resolve(Transcript(text: said, language: "en"))
        #expect(result.text == said)
        #expect(result.corrections.isEmpty)
    }

    @Test func `remembers the moment`() throws {
        let transcript = Transcript(text: "So one ear of corn, two tomatoes... no, three, and an onion", language: "en")
        let correction = try #require(SelfCorrections.resolve(transcript).corrections.first)
        #expect(correction.moment == SpokenMoment(quote: "two tomatoes... no, three", time: 2.5))
        #expect((correction.old, correction.new) == (2, 3))
    }
}

@Suite struct PartsTests {
    @Test func `halves at the sentence nearest the middle, and stops at one sentence`() {
        let halves = RecipeWriter.halve("Cut it. Add two onions and stir. Salt.")
        #expect(halves == ["Cut it.", "Add two onions and stir. Salt."])
        #expect(RecipeWriter.halve("Take off their tails, rinse them and put them in.") == nil)
        // Some recordings come without any punctuation.
        let endless = Array(repeating: "stir", count: 60).joined(separator: " ")
        #expect(RecipeWriter.halve(endless)?.joined(separator: " ") == endless)
    }
}

@Suite struct DraftCheckerTests {
    private func check(_ said: String, _ written: WrittenRecipe, language: String = "en") -> RecipeDraft {
        let transcript = Transcript(text: said, language: language)
        return RecipeWriter.check(written, against: transcript)
    }

    @Test func `removes what was never said`() {
        let draft = check(
            "Brown a pound of chicken with two onions, chopped, for ten minutes.",
            WrittenRecipe(
                title: "Chicken",
                servings: 4,
                ingredients: [
                    .init(quantity: "1", unit: "pound", name: "chicken", preparation: "minced"),
                    .init(quantity: "2", unit: "onions", name: "onions", preparation: "chopped"),
                    .init(quantity: "3", unit: "tablespoons", name: "butter"),
                ],
                steps: [
                    .init(text: "Brown the chicken with the onions.", minutes: 10),
                    .init(text: "Preheat oven, grease baking dish.", minutes: 45),
                ]
            )
        )
        #expect(draft.content.servings == nil)
        #expect(
            draft.content.ingredients.map { "\($0.amount)|\($0.name)" } == ["1 pound|chicken", "2|onions, chopped"]
        )
        #expect(draft.content.steps.map(\.text) == ["Brown the chicken with the onions."])
        #expect(draft.content.steps.first?.minutes == 10)
        #expect(draft.flags.isEmpty)
    }

    @Test(arguments: [
        ("Toast 2 cups of long grain rice", "long grain rice", "2 cups"),
        ("one and a half cups of flour", "flour", "1½ cups"),
        ("a cup and a quarter of milk", "milk", "1¼ cups"),
        ("a can of diced tomatoes and one red bell pepper", "red bell pepper", "1"),
        ("a can of diced tomatoes", "diced tomatoes", "1 can"),
        ("un puño de cilantro picado", "cilantro", "1 puño"),
        ("una taza y media de arroz", "arroz", "1½ tazas"),
        ("cook five minutes with the butter", "butter", "some"),
        ("two onions and butter", "butter", "some"),
        ("a little butter", "butter", "some"),
    ])
    func `reads the amount from the words, not from the model`(said: String, name: String, amount: String) {
        let language = said.contains("un") ? "es" : "en"
        let draft = check(said, WrittenRecipe(ingredients: [.init(name: name)]), language: language)
        #expect(draft.content.ingredients.first?.amount == amount)
    }

    @Test func `does not take the amount of a longer name`() {
        let draft = check(
            "Season with salt and pepper, then one red bell pepper.",
            WrittenRecipe(ingredients: [.init(name: "pepper"), .init(name: "red bell pepper")])
        )
        #expect(draft.content.ingredients.map(\.amount) == ["some", "1"])
    }

    @Test func `tidies steps and drops notes that repeat them`() {
        let draft = check(
            "Oh, and my mom always squeezes a lime on top. The rice is better the next day.",
            WrittenRecipe(
                steps: [.init(text: "Oh, and my mom always squeezes a lime on top.")],
                notes: "My mom always squeezes a lime on top. The rice is better the next day."
            )
        )
        #expect(draft.content.steps.map(\.text) == ["My mom always squeezes a lime on top."])
        #expect(draft.content.notes == "The rice is better the next day.")
    }

    @Test func `keeps servings only when servings were mentioned`() {
        let written = WrittenRecipe(servings: 6, ingredients: [.init(quantity: "6", name: "eggs")])
        #expect(check("Six eggs. It feeds about six people.", written).content.servings == 6)
        #expect(check("Six eggs. Beat them.", written).content.servings == nil)
    }

    @Test func `flags corrected and missing amounts, but not salt`() throws {
        let draft = check(
            "Two tomatoes... no, three, and some salt. Then the queso fresco on top.",
            WrittenRecipe(ingredients: [
                .init(quantity: "3", name: "tomatoes"), .init(name: "salt"), .init(name: "queso fresco"),
            ])
        )
        let lines = draft.content.ingredients
        try #require(lines.map(\.amount) == ["3", "some", "some"])
        #expect(
            draft.flags == [
                .init(
                    id: lines[0].id,
                    reason: .corrected(from: "2"),
                    moment: .init(quote: "Two tomatoes... no, three", time: 0)
                ),
                .init(
                    id: lines[2].id,
                    reason: .missingAmount,
                    moment: .init(quote: "Then the queso fresco on", time: 3.5)
                ),
            ]
        )
    }

    @Test func `flags a correction that only repeats the unit`() {
        let draft = check(
            "Four cups, no wait, three cups of chicken broth and three cups of rice.",
            WrittenRecipe(ingredients: [
                .init(quantity: "3", unit: "cups", name: "chicken broth")
            ])
        )
        #expect(draft.flags.map(\.reason) == [.corrected(from: "4")])
    }

    @Test func `understands fractions however they were said`() {
        let draft = check(
            "A cup and a quarter of milk, one and a half cups of flour, two thirds cup sugar",
            WrittenRecipe(ingredients: [
                .init(quantity: "1 1/4", unit: "cups", name: "milk"),
                .init(quantity: "1.5", unit: "cups", name: "flour"),
                .init(quantity: "2/3", unit: "cup", name: "sugar"),
            ])
        )
        #expect(draft.content.ingredients.map(\.amount) == ["1¼ cups", "1½ cups", "⅔ cup"])
    }

    @Test func `sees that a recording has no recipe`() {
        let draft = check(
            "Is it on? Wait, wait, one second.",
            WrittenRecipe(
                title: "Pancakes",
                ingredients: [.init(quantity: "1", unit: "cup", name: "flour")],
                steps: [.init(text: "Mix flour and milk.")]
            )
        )
        #expect(draft.isEmpty)
    }
}
