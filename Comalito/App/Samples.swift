#if DEBUG && targetEnvironment(simulator)
    import AVFAudio
    import ComalitoKit
    import SwiftUI

    /// The simulator has no speech or language model, so talking there always gives this recipe.
    enum Sample {
        static let transcript: Transcript = {
            let text = """
                So you take four calabacitas, one ear of corn, two tomatoes… no, three, and half an onion. \
                Soften the onion in a little oil, then the tomatoes until they break down. \
                Then the calabacitas and the corn, and you cover it, low heat, ten minutes. Then the queso fresco on top.
                """
            let words = text.split(separator: " ").enumerated().map {
                Transcript.Word(String($1), at: Double($0) * 0.4)
            }
            return Transcript(words: words, language: "en")
        }()

        static let draft: RecipeDraft = {
            let tomatoes = Ingredient(amount: "3", name: "tomatoes")
            let cheese = Ingredient(amount: "some", name: "queso fresco")
            let content = RecipeContent(
                title: "Calabacitas con queso",
                ingredients: [
                    Ingredient(amount: "4", name: "calabacitas"), Ingredient(amount: "1 ear", name: "corn"), tomatoes,
                    Ingredient(amount: "½", name: "white onion"), cheese,
                ],
                steps: [
                    Step(text: "Soften the onion in a little oil."),
                    Step(text: "Add the tomatoes and cook until they break down."),
                    Step(text: "Add the calabacitas and corn. Cover and cook on low heat for 10 minutes.", minutes: 10),
                    Step(text: "Put the queso fresco on top."),
                ]
            )
            return RecipeDraft(
                content: content,
                flags: [
                    .init(
                        id: tomatoes.id,
                        reason: .corrected(from: "2"),
                        moment: .init(quote: "two tomatoes… no, three", time: 3.6)
                    ),
                    .init(
                        id: cheese.id,
                        reason: .missingAmount,
                        moment: .init(quote: "then the queso fresco on top", time: 18)
                    ),
                ]
            )
        }()
    }

    extension MemoPipeline.Models {
        static let samples = MemoPipeline.Models(
            listen: { _ in
                AsyncThrowingStream { continuation in
                    let task = Task {
                        // Launching with `-download YES` shows the first time, when the languages are missing.
                        if UserDefaults.standard.bool(forKey: "download") {
                            for part in 0..<20 {
                                continuation.yield(.downloading(Double(part) / 20))
                                try await Task.sleep(for: .milliseconds(400))
                            }
                        }
                        let whole = await Sample.transcript
                        for count in stride(from: 8, to: whole.words.count, by: 8) {
                            continuation.yield(
                                .heard(Transcript(words: Array(whole.words.prefix(count)), language: "en"))
                            )
                            try await Task.sleep(for: .milliseconds(400))
                        }
                        continuation.yield(.done(whole))
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            write: { _ in
                AsyncThrowingStream { continuation in
                    let task = Task {
                        var whole = await Sample.draft
                        // `-unnamed YES` shows a recording in which the dish's name was never said.
                        if UserDefaults.standard.bool(forKey: "unnamed") { whole.nameCheck = .suggested }
                        let lines = whole.content.ingredients.count
                        // Launching with `-cannotWrite YES` shows what happens without Apple Intelligence.
                        // So do `-switchedOff YES`, `-writerDownloading YES` and `-writingFails YES`.
                        let failures: [String: RecipeWriter.Failure] = [
                            "cannotWrite": .unavailable, "switchedOff": .switchedOff,
                            "writerDownloading": .downloading, "writingFails": .failed,
                        ]
                        if let failure = failures.first(where: { UserDefaults.standard.bool(forKey: $0.key) }) {
                            return continuation.finish(throwing: failure.value)
                        }
                        if UserDefaults.standard.bool(forKey: "nothingHeard") {
                            continuation.yield(RecipeDraft(content: RecipeContent()))
                            return continuation.finish()
                        }
                        // `-busy YES` shows a phone that holds the model back.
                        if UserDefaults.standard.bool(forKey: "busy") {
                            return continuation.finish(throwing: RecipeWriter.Failure.busy)
                        }
                        try await Task.sleep(for: .seconds(2))
                        for count in 0...(lines + whole.content.steps.count) {
                            var part = whole
                            if count < lines + whole.content.steps.count, part.nameCheck != nil {
                                part.nameCheck = nil
                                part.content.title = ""
                            }
                            part.content.ingredients = Array(whole.content.ingredients.prefix(count))
                            part.content.steps = Array(whole.content.steps.prefix(max(0, count - lines)))
                            part.flags = whole.flags.filter { flag in
                                part.content.ingredients.contains { $0.id == flag.id }
                            }
                            continuation.yield(part)
                            try await Task.sleep(for: .milliseconds(650))
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
    }

    /// Never opens the Mac's microphone. Writes a quiet hum and moves the flame.
    final class SampleMicrophone: Microphone {
        let interruptions: AsyncStream<Void>
        private let interrupted: AsyncStream<Void>.Continuation
        private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)
        private var hum: Task<Void, Never>?
        private var isPaused = false

        init() {
            (interruptions, interrupted) = AsyncStream.makeStream()
        }

        var sampleWords: AsyncStream<Transcript>? {
            AsyncStream { continuation in
                let task = Task {
                    let words = Sample.transcript.words
                    var count = 1
                    while count <= words.count, !Task.isCancelled {
                        if !isPaused {
                            continuation.yield(Transcript(words: Array(words.prefix(count)), language: "en"))
                            count += 1
                        }
                        try? await Task.sleep(for: .milliseconds(180))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        func isAllowed() async -> Bool { !UserDefaults.standard.bool(forKey: "noMicrophone") }

        func prepare() throws -> AVAudioFormat {
            guard let format else { throw CocoaError(.featureUnsupported) }
            return format
        }

        func start(into sink: RecordingSink) throws {
            isPaused = false
            guard let format else { return }
            hum?.cancel()
            hum = Task {
                while !Task.isCancelled {
                    if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2400),
                        let samples = buffer.floatChannelData?[0]
                    {
                        buffer.frameLength = 2400
                        let volume = Float.random(in: 0.01...0.16)
                        for index in 0..<2400 { samples[index] = volume * sin(Float(index) * 0.0576) }
                        sink.append(buffer)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                    // Launching with `-call YES` shows a call stopping the recording.
                    if UserDefaults.standard.bool(forKey: "call"), Int.random(in: 0..<60) == 0 {
                        interrupted.yield()
                    }
                }
            }
        }

        func pause() {
            isPaused = true
            hum?.cancel()
        }

        func stop() {
            pause()
            interrupted.finish()
        }
    }

    /// Fills an empty library when launched with `-demo YES`. `-demoPhotos <folder>` takes 1.jpg, 2.jpg and 3.jpg from this Mac.
    enum Demo {
        /// `-demo YES` skips the first screen, unless `-welcome YES` asks for it.
        static func prepare(_ model: AppModel) {
            guard UserDefaults.standard.bool(forKey: "demo") else { return }
            if !UserDefaults.standard.bool(forKey: "welcome") { model.welcomed(sendsWords: model.sendsWords) }
            let photos = UserDefaults.standard.string(forKey: "demoPhotos").map { URL(filePath: $0) }
            Task {
                do {
                    try await fill(model.library, photos: photos)
                } catch {
                    model.problem = "The demo recipes couldn’t be made."
                }
                // `-link <address>` opens a shared recipe or an invitation, which the simulator leaves to Safari.
                if let link = UserDefaults.standard.string(forKey: "link").flatMap(URL.init) { model.open(link) }
            }
        }

        private static func fill(_ library: Library, photos: URL?) async throws {
            guard !UserDefaults.standard.bool(forKey: "demoFilled") else { return }
            UserDefaults.standard.set(true, forKey: "demoFilled")
            let first = UUID()
            for dish in dishes.reversed() {
                let id = dish.title == "Arroz con pollo" ? first : UUID()
                var content = dish
                try library.saveRecipe(id, content)
                if id == first {
                    content.ingredients[2].amount = "5"
                    try library.saveRecipe(id, content, reason: "Mamá said more")
                }
                try await cook(content, id: id, in: library, photos: photos)
                // `-week YES` plans a few of them, with something on the list.
                if UserDefaults.standard.bool(forKey: "week"), let day = week[dish.title],
                    let recipe = library.recipe(id)
                {
                    let plan = try library.plan(recipe: recipe, on: Day().adding(day))
                    if day == 0 {
                        try library.addGroceries(library.groceries(for: recipe, planID: plan))
                        try library.markPlansShopped([plan])
                    }
                }
            }
            if UserDefaults.standard.bool(forKey: "week") {
                try library.plan(title: "Leftovers", on: Day().adding(1))
                try library.addGroceries(Grocery.typed("3 onions, paper towels, milk, coffee"))
            }
        }

        private static let week = ["Arroz con pollo": 0, "Chili con frijoles": 2, "Tacos de papa": 4]

        private static func cook(_ dish: RecipeContent, id: UUID, in library: Library, photos: URL?) async throws {
            let (days, photo, note) = meals[dish.title] ?? ([], nil, "")
            for (index, day) in days.enumerated() {
                var entry = Library.MealEntry()
                entry.recipeID = id
                entry.title = dish.title
                entry.rim = dish.rim
                entry.cookedAt = Calendar.current.date(byAdding: .day, value: -day, to: .now) ?? .now
                if index == 0 {
                    entry.stars = 4
                    entry.note = note
                    if let photo, let data = photos.flatMap({ try? Data(contentsOf: $0.appending(path: photo)) }) {
                        let prepared = try await PhotoFiles.prepare(data)
                        entry.photoID = try library.addPhoto(large: prepared.large, small: prepared.small)
                        entry.crop = prepared.crop
                    }
                }
                try library.saveMeal(UUID(), entry)
            }
        }

        private static let meals: [String: ([Int], String?, String)] = [
            "Arroz con pollo": ([6, 24, 41, 77, 120, 160, 201], nil, "Everyone had seconds."),
            "Sopa de calabaza": ([3, 70], "1.jpg", "Roasted the squash first. Much sweeter."),
            "Chili con frijoles": ([7, 52], "2.jpg", ""),
            "Salsa verde de molcajete": ([2, 9, 16, 30, 37, 44, 58, 66, 80, 95, 101, 130], nil, ""),
            "Tacos de papa": ([12], "3.jpg", ""),
            "Frijoles de la olla": ([13, 27, 48, 90], nil, ""),
        ]

        private static func lines(_ text: String) -> [Ingredient] {
            text.split(separator: "\n").map { line in
                let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
                return Ingredient(amount: parts[0], name: parts[1])
            }
        }

        private static func steps(_ text: String) -> [Step] {
            text.split(separator: "\n").map { Step(text: String($0), minutes: StepReader.minutes(in: String($0))) }
        }

        private static let dishes = [
            RecipeContent(
                title: "Arroz con pollo",
                from: "Mamá",
                servings: 6,
                ingredients: lines(
                    "6|chicken thighs, bone in\n2 cups|long-grain rice\n4|garlic cloves\n3 cups|chicken broth\n2|tomatoes\n1|small white onion\n1 tsp|cumin"
                ),
                steps: steps(
                    "Salt the chicken and brown it on both sides. Take it out.\nBlend the tomatoes, onion, garlic and cumin.\nFry the rice in the same pan until it smells toasted.\nPour in the broth and the tomato. Put the chicken back, cover, and cook on low for 20 minutes.\nTurn off the heat and leave it covered for 10 minutes."
                ),
                notes: "Don’t lift the lid. Really.",
                rim: .tomato
            ),
            RecipeContent(
                title: "Sopa de calabaza",
                servings: 4,
                ingredients: lines("1|kabocha squash\n4 cups|vegetable broth\n1|onion\n½ cup|crema\n2 tbsp|pepitas"),
                steps: steps(
                    "Roast the squash for 45 minutes.\nSoften the onion.\nBlend everything with the broth.\nSpoon over the crema and pepitas."
                ),
                rim: .tomato
            ),
            RecipeContent(
                title: "Chili con frijoles",
                from: "Tío Beto",
                servings: 6,
                ingredients: lines("1 lb|ground beef\n2 cups|cooked beans\n1 can|tomatoes\n1 cup|corn\n2|chipotles"),
                steps: steps("Brown the beef.\nAdd everything else and simmer for 1 hour."),
                rim: .bean
            ),
            RecipeContent(
                title: "Salsa verde de molcajete",
                from: "Abuela",
                servings: 6,
                ingredients: lines("8|tomatillos\n2|serranos\n1|garlic clove\n½|white onion\n1 handful|cilantro"),
                steps: steps(
                    "Toast the tomatillos, chiles and garlic on the comal.\nGrind the garlic with salt, then the chiles, then the tomatillos."
                ),
                rim: .herb
            ),
            RecipeContent(
                title: "Tacos de papa",
                servings: 4,
                ingredients: lines("4|potatoes\n12|corn tortillas\n1 cup|queso fresco\n¼ cup|oil"),
                steps: steps(
                    "Boil the potatoes for 20 minutes and mash them.\nFill the tortillas and fry them until crisp."
                ),
                rim: .steel
            ),
            RecipeContent(
                title: "Frijoles de la olla",
                from: "Mamá",
                servings: 8,
                ingredients: lines("1 lb|pinto beans\n½|white onion\n1 sprig|epazote\nsome|salt"),
                steps: steps("Cover the beans with water and simmer for 2 hours.\nSalt them at the end."),
                rim: .bean
            ),
            RecipeContent(
                title: "Agua de jamaica",
                servings: 8,
                ingredients: lines("1 cup|dried hibiscus\n½ cup|sugar\n8 cups|water"),
                steps: steps(
                    "Boil half the water with the hibiscus for 5 minutes.\nStrain, sweeten and add the rest of the water, cold."
                ),
                rim: .jamaica
            ),
        ]
    }
#endif
