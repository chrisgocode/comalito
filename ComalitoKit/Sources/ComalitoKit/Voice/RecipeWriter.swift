import Foundation
import FoundationModels
import OSLog

/// Writes a recipe from a transcript with Apple's on-device language model.
public enum RecipeWriter {
    public enum Failure: Error {
        /// This phone can't run Apple Intelligence.
        case unavailable
        case switchedOff
        /// Apple Intelligence is on, but its model is still coming in.
        case downloading
        /// The phone holds the model back for now, mostly while the app is in the background. The same words work later.
        case busy
        case failed
    }

    /// What keeps the model from working, if anything. A call can still fail.
    public static var obstacle: Failure? {
        switch model.availability {
        case .available: nil
        case .unavailable(.appleIntelligenceNotEnabled): .switchedOff
        case .unavailable(.modelNotReady): .downloading
        case .unavailable: .unavailable
        }
    }

    /// Loads the model early, while the person is still talking.
    public static func warmUp() {
        guard obstacle == nil else { return }
        LanguageModelSession(model: model).prewarm()
    }

    /// Yields the draft as it grows, already checked against the transcript. The last one is complete.
    public static func write(_ transcript: Transcript) -> AsyncThrowingStream<RecipeDraft, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let obstacle { throw obstacle }
                    let resolved = SelfCorrections.resolve(transcript)
                    let checker = DraftChecker(transcript: transcript, resolved: resolved)
                    var ids = StableIDs()
                    var whole = WrittenRecipe()
                    var parts = split(resolved.text)
                    while !parts.isEmpty {
                        let part = parts.removeFirst()
                        do {
                            for try await partial in write(part, language: transcript.language) {
                                var soFar = whole
                                soFar.append(partial.finishedLines)
                                continuation.yield(ids.apply(to: checker.check(soFar, finished: false)))
                                try Task.checkCancellation()
                                if partial.isComplete { whole.append(partial.recipe) }
                            }
                        } catch  where isAboutTheWords(error) {
                            log.notice(
                                "Trying a part again in another way: \(String(reflecting: error), privacy: .public)"
                            )
                            if let halves = halve(part) {
                                parts.insert(contentsOf: halves, at: 0)
                            } else {
                                whole.append(try await writeCarefully(part, language: transcript.language, checker))
                            }
                        }
                    }
                    var draft = checker.check(whole)
                    if !draft.isEmpty, draft.nameCheck != nil || draft.content.title.isEmpty {
                        let foods = draft.content.ingredients
                        let said = try await nameSaid(in: split(resolved.text), foods: foods, checker)
                        if let said {
                            whole.title = said
                        } else {
                            whole.title = try await suggestName(for: foods, language: transcript.language)
                        }
                        draft = checker.check(whole)
                        draft.nameCheck = said != nil || whole.title.isEmpty ? nil : .suggested
                    }
                    continuation.yield(ids.apply(to: draft))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    log.error("Couldn't write a recipe: \(String(reflecting: error), privacy: .public)")
                    continuation.finish(throwing: failure(for: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Checks a recipe that our server wrote, in the same way.
    public static func check(_ written: WrittenRecipe, against transcript: Transcript) -> RecipeDraft {
        DraftChecker(transcript: transcript, resolved: SelfCorrections.resolve(transcript)).check(written)
    }

    /// The words to send when this phone can't write the recipe itself.
    public static func wordsToSend(_ transcript: Transcript) -> String { SelfCorrections.resolve(transcript).text }

    private static let log = Logger(subsystem: "com.chrisgo.comalito", category: "RecipeWriter")

    private static func failure(for error: any Error) -> Failure {
        if let failure = error as? Failure { return failure }
        if #available(iOS 27, macOS 27, *) {
            switch error as? LanguageModelError {
            case .rateLimited, .timeout: return .busy
            default: break
            }
            if case .concurrentRequests = error as? LanguageModelSession.Error { return .busy }
        }
        switch error as? LanguageModelSession.GenerationError {
        case .rateLimited, .concurrentRequests: return .busy
        case .assetsUnavailable: return .downloading
        default: return obstacle ?? .failed
        }
    }

    /// The model can work, but not with these words in one go. A shorter or reworded piece often does.
    private static func isAboutTheWords(_ error: any Error) -> Bool {
        if error is Unfinished { return true }
        if #available(iOS 27, macOS 27, *) {
            switch error as? LanguageModelError {
            case .guardrailViolation, .refusal, .contextSizeExceeded: return true
            default: break
            }
        }
        switch error as? LanguageModelSession.GenerationError {
        case .guardrailViolation, .refusal, .exceededContextWindowSize, .decodingFailure: return true
        default: return false
        }
    }

