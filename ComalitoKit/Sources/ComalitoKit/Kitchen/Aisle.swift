import Foundation

/// Where something is in a shop. In the order most shops are walked.
public enum Aisle: String, CaseIterable, Codable, Sendable {
    case produce, bakery, meat, dairy, pantry, spices, frozen, drinks, household, other

    /// Guesses from the words, in English and Spanish. `unit` helps: a can of tomatoes isn't with the tomatoes.
    public static func of(_ name: String, unit: String = "") -> Aisle {
        let words = Words.stems(in: name.split(separator: ",").first.map(String.init) ?? name)
        let all = Set(words)
        if !all.isDisjoint(with: ["frozen", "congelado", "congelada"]) { return .frozen }
        for (phrase, aisle) in phrases where all.isSuperset(of: phrase) { return aisle }
        let isDry = !all.isDisjoint(with: ["dried", "dry", "ground", "powdered", "seco", "seca", "molido", "molida"])
        // "Chicken broth" is broth, and so is "caldo de pollo".
        let headFirst = all.contains("de") || all.contains("del")
        let found = (headFirst ? words : words.reversed()).lazy.compactMap { places[$0] }.first
        if ["can", "tin", "jar", "lata"].contains(Words.stem(unit)), found != .drinks { return .pantry }
        if isDry, let herb = words.first(where: herbs.contains), !herb.isEmpty { return .spices }
        return found ?? .other
    }

    /// Two words that together mean something else than their last one.
    private static let phrases: [(Set<String>, Aisle)] = [
        (["coconut", "milk"], .pantry), (["coconut", "cream"], .pantry), (["leche", "coco"], .pantry),
        (["condensed", "milk"], .pantry), (["evaporated", "milk"], .pantry), (["leche", "condensada"], .pantry),
        (["leche", "evaporada"], .pantry), (["peanut", "butter"], .pantry), (["almond", "butter"], .pantry),
        (["butter", "bean"], .pantry), (["green", "bean"], .produce), (["bell", "pepper"], .produce),
        (["black", "pepper"], .spices), (["white", "pepper"], .spices), (["cayenne", "pepper"], .spices),
        (["salt", "pepper"], .spices), (["ice", "cream"], .frozen), (["cream", "tartar"], .spices),
        (["lemon", "juice"], .produce), (["lime", "juice"], .produce), (["orange", "juice"], .produce),
        (["jugo", "limon"], .produce), (["jugo", "naranja"], .produce), (["chile", "polvo"], .spices),
        (["baking", "powder"], .pantry), (["cocoa", "powder"], .pantry), (["corn", "tortilla"], .bakery),
        (["red", "pepper", "flake"], .spices), (["sesame", "seed"], .spices), (["paper", "towel"], .household),
        (["crema", "cacahuate"], .pantry), (["bay", "leaf"], .spices), (["bay", "leave"], .spices),
        (["hoja", "laurel"], .spices),
    ]

    private static let herbs: Set<String> = [
        "oregano", "thyme", "rosemary", "basil", "parsley", "cilantro", "coriander", "dill", "sage", "mint", "ginger",
        "tomillo", "romero", "albahaca", "perejil", "jengibre", "chile", "chili", "epazote", "marjoram", "mejorana",
    ]

    private static let places: [String: Aisle] = {
        let lists: [(Aisle, String)] = [
            (
                .produce,
                """
                onion shallot scallion leek garlic tomato tomatillo potato yam carrot celery pepper pea spinach kale
                chard arugula cabbage lettuce broccoli cauliflower zucchini courgette squash pumpkin eggplant aubergine
                mushroom cucumber avocado ginger jalapeno serrano habanero poblano lemon lime orange apple banana
                pineapple mango papaya pear peach plum grape melon watermelon strawberry blueberry raspberry berry
                berries radish beet beetroot turnip corn asparagus artichoke fennel basil parsley cilantro coriander
                mint dill thyme rosemary sage chive lemongrass okra herb salad sprout chili nopal
                cebolla cebollin cebollita ajo jitomate tomate papa camote zanahoria apio chicharo espinaca acelga
                repollo col lechuga brocoli coliflor calabaza calabacita elote berenjena champinon hongo seta pepino
                aguacate jengibre chile limon naranja manzana platano pina sandia pera durazno uva fresa rabano
                betabel ejote perejil albahaca menta hierbabuena epazote nabo chayote jicama verdolaga quelite
                """
            ),
            (
                .bakery,
                """
                bread baguette bun roll pita naan tortilla bagel brioche sourdough croissant ciabatta wrap tostada
                pan bolillo telera pambazo
                """
            ),
            (
                .meat,
                """
                chicken beef pork turkey bacon ham sausage chorizo steak lamb veal duck mince brisket rib thigh
                drumstick wing breast tenderloin shrimp prawn fish salmon tuna cod tilapia crab squid octopus mussel
                clam scallop meat meatball prosciutto pancetta salami skirt flank chuck
                pollo res carne puerco cerdo pavo tocino jamon salchicha bistec arrachera costilla pechuga muslo
                camaron pescado atun bacalao pulpo calamar cordero ternera longaniza chicharron
                """
            ),
            (
                .dairy,
                """
                milk cream yogurt yoghurt cheese mozzarella parmesan cheddar feta ricotta mascarpone gouda butter
                buttermilk egg margarine creme tofu
                leche crema yogur queso mantequilla huevo requeson panela oaxaca cotija jocoque nata
                """
            ),
            (
                .pantry,
                """
                rice pasta spaghetti macaroni penne noodle lentil bean chickpea oat quinoa couscous breadcrumb crumb
                flour sugar cornstarch starch yeast honey syrup molasses vinegar oil mayonnaise mustard ketchup sauce
                salsa paste puree broth stock bouillon soup lard shortening raisin almond walnut pecan peanut cashew
                pistachio nut chocolate cocoa jam jelly cracker chip cereal masa olive caper pickle passata soda
                gelatin hominy tahini miso date seed sprinkle marshmallow agave
                arroz fideo espagueti lenteja frijol garbanzo avena harina azucar piloncillo maicena levadura miel
                vinagre aceite manteca mayonesa mostaza catsup caldo consome pasa almendra nuez cacahuate
                aceituna alcaparra galleta mermelada pozole maiz ajonjoli grenetina pure
                """
            ),
            (
                .spices,
                """
                salt cumin oregano cinnamon paprika turmeric nutmeg saffron clove cardamom allspice anise curry
                seasoning powder spice extract vanilla cayenne peppercorn masala adobo sazon msg guajillo ancho
                pasilla arbol chipotle morita
                sal pimienta comino canela pimenton curcuma azafran clavo anis vainilla laurel
                """
            ),
            (
                .drinks,
                """
                wine beer juice water coffee tea tequila mezcal rum vodka cola lemonade sparkling
                vino cerveza jugo agua cafe te refresco ron jamaica hibiscus
                """
            ),
            (
                .household,
                """
                foil parchment napkin soap detergent sponge towel bag candle toothpick battery shampoo
                servilleta jabon detergente esponja aluminio
                """
            ),
        ]
        var places: [String: Aisle] = [:]
        for (aisle, words) in lists {
            for word in words.split(whereSeparator: \.isWhitespace) { places[Words.stem(word)] = aisle }
        }
        return places
    }()

    /// A newer app may know more aisles.
    public init(from decoder: any Decoder) throws {
        self = Aisle(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}
