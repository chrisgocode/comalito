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

/// A plain model makes these mistakes with real family recordings.
@Suite struct MessyRecordingTests {
    private func check(_ said: String, foods: [String] = [], steps: [String] = [], language: String = "es")
        -> RecipeDraft
    {
        let written = WrittenRecipe(
            ingredients: foods.map { .init(name: $0) },
            steps: steps.map { .init(text: $0) }
        )
        return RecipeWriter.check(written, against: Transcript(text: said, language: language))
    }

    @Test func `the stove and the pots aren't ingredients`() {
        let draft = check(
            "Echas el espagueti en el sartén y le pones la mecha bien bajita",
            foods: ["espagueti", "mecha", "sartén"]
        )
        #expect(draft.content.ingredients.map(\.name) == ["espagueti"])
        let english = check(
            "Melt butter in a hot pan on low heat",
            foods: ["butter", "hot pan", "heat"],
            language: "en"
        )
        #expect(english.content.ingredients.map(\.name) == ["butter"])
    }

    @Test func `drops foods and words nobody said`() {
        let draft = check(
            "Si está muy espeso le pones leche y un chorrito de aceite",
            foods: ["Especias", "Leche", "Aceite vegetal"]
        )
        #expect(draft.content.ingredients.map(\.name) == ["leche", "aceite"])
    }

    @Test func `lists a food once, by its fullest name`() {
        let draft = check(
            "Una crema del vaquero. Echas la crema. Un tomate. Luego seis tomates verdes",
            foods: ["crema", "crema del vaquero", "tomate", "tomates verdes"]
        )
        #expect(draft.content.ingredients.map(\.name) == ["crema del vaquero", "tomate", "tomates verdes"])
    }

    @Test func `an amount belongs to the food right after it`() {
        let draft = check(
            "En una cazuela derrites dos cucharadas de mantequilla con un cubito de caldo y una bolsita de sopa de pollo",
            foods: ["mantequilla", "caldo", "pollo"]
        )
        #expect(draft.content.ingredients.map(\.amount) == ["2 cucharadas", "1 cubito", "algo"])
    }

    @Test(
        arguments: [
            ("Cocer la pasta durante 8 minutos a fuego medio.", "Cocer la pasta."),
            ("Mover la pasta durante 5 minutos.", "Mover la pasta durante 5 minutos."),
            ("Dejar la pasta a fuego bajo.", "Dejar la pasta a fuego bajo."),
            ("Hornear la pasta a 180 °C.", "Hornear la pasta."),
            ("Ya es todo.", nil),
        ] as [(String, String?)]
    )
    func `removes times and heat nobody said`(step: String, kept: String?) {
        let said = "Pones a cocer la pasta con media cebolla, la mueves cinco minutos y la dejas con la lumbre bajita"
        #expect(check(said + ". La metes a hornear. Ya es todo", steps: [step]).content.steps.first?.text == kept)
    }

    @Test(
        arguments: [
            ("Eso es para como para cuatro personas", 4), ("It feeds about six people", 6), ("Rinde para 8", 8),
            ("Calientas tres tortillas por persona", nil), ("Le pones dos tomates", nil),
        ] as [(String, Int?)]
    )
    func `hears how many it serves`(said: String, servings: Int?) {
        #expect(check(said).content.servings == servings)
    }

    @Test func `finds common foods the model forgot`() {
        let steps = ["Derretir la mantequilla con sal.", "Echar el caldo de pollo."]
        #expect(CommonFoods.missing(from: ["caldo de pollo"], in: steps, language: "es") == ["mantequilla", "sal"])
        let pepper = CommonFoods.missing(from: ["red bell pepper"], in: ["Add salt and pepper."], language: "en")
        #expect(Set(pepper) == ["salt", "pepper"])
    }

    @Test func `keeps what isn't in any step as a note`() {
        let recipe = WrittenRecipe(ingredients: [.init(name: "rice")], steps: [.init(text: "Cook the rice.")])
        let said = "Cook the rice. My mom always squeezes a lime on top. Ask your dad."
        #expect(
            CommonFoods.leftOut(of: recipe, from: said, language: "en") == "My mom always squeezes a lime on top."
        )
        let papa = CommonFoods.leftOut(of: recipe, from: "Ahí tiene tu papá.", language: "es")
        #expect(papa.isEmpty)
    }

    @Test func `reads the lines of an answer`() {
        #expect(
            RecipeWriter.lines(in: "**Pasos:**\n1. Cortar\n- 2 papas\n\n  • Sal  ") == ["Cortar", "2 papas", "Sal"]
        )
    }

    @Test func `notices when most of a recording is missing`() {
        let part = """
            Pones a cocer el espagueti con sal y aceite. Asas los chiles en el comal, los pelas y les quitas las \
            semillas. En la licuadora echas el queso, la crema, los chiles, un ajo y un cubito de pollo. Si está espeso \
            le pones leche. Lo mueles bien molido. Derrites la mantequilla en el sartén, echas la salsa y luego el \
            espagueti arriba. Bajas la lumbre y lo dejas ahí un ratito hasta que esté.
            """
        #expect(RecipeWriter.leavesOutTooMuch(["Echas el espagueti arriba.", "Lo dejas ahí."], of: part))
        let whole = [
            "Cocer el espagueti con sal y aceite.", "Asar los chiles en el comal, pelarlos y quitar las semillas.",
            "Licuar queso, crema, chiles, ajo, cubito de pollo y leche.", "Derretir mantequilla y echar la salsa.",
        ]
        #expect(!RecipeWriter.leavesOutTooMuch(whole, of: part))
    }
}