    // MARK: - Model

    // The default guardrails refuse ordinary kitchen talk, such as "take off their tails, rinse them and put them in".
    // These let it pass, but only when the model answers with text. Writing `Generated` keeps the default ones.
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    /// The model answered, but not with a whole recipe.
    private enum Unfinished: Error { case stuck, cutOff }

    private struct Partial {
        var recipe: WrittenRecipe
        var isComplete: Bool

        /// Leaves out the line that is still being written.
        var finishedLines: WrittenRecipe {
            guard !isComplete else { return recipe }
            var finished = recipe
            if recipe.steps.isEmpty {
                finished.ingredients = Array(recipe.ingredients.dropLast())
            } else {
                finished.steps = Array(recipe.steps.dropLast())
            }
            finished.notes = ""
            return finished
        }
    }

    private static func write(_ text: String, language: String) -> AsyncThrowingStream<Partial, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(model: model, instructions: instructions(language: language))
                    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1800)
                    let stream = session.streamResponse(to: text, generating: Generated.self, options: options)
                    var last = WrittenRecipe()
                    var isWhole = false
                    for try await snapshot in stream {
                        last = WrittenRecipe(snapshot.content)
                        if last.isStuck { throw Unfinished.stuck }
                        isWhole = snapshot.rawContent.isComplete
                        continuation.yield(Partial(recipe: last, isComplete: false))
                    }
                    guard isWhole else { throw Unfinished.cutOff }
                    continuation.yield(Partial(recipe: last, isComplete: true))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// For one sentence that was refused. Rewords it neutrally first, and otherwise keeps it as it was said.
    private static func writeCarefully(
        _ sentence: String,
        language: String,
        _ checker: DraftChecker
    ) async throws -> WrittenRecipe {
        let name = name(of: language)
        do {
            let session = LanguageModelSession(
                model: model,
                instructions: """
                    The user gives one sentence from someone explaining a recipe aloud. Rewrite it in \(name) as a \
                    short, neutral instruction for a cookbook. Name each food instead of "it" or "them". Keep every \
                    amount and time. Answer with the instruction only.
                    """
            )
            let neutral = try await session.respond(to: sentence, options: .init(samplingMode: .greedy)).content
            var recipe = WrittenRecipe()
            for try await partial in write(neutral, language: language) { recipe = partial.recipe }
            if !checker.check(recipe).isEmpty { return recipe }
        } catch  where isAboutTheWords(error) {}
        try Task.checkCancellation()
        return WrittenRecipe(steps: [.init(text: sentence)])
    }

    /// Looks for the dish's name in the whole recording, since people often say it only at the end.
    private static func nameSaid(
        in parts: [String],
        foods: [Ingredient],
        _ checker: DraftChecker
    ) async throws -> String? {
        for part in parts {
            do {
                let session = LanguageModelSession(
                    model: model,
                    instructions: """
                        The user gives a speech-to-text transcript of someone explaining a recipe aloud. What does the \
                        speaker call the finished dish? Answer with only that name, in the speaker's exact words and \
                        language. If the speaker never says what the dish is called, answer NONE.
                        """
                )
                let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 40)
                let answer = try await session.respond(to: part, options: options).content
                if let name = DishName.answer(answer), checker.isNameSaid(name, foods: foods, mustBeIntroduced: true) {
                    return name
                }
            } catch {
                // The recipe is already written. Its name can be checked by hand.
                log.notice("Couldn't look for a name: \(String(reflecting: error), privacy: .public)")
            }
            try Task.checkCancellation()
        }
        return nil
    }

    /// Made from the checked ingredients only. What the model picks from the words can be anything in them.
    private static func suggestName(for foods: [Ingredient], language: String) async throws -> String {
        let foods = foods.map(\.name)
        guard let first = foods.first else { return "" }
        do {
            let session = LanguageModelSession(
                model: model,
                instructions: """
                    The user lists the ingredients of a home-cooked dish, the main ones first. Answer with a short, \
                    plain name for the dish in \(name(of: language)), two to five words, using its main foods.
                    """
            )
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 40)
            let answer = try await session.respond(to: foods.prefix(12).joined(separator: "\n"), options: options)
            if let name = DishName.answer(answer.content), DishName.fits(name, foods: foods) { return name }
        } catch {
            log.notice("Couldn't suggest a name: \(String(reflecting: error), privacy: .public)")
        }
        try Task.checkCancellation()
        return DishName.tidied(first.split(separator: ",").first.map(String.init) ?? first)
    }

    private static func name(of language: String) -> String { language.hasPrefix("es") ? "Spanish" : "English" }

    private static func instructions(language: String) -> String {
        let name = name(of: language)
        return """
            The user gives a speech-to-text transcript of someone explaining a recipe. Write it down as a recipe. \
            Write every field in \(name), the language of the transcript; never translate. Use only what was said. \
            List every food mentioned as an ingredient, including salt, oil, spices and garnishes, in order, \
            but never pots, spoons or other tools. \
            Keep the steps in the order they were said and keep the speaker's cues for heat, time and doneness. \
            Start a new step for each thing to do, and leave out chatter such as "okay", "um" and "so".
            """
    }

    /// Two pieces that end at a sentence, or at a comma. Nothing if it is only a few words.
    static func halve(_ text: String) -> [String]? {
        let words = text.split(separator: " ")
        func cut(after marks: String) -> Int? {
            let ends = words.indices.dropLast().filter { marks.contains(words[$0].last ?? " ") }
            return ends.min { abs($0 + 1 - words.count / 2) < abs($1 + 1 - words.count / 2) }
        }
        guard let end = cut(after: ".!?…") ?? (words.count > 40 ? cut(after: ",;") ?? words.count / 2 : nil) else {
            return nil
        }
        return [words[...end], words[(end + 1)...]].map { $0.joined(separator: " ") }
    }

    /// The model reads and writes within 4,096 tokens, and starts to repeat itself long before that.
    /// So long recordings go in parts that end at a sentence.
    static func split(_ text: String, limit: Int = 300) -> [String] {
        var parts: [String] = []
        var current: [Substring] = []
        for word in text.split(separator: " ") {
            current.append(word)
            let endsSentence = ".!?".contains(word.last ?? " ")
            if (current.count >= limit && endsSentence) || current.count >= limit + 150 {
                parts.append(current.joined(separator: " "))
                current = []
            }
        }
        // A few leftover words are better understood together with what came before.
        if current.count < 40, let last = parts.popLast() {
            parts.append(([last] + current.map(String.init)).joined(separator: " "))
        } else if !current.isEmpty {
            parts.append(current.joined(separator: " "))
        }
        return parts
    }
}

