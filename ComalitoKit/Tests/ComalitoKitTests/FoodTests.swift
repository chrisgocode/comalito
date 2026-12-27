import Foundation
import Testing

@testable import ComalitoKit

/// One line for one thing to buy, whatever the recipes call it.
@Suite struct FoodTests {
    /// Each line as a recipe has it; the same first letter and colon means the same recipe.
    private func list(_ text: [String]) -> [String] {
        var recipes: [Character: UUID] = [:]
        let items = text.map { line in
            var line = line
            var recipe = UUID()
            if line.dropFirst().first == ":", let letter = line.first {
                recipe = recipes[letter] ?? recipe
                recipes[letter] = recipe
                line.removeFirst(2)
            }
            var item = Grocery(Ingredient(line: line))
            item.recipeID = recipe
            return item
        }
        return GroceryLine.lines(items).map { [$0.amount, $0.name].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    @Test(arguments: [
        // What comes out of a whole one.
        (["1 egg yolk", "1 large egg"], ["2 eggs"]),
        (["a:3 egg yolks", "a:2 egg whites"], ["3 eggs"]),
        (["a:3 egg yolks", "b:2 egg whites"], ["5 eggs"]),
        (["a:2 eggs", "a:1 egg yolk", "a:1 egg white, beaten"], ["3 eggs"]),
        (["2 yemas de huevo", "3 huevos"], ["5 huevos"]),
        (["1 huevo", "2 large eggs"], ["3 huevos"]),
        (["1 egg yolk"], ["1 egg"]),
        (["1 dozen eggs", "2 egg yolks"], ["14 eggs"]),
        (["1 carton egg whites", "2 eggs"], ["1 carton egg whites", "2 eggs"]),
        (["a:juice of 1 lemon", "a:zest of 1 lemon"], ["1 lemon"]),
        (["2 tbsp fresh lemon juice", "1 tsp lemon zest"], ["1 lemon"]),
        (["a:2 tbsp lemon juice", "a:1 tsp grated lemon zest", "b:1 lemon, cut into wedges"], ["2 lemons"]),
        (["juice of 2 limes", "1 lime", "1 lime wedge"], ["4 limes"]),
        (["2 cups orange juice", "1 orange"], ["2 cups orange juice", "1 orange"]),
        (["jugo de 2 limones", "1 limón"], ["3 limones"]),
        // Two names for one thing.
        (["2 scallions", "3 green onions", "1 spring onion"], ["6 green onions"]),
        (["1 cup garbanzo beans", "1 can chickpeas"], ["2 cans chickpeas"]),
        (["1 cup chicken stock", "2 cups chicken broth"], ["3 cups chicken broth"]),
        (["1 cup AP flour", "2 cups all-purpose flour", "½ cup flour"], ["3½ cups flour"]),
        (["1 lb ground beef", "½ lb minced beef", "8 oz lean ground beef"], ["2 lb lean ground beef"]),
        (["2 cebollas", "1 large yellow onion, diced"], ["3 cebollas"]),
        (["3 jitomates", "2 roma tomatoes"], ["5 roma tomatoes"]),
        (["2 dried guajillo chiles", "3 chiles guajillo"], ["5 guajillo chiles"]),
        (["1 tsp ground cumin", "2 tsp cumin", "1 cdita comino molido"], ["1⅓ tbsp cumin"]),
        (["1 red pepper", "1 red bell pepper"], ["2 red bell peppers"]),
        // The particular one serves both, but opposites don't.
        (["1 stick butter", "4 tbsp unsalted butter, melted"], ["1½ sticks unsalted butter"]),
        (["1 cup salted butter", "1 cup unsalted butter"], ["1 cup salted butter", "1 cup unsalted butter"]),
        (["2 chicken thighs", "4 chicken thighs, boneless, skinless"], ["6 boneless skinless chicken thighs"]),
        (
            ["4 bone-in chicken thighs", "4 boneless chicken thighs"],
            [
                "4 bone-in chicken thighs", "4 boneless chicken thighs",
            ]
        ),
        (
            ["1 cup light brown sugar", "1 cup dark brown sugar", "1 cup brown sugar"],
            [
                "2 cups light brown sugar", "1 cup dark brown sugar",
            ]
        ),
        // Measured in different ways.
        (["3 cloves garlic, minced", "2 garlic cloves", "1 tbsp minced garlic"], ["8 cloves garlic"]),
        (["1 head garlic", "3 cloves garlic"], ["2 heads garlic"]),
        (["1 cup chopped onion", "1 onion"], ["2 onions"]),
        (["½ cup chopped cilantro", "1 bunch cilantro", "2 tbsp cilantro leaves"], ["2 bunches cilantro"]),
        (["2 stalks celery", "1 cup diced celery"], ["5 stalks celery"]),
        (["100 g butter", "½ cup butter"], ["214 g butter"]),
        (["1 cup sugar", "100 g sugar"], ["1½ cups sugar"]),
        (["2 lb potatoes", "3 potatoes"], ["8 potatoes"]),
        (["1 lb chicken breast", "2 chicken breasts"], ["2 lb chicken breasts"]),
        (["1 cup milk", "250 ml whole milk", "1 gallon milk"], ["1¼ gallons whole milk"]),
        (["1 can coconut milk", "½ cup coconut milk"], ["2 cans coconut milk"]),
        (["3 cups cooked rice", "1 cup long-grain rice"], ["2 cups long-grain rice"]),
        (["1 cup plus 2 tbsp sugar", "2 tbsp sugar"], ["1¼ cups sugar"]),
        (["1 tsp salt", "1 pinch kosher salt", "salt, to taste"], ["1 tsp kosher salt"]),
        (["1 lb pork shoulder", "500 g pork shoulder"], ["2¼ lb pork shoulder"]),
        (["8 slices bacon", "½ lb bacon"], ["1 lb bacon"]),
        (["1 cup shredded cheddar", "8 oz cheddar"], ["12 oz cheddar"]),
        (["1 small head of garlic", "2 cloves garlic"], ["2 heads garlic"]),
        (
            ["1 lb boneless, skinless chicken breasts", "2 lbs chicken breast"],
            ["3 lb boneless skinless chicken breasts"]
        ),
        (["2–3 carrots", "1 carrot"], ["3–4 carrots"]),
    ])
    func `one thing to buy is one line`(written: [String], expected: [String]) { #expect(list(written) == expected) }

    /// Each pair shares a word and nothing else.
    @Test(arguments: [
        ("2 eggs", "1 lb egg noodles"), ("1 egg", "1 eggplant"), ("1 cup butter", "1 cup peanut butter"),
        ("1 cup butter", "1 can butter beans"), ("1 cup milk", "1 cup coconut milk"),
        ("1 cup rice", "1 tbsp rice vinegar"),
        ("1 onion", "1 red onion"), ("1 onion", "1 tsp onion powder"), ("1 onion", "4 green onions"),
        ("2 cloves garlic", "1 tsp garlic powder"), ("3 cloves garlic", "3 whole cloves"),
        ("2 tomatoes", "1 can tomatoes"), ("2 tomatoes", "1 tbsp tomato paste"),
        ("2 tomatoes", "1 cup cherry tomatoes"),
        ("1 potato", "1 sweet potato"), ("1 tbsp ginger", "1 tsp ground ginger"), ("1 cup sugar", "1 cup brown sugar"),
        ("1 cup sugar", "1 cup powdered sugar"), ("1 cup flour", "1 cup whole wheat flour"),
        ("1 cup cream", "8 oz cream cheese"), ("1 cup cream", "1 cup sour cream"),
        ("1 bunch cilantro", "1 tsp ground coriander"),
        ("3 sprigs thyme", "1 tsp dried thyme"), ("3 sprigs thyme", "1 tsp thyme"), ("1 lb ground beef", "1 lb beef"),
        ("2 lb chicken breast", "2 cups chicken broth"), ("1 chicken breast", "1 chicken thigh"),
        ("1 lemon", "1 tsp lemon pepper"), ("1 lemon", "2 stalks lemongrass"), ("1 pepper", "1 tsp pepper"),
        ("1 cup black beans", "1 cup dried black beans"), ("8 corn tortillas", "8 flour tortillas"),
        ("1 tsp paprika", "1 tsp smoked paprika"), ("1 ear corn", "1 cup cornstarch"), ("1 limón", "1 lemon"),
        ("1 cup parmesan", "1 cup mozzarella"), ("1 cup milk", "1 cup chocolate milk"), ("1 lime", "4 lime leaves"),
        ("1 tsp baking soda", "1 tsp baking powder"), ("1 cup black beans", "1 cup green beans"),
        ("1 orange", "1 orange bell pepper"), ("1 tbsp olive oil", "1 tbsp vegetable oil"),
        ("1 cup crema", "1 cup heavy cream"), ("1 tsp oregano", "1 tbsp fresh oregano"),
    ])
    func `a shared word isn't the same food`(first: String, second: String) {
        #expect(list([first, second]).count == 2)
    }

    /// Alone on the list, a line stays as the recipe wrote it.
    @Test(arguments: [
        "2 large eggs", "1 lb chicken thighs", "1 gallon milk", "¼ cup olive oil", "2 cans black beans",
        "1 pinch saffron",
        "napkins", "3 tortas", "1 cup brown sugar", "1200 g flour", "2 cinnamon sticks", "1 bay leaf",
        "12 oz spaghetti",
    ])
    func `one line alone is left alone`(line: String) { #expect(list([line]) == [line]) }

    /// These read well in a recipe, but nobody buys a cup of onion.
    @Test(arguments: [
        ("1 cup chopped onion", "1 onion"), ("2 tbsp lime juice", "1 lime"),
        ("¼ cup chopped cilantro", "1 bunch cilantro"),
        ("2 cups diced carrots", "5 carrots"), ("1 tbsp chopped parsley", "1 bunch parsley"),
        ("zest of one orange", "1 orange"),
    ])
    func `says what the shop sells`(written: String, bought: String) { #expect(list([written]) == [bought]) }

    @Test func `the table has no mistakes`() {
        #expect(Lexicon.shared.problems == [])
        #expect(Lexicon.shared.foods.count > 120)
    }

    @Test func `order on the list doesn't change what is bought`() {
        let lines = ["1 egg yolk", "2 large eggs", "1 cup butter", "1 stick unsalted butter", "1 cup salted butter"]
        let expected = Set(list(lines))
        for _ in 0..<20 { #expect(Set(list(lines.shuffled())) == expected) }
    }

    @Test func `something kept apart stays apart`() {
        var yolk = Grocery(name: "egg yolks", amount: "2")
        yolk.isApart = true
        #expect(GroceryLine.lines([yolk, Grocery(name: "eggs", amount: "3")]).map(\.amount) == ["2", "3"])
    }

    /// The list is put together again on every redraw.
    @Test func `a long list takes no time`() {
        let foods = [
            "egg yolks", "large eggs", "chopped onion", "unsalted butter", "lemon juice", "mystery sauce", "ajo",
        ]
        let items = (0..<700).map {
            Grocery(name: "\(foods[$0 % 7]) \($0 % 21 / 7 == 0 ? "" : "fresh")", amount: "\($0 % 5 + 1) cups")
        }
        _ = GroceryLine.lines(items)
        let time = ContinuousClock().measure { _ = GroceryLine.lines(items) }
        print("700 groceries: \(time)")
        #expect(time < .milliseconds(100))
    }
}