@Suite struct DishNameTests {
    @Test(arguments: [
        // Said, title, foods, whether the title is a name the speaker gave it
        ("So this is my mom's arroz con pollo. Take the chicken", "Arroz con pollo", ["arroz", "pollo"], true),
        ("Esta es la receta del pollo. Agarras seis piezas de pollo", "Pollo", ["pollo"], true),
        ("Vamos a hacer calabacitas con queso", "Calabacitas con queso", ["calabacitas", "queso"], true),
        ("Okay, so, birria. You take three pounds of beef", "Birria", ["beef"], true),
        ("Hoy vamos a hacer pozole", "Pozole", ["maíz"], true),
        ("Una cuchara que uso para servir panocha que está ahí", "Panocha", ["pollo"], false),
        ("Agarras seis piezas de pollo", "Piezas de pollo", ["pollo"], false),
        ("Le bajas a la llama y pones la olla tapada", "Olla tapada", ["pollo"], false),
        ("Cook the chicken with rice and salt", "Chicken with rice", ["chicken", "rice"], false),
        ("Agarras seis piezas de pollo con ajo", "Receta de pollo", ["pollo", "ajo"], false),
        ("Agarras seis piezas de pollo y dos zanahorias", "Pollo con verduras", ["pollo", "zanahorias"], false),
    ])
    func `marks a name that nobody said`(said: String, title: String, foods: [String], isSaid: Bool) {
        let written = WrittenRecipe(title: title, ingredients: foods.map { .init(name: $0) })
        let draft = RecipeWriter.check(written, against: Transcript(text: said, language: "es"))
        #expect(draft.nameCheck == (isSaid ? nil : .suggested))
    }

    @Test func `shows no name while writing until it is sure`() {
        func title(_ title: String, _ said: String) -> String {
            let transcript = Transcript(text: said, language: "es")
            let checker = DraftChecker(transcript: transcript, resolved: SelfCorrections.resolve(transcript))
            let written = WrittenRecipe(title: title, ingredients: [.init(name: "pollo")])
            return checker.check(written, finished: false).content.title
        }
        #expect(title("Panocha", "Una cuchara para servir panocha. Agarras el pollo") == "")
        #expect(title("Pollo con verduras", "Agarras el pollo") == "")
        #expect(title("Tinga de pollo", "Esta es la tinga de pollo de mi mamá") == "Tinga de pollo")
    }

    @Test func `a name found by asking has to be introduced`() {
        let keys = "luego la salsa verde encima y asi queda el pollo de mi tia".split(separator: " ").map(String.init)
        #expect(!DishName.isSaid("Salsa verde", in: keys, foods: [], mustBeIntroduced: true))
        #expect(DishName.isSaid("Pollo de mi tía", in: keys, foods: ["pollo"], mustBeIntroduced: true))
    }

    @Test(
        arguments: [
            ("El pollo guisado de mi tía.", "Pollo guisado de mi tía"), ("“Sunday gravy”", "Sunday gravy"),
            ("NONE", nil), ("None.", nil), ("", nil),
            ("The speaker never really says what the dish that they are making is called", nil),
        ] as [(String, String?)]
    )
    func `reads the answer`(text: String, name: String?) { #expect(DishName.answer(text) == name) }

    @Test(
        arguments: [
            ("Pollo de mamá", "Pollo de mamá"), ("rice_from_papá", "Rice from papá"), ("Tres leches 2", "Tres leches"),
            ("Mole (1)", "Mole"), ("Birria 2024-05-01", "Birria"), ("Caldo copy", "Caldo"),
            ("7 layer dip", "7 layer dip"),
            ("New Recording 12", nil), ("Nueva grabación", nil), ("Recording", nil), ("Nota de voz 3", nil),
            ("PTT-20240501-WA0003", nil), ("WhatsApp Audio 2024-05-01 at 10.32.11", nil), ("AUD-20240501-WA0003", nil),
            ("8F14E45F-CEEA-467F-A0E6-1B2C3D4E5F60", nil), ("20240501 103211", nil), ("1284 Elm St", nil),
            ("Calle Hidalgo", nil), ("Elm Street 4", nil), ("", nil),
        ] as [(String, String?)]
    )
    func `tells a chosen name from one the phone made up`(file: String, name: String?) {
        #expect(DishName.fromFile(file) == name)
    }

    @Test func `the recording's name comes after a said one and before a suggestion`() {
        let content = RecipeContent(title: "Pollo con papas", ingredients: [Ingredient(amount: "6", name: "pollo")])
        var said = RecipeDraft(content: content)
        said.use(recordingName: "Pollo de mamá")
        #expect(said.content.title == "Pollo con papas")

        var fitting = RecipeDraft(content: content, nameCheck: .suggested)
        fitting.use(recordingName: "Pollo de mamá")
        #expect((fitting.content.title, fitting.nameCheck) == ("Pollo de mamá", nil))

        // It may be where it was recorded.
        var unclear = RecipeDraft(content: content, nameCheck: .suggested)
        unclear.use(recordingName: "Casa de mamá")
        #expect(unclear.content.title == "Casa de mamá")
        #expect(unclear.nameCheck == .fromRecording(suggestion: "Pollo con papas"))
        #expect(unclear.checks == 1)
    }

    @Test func `opens drafts from before names were checked`() throws {
        let old =
            #"{"content":{"title":"Mole","ingredients":[],"steps":[],"notes":"","rim":"bean"},"flags":[],"isByHand":false}"#
        let draft = try #require(JSON.decode(RecipeDraft.self, from: Data(old.utf8)))
        #expect((draft.content.title, draft.nameCheck) == ("Mole", nil))
    }
}