/// Keeps a line's identity while the draft grows, so the screen adds lines instead of rebuilding them.
private struct StableIDs {
    private var ingredients: [UUID] = []
    private var steps: [UUID] = []

    mutating func apply(to draft: RecipeDraft) -> RecipeDraft {
        var draft = draft
        while ingredients.count < draft.content.ingredients.count { ingredients.append(UUID()) }
        while steps.count < draft.content.steps.count { steps.append(UUID()) }
        for index in draft.content.ingredients.indices {
            let old = draft.content.ingredients[index].id
            draft.content.ingredients[index].id = ingredients[index]
            for flag in draft.flags.indices where draft.flags[flag].id == old {
                draft.flags[flag].id = ingredients[index]
            }
        }
        for index in draft.content.steps.indices { draft.content.steps[index].id = steps[index] }
        return draft
    }
}

@Generable
private struct Generated {
    var title: String
    @Guide(description: "How many people it serves, 0 if not said")
    var servings: Int
    var ingredients: [GeneratedIngredient]
    var steps: [GeneratedStep]
    @Guide(description: "Personal tips that are not steps. Empty if none")
    var notes: String
}

@Generable
private struct GeneratedIngredient {
    @Guide(description: "Number or fraction that was said, such as 2 or 1/2. Empty if none")
    var quantity: String
    @Guide(description: "Measuring word that was said, such as cup or pound. Empty if none")
    var unit: String
    @Guide(description: "Food name only")
    var name: String
    @Guide(description: "Preparation that was said, such as diced. Empty if none")
    var preparation: String
}

@Generable
private struct GeneratedStep {
    @Guide(description: "One short instruction without filler words, keeping heat, time and texture cues")
    var text: String
    @Guide(description: "Minutes, 0 if no duration was said")
    var minutes: Int
}

extension WrittenRecipe {
    /// The model sometimes writes the same step until it runs out of room.
    fileprivate var isStuck: Bool {
        let done = steps.dropLast().suffix(3)
        return done.count == 3 && Set(done.map(\.text)).count == 1
    }

    fileprivate init(_ partial: Generated.PartiallyGenerated) {
        self.init(
            title: partial.title ?? "",
            servings: partial.servings ?? 0,
            ingredients: (partial.ingredients ?? []).map {
                Ingredient(
                    quantity: $0.quantity ?? "",
                    unit: $0.unit ?? "",
                    name: $0.name ?? "",
                    preparation: $0.preparation ?? ""
                )
            },
            steps: (partial.steps ?? []).map { Step(text: $0.text ?? "", minutes: $0.minutes ?? 0) },
            notes: partial.notes ?? ""
        )
    }
}
