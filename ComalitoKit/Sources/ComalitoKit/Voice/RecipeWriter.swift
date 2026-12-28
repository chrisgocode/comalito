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
                        try Task.checkCancellation()
                        let part = parts.removeFirst()
                        do {
                            var steps: [String] = []
                            for try await lines in writeSteps(part, language: transcript.language) {
                                steps = lines
                                var soFar = whole
                                // The last line is still being written.
                                soFar.steps += lines.dropLast().map { .init(text: $0) }
                                continuation.yield(ids.apply(to: checker.check(soFar, finished: false)))
                            }
                            if leavesOutTooMuch(steps, of: part) { throw Unfinished.tooShort }
                            whole.steps += steps.map { .init(text: $0) }
                            continuation.yield(ids.apply(to: checker.check(whole, finished: false)))
                            for try await foods in listFoods(in: steps, language: transcript.language) {
                                whole.ingredients += foods.map { .init(name: $0) }
                                continuation.yield(ids.apply(to: checker.check(whole, finished: false)))
                            }
                            whole.ingredients += CommonFoods.missing(
                                from: whole.ingredients.map(\.name),
                                in: steps,
                                language: transcript.language
                            )
                            .map { .init(name: $0) }
                        } catch  where isAboutTheWords(error) {
                            log.notice(
                                "Trying a part again in another way: \(String(reflecting: error), privacy: .public)"
                            )
                            if let halves = halve(part) {
                                parts.insert(contentsOf: halves, at: 0)
                            } else {
                                // One sentence that the model won't touch stays as it was said.
                                whole.steps.append(.init(text: part))
                            }
                        }
                    }
                    if transcript.isWritten != true {
                        whole.notes = CommonFoods.leftOut(of: whole, from: resolved.text, language: transcript.language)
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
        case .guardrailViolation, .refusal, .exceededContextWindowSize: return true
        default: return false
        }
    }

    // MARK: - Model

    // The default guardrails refuse ordinary kitchen talk, such as "take off their tails, rinse them and put them in".
    // These let it pass, but only when the model answers with plain text. So it never fills in a structure here:
    // it writes lines, and `DraftChecker` reads amounts, times and servings from the words themselves.
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    /// The model answered, but not with everything.
    private enum Unfinished: Error { case stuck, tooShort }

    /// Yields all the steps so far, one per line.
    private static func writeSteps(_ text: String, language: String) -> AsyncThrowingStream<[String], any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(model: model, instructions: Prompt(language).steps)
                    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1500)
                    var last: [String] = []
                    for try await snapshot in session.streamResponse(to: text, options: options) {
                        let lines = lines(in: snapshot.content)
                        defer { last = lines }
                        guard lines.count != last.count else { continue }
                        // The model sometimes writes the same step until it runs out of room.
                        let done = lines.dropLast().suffix(3)
                        if done.count == 3, Set(done).count == 1 { throw Unfinished.stuck }
                        continuation.yield(lines)
                    }
                    continuation.yield(last)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Yields the foods of a few steps at a time. With more, the model forgets some.
    private static func listFoods(in steps: [String], language: String) -> AsyncThrowingStream<[String], any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for start in stride(from: 0, to: steps.count, by: 5) {
                    if Task.isCancelled { break }
                    do {
                        let session = LanguageModelSession(model: model, instructions: Prompt(language).foods)
                        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 200)
                        let few = steps[start..<min(start + 5, steps.count)].joined(separator: "\n")
                        continuation.yield(lines(in: try await session.respond(to: few, options: options).content))
                    } catch  where isAboutTheWords(error) {
                        log.notice("Couldn't list some foods: \(String(reflecting: error), privacy: .public)")
                    } catch {
                        return continuation.finish(throwing: error)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The lines of an answer, without numbers, bullets, bold or a heading.
    static func lines(in answer: String) -> [String] {
        answer.split(whereSeparator: \.isNewline).compactMap { line in
            let text = line.replacing("**", with: "").replacing(/^\s*(?:[-–•*]+|\d+[.)])\s+/, with: "")
                .trimmingCharacters(in: .whitespaces)
            return text.isEmpty || text.hasSuffix(":") ? nil : text
        }
    }

    /// Whether most of a longer part is missing from its steps. A weak model can skip to the end.
    static func leavesOutTooMuch(_ steps: [String], of part: String) -> Bool {
        guard part.split(separator: " ").count >= 60 else { return false }
        let said = Set(Words.significant(in: part).filter { $0.count > 3 })
        let written = Set(Words.significant(in: steps.joined(separator: " ")))
        let kept = said.count { word in written.contains { Words.related($0, word) } }
        return Double(kept) < 0.25 * Double(said.count)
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

/// Written in the language of the recording. With English instructions the model mixes English into Spanish recipes.
private struct Prompt {
    var steps: String
    var foods: String

    init(_ language: String) {
        if language.hasPrefix("es") {
            steps = """
                Te doy lo que alguien dijo al explicar una receta. Escribe los pasos para cocinarla, en español, en el \
                orden en que se hacen. Un paso corto por renglón, con sus alimentos, cantidades y tiempos, y qué tan \
                fuerte va la lumbre si lo dijo. No inventes nada, no dejes fuera ninguna acción y quita la plática que \
                no es cocinar. Contesta solo con los pasos.
                """
            foods = """
                Te doy pasos de una receta. Escribe todos los alimentos que aparecen en ellos, uno por renglón, solo el \
                nombre del alimento, como en una lista de compras, también la sal, el aceite y las especias. No repitas ninguno. No escribas utensilios ni partes \
                de la estufa. Contesta solo con la lista.
                """
        } else {
            steps = """
                The user gives what someone said while explaining a recipe. Write the steps to cook it, in English, in \
                the order they are done. One short, complete sentence per line, with its foods, amounts and \
                times, and how high the heat is if that was said. Make nothing up, leave out no action, and drop the chatter that isn't \
                cooking. Answer with only the steps.
                """
            foods = """
                The user gives steps of a recipe. Write every food that appears in them, one per line, only the name of \
                the food, as on a shopping list, also the salt, the oil and the spices. Repeat none. Don't write tools or parts of the stove. Answer with only \
                the list.
                """
        }
    }
}
