import Foundation
import FoundationModels

/// Writes a recipe from a transcript with Apple's on-device language model.
public enum RecipeWriter {
    public enum Failure: Error {
        /// No Apple Intelligence on this phone, it is switched off, or the model couldn't answer.
        case unavailable
        /// The phone holds the model back for now, mostly while the app is in the background. The same words work later.
        case busy
    }

    /// Whether the model says it can work. A call can still fail, and must be treated the same way.
    public static var isAvailable: Bool { model.isAvailable }

    /// Loads the model early, while the person is still talking.
    public static func warmUp() {
        guard isAvailable else { return }
        LanguageModelSession(model: model).prewarm()
    }

    /// Yields the draft as it grows, already checked against the transcript. The last one is complete.
    public static func write(_ transcript: Transcript) -> AsyncThrowingStream<RecipeDraft, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard isAvailable else { throw Failure.unavailable }
                    let resolved = SelfCorrections.resolve(transcript)
                    let checker = DraftChecker(transcript: transcript, resolved: resolved)
                    var ids = StableIDs()
                    var whole = WrittenRecipe()
                    for part in split(resolved.text) {
                        for try await partial in write(part, language: transcript.language) {
                            var soFar = whole
                            soFar.append(partial.finishedLines)
                            continuation.yield(ids.apply(to: checker.check(soFar, finished: false)))
                            try Task.checkCancellation()
                            if partial.isComplete { whole.append(partial.recipe) }
                        }
                    }
                    continuation.yield(ids.apply(to: checker.check(whole)))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: isTemporary(error) ? Failure.busy : Failure.unavailable)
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

    private static func isTemporary(_ error: any Error) -> Bool {
        if #available(iOS 27, macOS 27, *) {
            switch error as? LanguageModelError {
            case .rateLimited, .timeout: return true
            default: break
            }
            if case .concurrentRequests = error as? LanguageModelSession.Error { return true }
        }
        switch error as? LanguageModelSession.GenerationError {
        case .rateLimited, .concurrentRequests: return true
        default: return false
        }
    }

    // MARK: - Model

    // The default guardrails refuse ordinary kitchen talk about knives, blood and alcohol.
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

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
                    for try await snapshot in stream {
                        last = WrittenRecipe(snapshot.content)
                        continuation.yield(Partial(recipe: last, isComplete: false))
                    }
                    continuation.yield(Partial(recipe: last, isComplete: true))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func instructions(language: String) -> String {
        let name = language.hasPrefix("es") ? "Spanish" : "English"
        return """
            The user gives a speech-to-text transcript of someone explaining a recipe. Write it down as a recipe. \
            Write every field in \(name), the language of the transcript; never translate. Use only what was said. \
            List every food mentioned as an ingredient, including salt, oil, spices and garnishes, in order. \
            Keep the steps in the order they were said and keep the speaker's cues for heat, time and doneness. \
            Start a new step for each thing to do, and leave out chatter such as "okay", "um" and "so".
            """
    }

    /// The model reads and writes within 4,096 tokens, so long recordings go in parts that end at a sentence.
    static func split(_ text: String, limit: Int = 650) -> [String] {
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
