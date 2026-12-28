import Foundation
import SwiftData
import Testing

@testable import ComalitoKit

@Suite struct RecipeMergeTests {
    private static let (garlic, broth, salt) = (UUID(), UUID(), UUID())
    private static let (brown, simmer) = (UUID(), UUID())
    private let base = RecipeContent(
        title: "Pozole",
        servings: 6,
        ingredients: [
            Ingredient(id: garlic, amount: "4", name: "garlic cloves"),
            Ingredient(id: broth, amount: "3 cups", name: "broth"),
            Ingredient(id: salt, amount: "", name: "salt"),
        ],
        steps: [Step(id: brown, text: "Brown the pork."), Step(id: simmer, text: "Simmer.", minutes: 60)]
    )

    private func changed(_ change: (inout RecipeContent) -> Void) -> RecipeContent {
        var content = base
        change(&content)
        return content
    }

    @Test func `changes to different lines are both kept, without a question`() {
        let mine = changed {
            $0.ingredients[0].amount = "6"
            $0.steps[1].minutes = 90
            $0.notes = "For Sunday"
        }
        let theirs = changed {
            $0.ingredients[0].name = "big garlic cloves"
            $0.ingredients[1].amount = "4 cups"
            $0.steps[1].text = "Simmer until soft."
        }
        let merge = RecipeMerge(base: base, mine: mine, theirs: theirs)
        #expect(merge.questions.isEmpty)
        #expect(merge.content.ingredients.map(\.amount) == ["6", "4 cups", ""])
        #expect(merge.content.ingredients[0].name == "big garlic cloves")
        #expect(merge.content.steps[1] == Step(id: Self.simmer, text: "Simmer until soft.", minutes: 90))
        #expect(merge.content.notes == "For Sunday")
    }

    @Test func `the same line changed twice keeps theirs and asks`() throws {
        let mine = changed { $0.ingredients[0].amount = "5" }
        let theirs = changed { $0.ingredients[0].amount = "6" }
        let merge = RecipeMerge(base: base, mine: mine, theirs: theirs)
        #expect(merge.content == theirs)
        let question = try #require(merge.questions.first)
        #expect(merge.questions.count == 1)
        #expect((question.about, question.theirs, question.mine) == ("garlic cloves", "6", "5"))
        #expect(merge.content.answering(question) == mine)
        // Agreeing is not a disagreement.
        #expect(RecipeMerge(base: base, mine: mine, theirs: mine).questions.isEmpty)
    }

    @Test func `added lines land where they were written, and a changed line survives being taken out`() {
        let (oregano, chile) = (UUID(), UUID())
        let mine = changed {
            $0.ingredients.insert(Ingredient(id: oregano, amount: "1 tsp", name: "oregano"), at: 1)
            $0.ingredients.removeAll { $0.id == Self.salt }
            $0.steps[0].text = "Brown the pork in lard."
        }
        let theirs = changed {
            $0.ingredients.append(Ingredient(id: chile, amount: "2", name: "guajillos"))
            $0.steps.removeAll { $0.id == Self.brown }
        }
        let merge = RecipeMerge(base: base, mine: mine, theirs: theirs)
        #expect(merge.content.ingredients.map(\.id) == [Self.garlic, oregano, Self.broth, chile])
        #expect(merge.content.steps.map(\.text) == ["Brown the pork in lard.", "Simmer."])
        #expect(merge.questions.isEmpty)
    }
}

@Suite struct ShoppingTests {
    private func ticked(by person: UUID, minutesAgo: [Double], from now: Date) -> [Grocery] {
        minutesAgo.map {
            var item = Grocery(name: "milk", isChecked: true)
            item.home = .init(checkedBy: person, checkedAt: now.addingTimeInterval(-$0 * 60))
            return item
        }
    }

    @Test func `three ticks in ten minutes are somebody shopping`() {
        let (me, beto, now) = (UUID(), UUID(), Date.now)
        let shopping = Shopping(ticked(by: beto, minutesAgo: [9, 5, 1], from: now), me: me, now: now)
        #expect(shopping?.person == beto)
        #expect(shopping?.until == now.addingTimeInterval(9 * 60))
        #expect(Shopping(ticked(by: beto, minutesAgo: [11, 5, 1], from: now), me: me, now: now) == nil)
        #expect(Shopping(ticked(by: me, minutesAgo: [3, 2, 1], from: now), me: me, now: now) == nil)
    }
}

@MainActor @Suite struct LongEditTests {
    @Test func `somebody else's change isn't undone by an editor that was already open`() throws {
        let library = try temporaryLibrary()
        let (id, garlic, rice) = (UUID(), UUID(), UUID())
        func recipe(garlic amount: String, rice cups: String) -> RecipeContent {
            RecipeContent(
                title: "Arroz",
                ingredients: [
                    Ingredient(id: garlic, amount: amount, name: "garlic"),
                    Ingredient(id: rice, amount: cups, name: "rice"),
                ]
            )
        }
        let start = try library.saveRecipe(id, recipe(garlic: "4", rice: "2 cups"))
        try library.saveRecipe(id, recipe(garlic: "6", rice: "2 cups"))

        // Another line: both stay, and nobody is asked.
        try library.saveRecipe(id, recipe(garlic: "4", rice: "3 cups"), editedFrom: start)
        #expect(library.recipe(id)?.content == recipe(garlic: "6", rice: "3 cups"))
        #expect(library.recipe(id)?.questions == [])

        // The same line: the one that was there stays until it is answered.
        try library.saveRecipe(id, recipe(garlic: "5", rice: "2 cups"), editedFrom: start)
        let question = try #require(library.recipe(id)?.questions.first)
        #expect(library.recipe(id)?.content == recipe(garlic: "6", rice: "3 cups"))
        try library.answer(question, in: id, useMine: true)
        #expect(library.recipe(id)?.content == recipe(garlic: "5", rice: "3 cups"))
        #expect(library.recipe(id)?.questions == [])
    }
}
