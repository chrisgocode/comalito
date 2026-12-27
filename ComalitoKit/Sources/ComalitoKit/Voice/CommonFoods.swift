import Foundation

/// Foods of a home kitchen, in English and Spanish. The model forgets some when it lists ingredients, mostly spices
/// and fats, so `DraftChecker` looks for these in the steps. A food that isn't here is only as safe as the model.
enum CommonFoods {
    private static let englishStems = Set(Words.stems(in: english))
    private static let spanishStems = Set(Words.stems(in: spanish))

    private static func stems(of language: String) -> Set<String> {
        language.hasPrefix("es") ? spanishStems : englishStems
    }

    /// Common foods in the steps that aren't among the ingredients yet, as they are written there.
    static func missing(from ingredients: [String], in steps: [String], language: String) -> [String] {
        var known = Set(ingredients.flatMap(Words.stems))
        var found: [String] = []
        let stems = stems(of: language)
        for step in steps {
            // "Pepper" alone could be a bell pepper, but not after salt.
            if step.contains(/\bsalt,? (?:and|&) (?:black )?pepper\b/.ignoresCase()),
                known.insert("salt+pepper").inserted
            {
                found.append("pepper")
            }
            for word in step.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "/" }) {
                let stem = Words.stem(word)
                if stems.contains(stem), known.insert(stem).inserted {
                    found.append(word.trimmingCharacters(in: .punctuationCharacters).lowercased())
                }
            }
        }
        return found
    }

    /// Sentences about a common food that is nowhere in the recipe. They become notes, so nothing gets lost.
    static func leftOut(of recipe: WrittenRecipe, from said: String, language: String) -> String {
        let written = recipe.ingredients.map(\.name) + recipe.steps.map(\.text)
        var known = Set(written.flatMap(Words.stems))
        var kept: [String] = []
        let stems = stems(of: language)
        said.enumerateSubstrings(in: said.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            // "Tu papá" isn't a potato.
            let foods = Words.stems(in: sentence.replacing(/\bpapás?\b/.ignoresCase(), with: "")).filter {
                stems.contains($0) && !known.contains($0)
            }
            guard !foods.isEmpty, sentence.split(separator: " ").count <= 40 else { return }
            known.formUnion(foods)
            kept.append(sentence.trimmingCharacters(in: .whitespaces))
        }
        return kept.prefix(5).joined(separator: " ")
    }

    // One word each, because a longer name contains its main word. Words with another meaning in a kitchen are left
    // out, such as "stock", "cloves" and "pan", which is bread in Spanish.
    private static let english = """
        salt cumin oregano cinnamon paprika turmeric thyme rosemary basil parsley cilantro coriander nutmeg
        saffron sazon adobo oil butter lard margarine mayonnaise mustard ketchup vinegar honey sugar syrup vanilla
        flour cornstarch yeast eggs milk cream yogurt cheese mozzarella parmesan cheddar broth bouillon water wine
        beer rice pasta spaghetti macaroni noodles lentils beans chickpeas oats tortillas breadcrumbs chicken beef
        pork turkey bacon ham sausage chorizo shrimp fish salmon tuna onion onions garlic tomatoes potatoes carrots
        celery peas spinach kale cabbage lettuce broccoli cauliflower zucchini squash pumpkin eggplant mushrooms
        cucumber avocado ginger jalapeños serranos lemon lime limes orange apple apples banana pineapple mango coconut
        raisins almonds walnuts pecans peanuts chocolate cocoa
        """
    private static let spanish = """
        sal pimienta comino orégano canela pimentón cúrcuma tomillo romero albahaca perejil cilantro epazote laurel
        azafrán sazón adobo aceite mantequilla manteca margarina mayonesa mostaza catsup vinagre miel azúcar piloncillo
        vainilla harina maicena levadura huevo huevos leche crema yogur queso caldo consomé agua vino cerveza arroz
        pasta espagueti fideos lentejas frijoles garbanzos avena tortillas pollo res carne puerco cerdo pavo tocino
        jamón salchicha chorizo camarones pescado salmón atún cebolla ajo ajos tomate jitomate tomatillo papa papas
        zanahoria apio chícharos espinacas repollo lechuga brócoli coliflor calabaza calabacitas elote berenjena
        champiñones nopales pepino aguacate jengibre chile chiles limón limones naranja manzana plátano piña coco
        pasas almendras nueces cacahuates ajonjolí chocolate
        """
}
