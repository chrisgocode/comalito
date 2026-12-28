/// What the common foods are called, and how much one of them gives. One food a line, fields separated by "|".
///
/// - The first field is the name: one / several / uno / varios. An empty plural means it isn't counted.
/// - `also`, `es`: other names, in English and Spanish. Sizes, freshness and cutting words needn't be listed.
/// - `weighed`: sold by weight, so weight wins when recipes disagree.
/// - `each`: bought by the piece. What one weighs, and how much it gives once cut up.
/// - `as`: the word for a piece, when it isn't the food itself: a clove, a bunch.
/// - `cup`: what a cup weighs, so that grams and cups add up.
/// - `pack`: the word for several pieces, or a packet, and how many pieces or millilitres it holds.
/// - `units`: other words for an amount, in pieces or millilitres.
/// - `kinds`: words that narrow it down. "Butter" and "unsalted butter" are one line, unsalted and salted are two.
/// - `kinded`: means this food only together with a kind: "red pepper", but not "pepper".
/// - `part x`: comes out of a whole one. With millilitres, how much one gives.
/// - `times x`: what it swells to when cooked.
/// - `herb`, `spice`, `shelf`: grows in bunches; ground or dried anyway; comes in a can anyway.
enum FoodTable {
    static let text = """
        egg/eggs/huevo/huevos | also hard boiled egg, boiled egg, egg wash | es huevo de gallina, huevo cocido | each 50g 50ml | part yolk 18ml: egg yolk, yolk, yema, yema de huevo | part white 30ml: egg white, white of egg, clara, clara de huevo
        lemon/lemons/limón amarillo/limones amarillos | each 100g | units wedge:0.125, slice:0.1 | part juice 45ml: lemon juice, juice of lemon, juice from lemon, jugo de limón amarillo | part zest 15ml: lemon zest, zest of lemon, lemon peel, lemon rind, ralladura de limón amarillo | part whole: lemon juice and zest, zest and juice of lemon, juice and zest of lemon, lemon zest and juice | part wedge: lemon wedge, lemon slice | also meyer lemon
        lime/limes/lima/limas | each 70g | units wedge:0.125, slice:0.1 | part juice 30ml: lime juice, juice of lime, juice from lime, jugo de lima | part zest 10ml: lime zest, zest of lime, lime peel, ralladura de lima | part whole: lime juice and zest, zest and juice of lime, juice and zest of lime, lime zest and juice | part wedge: lime wedge, lime slice | also key lime
        limón/limones/limón/limones | each 70g | units rodaja:0.1, wedge:0.125 | part juice 30ml: jugo de limón, zumo de limón | part zest 10ml: ralladura de limón, cáscara de limón | part whole: jugo y ralladura de limón, ralladura y jugo de limón
        orange/oranges/naranja/naranjas | each 180g | units wedge:0.125, slice:0.125 | part juice 75ml max3: orange juice, juice of orange, juice from orange, jugo de naranja, zumo de naranja | part zest 20ml: orange zest, zest of orange, orange peel, ralladura de naranja | part whole: orange juice and zest, zest and juice of orange, juice and zest of orange | also navel orange
        garlic//ajo/ | each 5g 5ml | as clove/cloves/diente/dientes | pack head/heads/cabeza/cabezas 10 | units bulb:10 | also garlic clove, clove of garlic, crushed garlic, garlic bulb | es diente de ajo, ajo molido fresco
        onion/onions/cebolla/cebollas | each 150g 240ml | also white onion, yellow onion, brown onion, spanish onion, sweet onion, vidalia onion, cooking onion | es cebolla blanca, cebolla amarilla
        red onion/red onions/cebolla morada/cebollas moradas | each 150g 240ml | also purple onion | es cebolla roja
        green onion/green onions/cebollita de cambray/cebollitas de cambray | each 15g 15ml | pack bunch/bunches/manojo/manojos 7 | units stalk:1 | also scallion, spring onion, salad onion | es cebollín, cebolla de verdeo, cebolla cambray, cebolla verde
        shallot/shallots/chalota/chalotas | each 30g 40ml | also eschalot | es chalote, echalote
        tomato/tomatoes/jitomate/jitomates | each 125g 180ml | kinds roma, plum, heirloom, beefsteak, vine, saladette, guaje | es tomate, tomate rojo, jitomate bola
        cherry tomato/cherry tomatoes/jitomate cherry/jitomates cherry | cup 150g | also grape tomato | es tomate cherry, jitomate uva
        tomatillo/tomatillos/tomate verde/tomates verdes | each 35g 50ml | es tomatillo, miltomate
        crushed tomatoes//jitomate triturado/ | shelf | pack can/cans/lata/latas 800 | also crushed tomato | es tomate triturado, puré de tomate
        tomato paste//pasta de tomate/ | shelf | pack can/cans/lata/latas 160 | cup 260g | also tomato concentrate | es concentrado de tomate, pasta de jitomate
        tomato sauce//salsa de tomate/ | shelf | pack can/cans/lata/latas 240 | cup 245g | es puré de jitomate
        potato/potatoes/papa/papas | each 200g 240ml | kinds russet, yukon gold, red, baby, new, idaho, cambray | also white potato, gold potato | es patata, papa blanca
        sweet potato/sweet potatoes/camote/camotes | each 200g 240ml | also yam | es batata, boniato
        carrot/carrots/zanahoria/zanahorias | each 60g 110ml | units stick:0.17 | also carrot stick
        celery//apio/ | each 40g 100ml | as stalk/stalks/rama/ramas | pack bunch/bunches/manojo/manojos 9 | units rib:1, head:9, stick:1, tallo:1, sprig:1, branch:1 | also celery stalk, celery rib, celery stick, stalk celery | es rama de apio, tallo de apio, apio en rama
        bell pepper/bell peppers/pimiento/pimientos | each 160g 240ml | kinds red, green, yellow, orange, rojo, verde, amarillo | kinded pepper | also sweet pepper, capsicum | es pimiento morrón, morrón, pimentón fresco
        jalapeño/jalapeños/chile jalapeño/chiles jalapeños | each 15g 20ml | also jalapeno pepper, jalapeno chile | es cuaresmeño, chile cuaresmeño
        serrano/serranos/chile serrano/chiles serranos | each 7g 10ml | also serrano pepper, serrano chile
        habanero/habaneros/chile habanero/chiles habaneros | each 8g 10ml | also habanero pepper, habanero chile
        poblano/poblanos/chile poblano/chiles poblanos | each 100g 140ml | also poblano pepper, poblano chile
        guajillo chile/guajillo chiles/chile guajillo/chiles guajillos | each 6g | also guajillo, guajillo pepper, dried guajillo, dried guajillo chile, dried guajillo pepper | es guajillo seco, chile guajillo seco
        ancho chile/ancho chiles/chile ancho/chiles anchos | each 15g | also ancho, ancho pepper, dried ancho, dried ancho chile, dried ancho pepper | es chile ancho seco
        pasilla chile/pasilla chiles/chile pasilla/chiles pasilla | each 8g | also pasilla, pasilla pepper, dried pasilla chile, dried pasilla | es chile pasilla seco
        arbol chile/arbol chiles/chile de árbol/chiles de árbol | each 1g | also arbol, chile arbol, dried arbol chile, dried chile de arbol | es chile de árbol seco
        zucchini/zucchini/calabacita/calabacitas | each 200g 240ml | also courgette | es calabacín, calabaza italiana
        eggplant/eggplants/berenjena/berenjenas | each 450g 1200ml | also aubergine
        cucumber/cucumbers/pepino/pepinos | each 250g 320ml | kinds english, persian, hothouse
        corn/ears of corn/elote/elotes | each 100g 175ml | units ear:1, mazorca:1 | also corn on cob, ear of corn, sweet corn, corn kernel, fresh corn kernel | es mazorca, grano de elote
        avocado/avocados/aguacate/aguacates | each 150g 200ml | kinds hass
        mushrooms//champiñones/ | cup 75g | also mushroom, button mushroom, white mushroom, white button mushroom | es champiñón, hongo
        spinach//espinaca/ | cup 30g | also baby spinach, spinach leaf | es espinacas, hoja de espinaca
        cabbage/cabbages/repollo/repollos | each 900g 2000ml | units head:1 | also green cabbage, white cabbage | es col, col blanca
        cauliflower/cauliflowers/coliflor/coliflores | each 600g 1200ml | units head:1 | also cauliflower floret
        broccoli//brócoli/ | each 350g 960ml | as head/heads/cabeza/cabezas | units crown:1 | also broccoli floret, broccoli crown | es florete de brócoli
        lettuce/lettuces/lechuga/lechugas | each 500g 1400ml | units head:1, leaf:0.07 | kinds romaine, iceberg, butter, boston, orejona, romana | also lettuce leaf | es hoja de lechuga
        ginger//jengibre/ | cup 96g | units inch:15, piece:30, knob:30, thumb:30, cm:6 | also ginger root, gingerroot, root ginger, piece of ginger, knob of ginger, grated ginger | es raíz de jengibre, trozo de jengibre
        cilantro//cilantro/ | herb | also coriander, coriander leaf, cilantro leaf and stem | es culantro
        parsley//perejil/ | herb | kinds flat leaf, italian, curly
        basil//albahaca/ | herb | also sweet basil, italian basil
        mint//menta/ | herb | also spearmint | es hierbabuena, yerbabuena
        dill//eneldo/ | herb | also dill weed, dillweed
        thyme//tomillo/ | herb
        rosemary//romero/ | herb
        sage//salvia/ | herb
        epazote//epazote/ | herb
        chives//cebollino/ | herb | also chive
        apple/apples/manzana/manzanas | each 180g 240ml | kinds granny smith, fuji, gala, honeycrisp, green, red, verde, roja
        banana/bananas/plátano/plátanos | each 120g 160ml | es banano, plátano tabasco
        mango/mangoes/mango/mangos | each 200g 240ml | kinds ataulfo, manila
        pineapple/pineapples/piña/piñas | each 900g 1000ml
        strawberries//fresas/ | cup 150g | also strawberry | es fresa
        blueberries//arándanos/ | cup 150g | also blueberry | es arándano azul
        chicken breast/chicken breasts/pechuga de pollo/pechugas de pollo | each 225g | weighed | cup 140g | units piece:1, half:1, fillet:1 | also chicken breast half, chicken breast fillet, chicken breast meat | es pechuga
        chicken thigh/chicken thighs/muslo de pollo/muslos de pollo | each 150g | weighed | units piece:1, fillet:1 | also chicken thigh fillet, chicken thigh meat, chicken thigh cutlet | es muslo
        chicken drumstick/chicken drumsticks/pierna de pollo/piernas de pollo | each 120g | weighed | units piece:1 | also drumstick, chicken leg | es pierna
        whole chicken/whole chickens/pollo entero/pollos enteros | each 1600g | also roasting chicken, broiler chicken
        ground beef//carne molida/ | kinds lean | also beef mince, minced beef, mince beef, hamburger meat, ground chuck, ground sirloin, hamburger | es carne molida de res, carne de res molida, carne picada, res molida
        ground pork//carne molida de puerco/ | also pork mince, minced pork | es carne molida de cerdo, cerdo molido, puerco molido
        ground turkey//pavo molido/ | also turkey mince, minced turkey | es carne molida de pavo
        shrimp//camarones/ | also prawn | es camarón, gamba, langostino | kinds jumbo
        bacon//tocino/ | each 28g | as slice/slices/rebanada/rebanadas | weighed | units strip:1, rasher:1, piece:1, tira:1 | kinds thick cut | also streaky bacon, bacon slice, bacon strip, slice bacon | es rebanada de tocino, tocineta
        butter//mantequilla/ | cup 227g | pack stick/sticks/barra/barras 120 0.25 | units knob:15, pat:7 | also sweet cream butter
        milk//leche/ | cup 245g | kinds whole, skim, 2%, 1%, reduced fat | es leche entera, leche de vaca | also cow milk
        heavy cream//crema para batir/ | cup 240g | also heavy whipping cream, whipping cream, double cream, thickened cream, cream | es crema de leche, nata para montar, nata
        half-and-half//half-and-half/ | cup 240g | also half half
        sour cream//crema agria/ | cup 230g | also soured cream | es crema ácida
        crema//crema/ | cup 230g | also mexican crema | es crema mexicana, crema fresca
        cream cheese//queso crema/ | weighed | cup 230g | pack package/packages/paquete/paquetes 235 | units block:235, brick:235 | also philadelphia
        yogurt//yogur/ | cup 245g | kinds plain, natural | es yogurt natural
        greek yogurt//yogur griego/ | cup 245g | kinds plain, natural
        buttermilk//suero de leche/ | cup 245g | es suero de mantequilla
        cheddar//queso cheddar/ | weighed | cup 113g | kinds sharp, mild | also cheddar cheese
        mozzarella//mozzarella/ | weighed | cup 113g | kinds low moisture, part skim | also mozzarella cheese | es queso mozzarella
        fresh mozzarella//mozzarella fresca/ | weighed | cup 113g | also buffalo mozzarella, burrata
        parmesan//parmesano/ | weighed | cup 100g | also parmesan cheese, parmigiano reggiano, parmigiano, parmigiano reggiano cheese, parmesan reggiano | es queso parmesano
        queso fresco//queso fresco/ | weighed | cup 120g | also fresh mexican cheese
        cotija//queso cotija/ | weighed | cup 120g | also cotija cheese, queso cotija
        oaxaca cheese//queso Oaxaca/ | weighed | cup 113g | also oaxaca | es quesillo
        feta//queso feta/ | weighed | cup 150g | also feta cheese
        ricotta//ricotta/ | cup 245g | also ricotta cheese | es requesón, queso ricotta
        flour//harina/ | cup 120g | also all purpose flour, ap flour, plain flour, white flour | kinds unbleached | es harina de trigo, harina todo uso, harina blanca
        sugar//azúcar/ | cup 200g | also white sugar, granulated sugar, caster sugar, castor sugar, superfine sugar, cane sugar, white granulated sugar | es azúcar blanca, azúcar granulada, azúcar refinada, azúcar estándar
        brown sugar//azúcar morena/ | cup 215g | kinds light, dark | es azúcar mascabado, azúcar moreno
        powdered sugar//azúcar glass/ | cup 120g | also confectioner sugar, confectioners sugar, icing sugar | es azúcar glas, azúcar impalpable, azúcar en polvo, azúcar flor
        cornstarch//maicena/ | cup 120g | also corn starch, cornflour, corn flour starch | es fécula de maíz, almidón de maíz
        baking soda//bicarbonato/ | cup 230g | also bicarbonate of soda, bicarb, sodium bicarbonate | es bicarbonato de sodio
        baking powder//polvo para hornear/ | cup 230g | es royal, levadura en polvo, polvo de hornear
        yeast//levadura/ | cup 150g | pack packet/packets/sobre/sobres 11 | units envelope:11, sachet:11, package:11 | also active dry yeast, dry yeast, instant yeast, dried yeast, rapid rise yeast | es levadura seca, levadura instantánea
        cocoa powder//cacao en polvo/ | cup 85g | also cocoa, unsweetened cocoa, dutch process cocoa powder | es cocoa en polvo, cacao
        chocolate chips//chispas de chocolate/ | cup 170g | kinds semisweet, dark, milk, bittersweet | also chocolate chip
        rice//arroz/ | cup 185g | kinds long grain | also white rice | es arroz blanco | times 3: cooked rice, cooked white rice, arroz cocido, leftover rice
        pasta//pasta/ | cup 100g
        oats//avena/ | cup 90g | kinds rolled, old fashioned | also oat, oatmeal, porridge oat | es avena en hojuelas, hojuela de avena
        breadcrumbs//pan molido/ | cup 110g | also breadcrumb, bread crumb | es pan rallado
        olive oil//aceite de oliva/ | cup 216g | also light olive oil | es aceite oliva
        vegetable oil//aceite vegetal/ | cup 218g | also oil, neutral oil, canola oil, cooking oil, sunflower oil, rapeseed oil, corn oil, frying oil, neutral cooking oil | es aceite, aceite de canola, aceite de girasol, aceite de maíz, aceite neutro
        honey//miel/ | cup 340g | also runny honey | es miel de abeja
        maple syrup//miel de maple/ | cup 320g | es jarabe de maple, jarabe de arce
        soy sauce//salsa de soya/ | cup 255g | also soya sauce, shoyu | es salsa de soja, soya | kinds light, dark
        mayonnaise//mayonesa/ | cup 220g | also mayo
        ketchup//cátsup/ | cup 270g | also tomato ketchup, catsup | es salsa cátsup
        chicken broth//caldo de pollo/ | shelf | cup 240g | pack can/cans/lata/latas 410 | units carton:950, box:950 | also chicken stock | es consomé de pollo, fondo de pollo
        beef broth//caldo de res/ | shelf | cup 240g | pack can/cans/lata/latas 410 | units carton:950, box:950 | also beef stock | es fondo de res
        vegetable broth//caldo de verduras/ | shelf | cup 240g | pack can/cans/lata/latas 410 | units carton:950, box:950 | also vegetable stock, veggie broth, veggie stock | es caldo de vegetales
        coconut milk//leche de coco/ | shelf | cup 240g | pack can/cans/lata/latas 400
        condensed milk//leche condensada/ | shelf | cup 306g | pack can/cans/lata/latas 300 | also sweetened condensed milk | es lechera
        evaporated milk//leche evaporada/ | shelf | cup 250g | pack can/cans/lata/latas 355
        black beans//frijoles negros/ | shelf | pack can/cans/lata/latas 360 | also black bean, cooked black bean | es frijol negro, frijol negro cocido
        pinto beans//frijoles pintos/ | shelf | pack can/cans/lata/latas 360 | also pinto bean, cooked pinto bean | es frijol pinto, frijol bayo
        kidney beans//frijoles rojos/ | shelf | pack can/cans/lata/latas 360 | also kidney bean, red kidney bean, red bean, cooked kidney bean | es alubia roja, frijol rojo
        white beans//alubias/ | shelf | pack can/cans/lata/latas 360 | also cannellini bean, white bean, great northern bean, navy bean, cannellini, white kidney bean | es frijol blanco, alubia
        chickpeas//garbanzos/ | shelf | pack can/cans/lata/latas 360 | also chickpea, garbanzo, garbanzo bean, cooked chickpea | es garbanzo cocido
        peanut butter//crema de cacahuate/ | cup 255g | kinds creamy, crunchy, smooth | es mantequilla de maní, mantequilla de cacahuate
        salt//sal/ | cup 290g | kinds kosher, sea, table, coarse, fine, himalayan, iodized, gruesa, fina, marina | es sal de mar, sal de grano
        black pepper//pimienta negra/ | spice | also pepper, cracked black pepper, cracked pepper, black peppercorn, peppercorn | es pimienta, pimienta entera
        salt and pepper//sal y pimienta/ | kinds kosher, sea, coarse, table | also salt pepper, pepper and salt, salt and black pepper, salt and ground black pepper, salt and freshly ground black pepper | es sal pimienta, pimienta y sal
        water//agua/ | also cold water, warm water, hot water, boiling water, lukewarm water, ice water, tap water, iced water | es agua fría, agua caliente, agua tibia, agua hirviendo
        ice//hielo/ | also ice cube | es cubo de hielo, hielos
        cumin//comino/ | spice
        cinnamon//canela/ | spice
        paprika//paprika/ | spice | kinds sweet | es pimentón, pimentón dulce
        smoked paprika//pimentón ahumado/ | spice | es paprika ahumada
        oregano//orégano/ | spice | kinds mexican, mexicano
        turmeric//cúrcuma/ | spice
        nutmeg//nuez moscada/ | spice
        allspice//pimienta gorda/ | spice | es pimienta de jamaica
        cloves//clavo/ | spice | also clove, whole clove | es clavo de olor
        cayenne//cayena/ | spice | also cayenne pepper | es pimienta cayena, pimienta de cayena
        chile powder//chile en polvo/ | spice | also red chile powder
        red pepper flakes//hojuelas de chile/ | spice | also crushed red pepper, crushed red pepper flake, chile flake, red chile flake, red pepper flake, dried chile flake, hot pepper flake | es chile quebrado, hojuela de chile
        bay leaf/bay leaves/hoja de laurel/hojas de laurel | each 1g | units leaf:1 | also bay, bay leave, dried bay leaf | es laurel
        vanilla extract//extracto de vainilla/ | also vanilla, vanilla essence, pure vanilla extract | es vainilla, esencia de vainilla
        corn tortilla/corn tortillas/tortilla de maíz/tortillas de maíz | each 26g | also yellow corn tortilla, white corn tortilla
        flour tortilla/flour tortillas/tortilla de harina/tortillas de harina | each 45g
        bread//pan/ | each 30g | as slice/slices/rebanada/rebanadas | pack loaf/loaves/barra/barras 18 | kinds white, wheat, whole wheat, sourdough, blanco, integral | also bread slice, slice bread, sandwich bread | es pan de caja, rebanada de pan
        """
}
