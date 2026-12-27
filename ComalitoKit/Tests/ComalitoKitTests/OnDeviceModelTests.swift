import Foundation
import Testing

@testable import ComalitoKit

/// Runs the real speech and language models on this Mac. The recordings are synthetic voices reading a script.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["COMALITO_TEST_MODELS"] != nil))
struct OnDeviceModelTests {
    private func recording(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: "m4a", subdirectory: "Fixtures"))
    }

    private func draft(from transcript: Transcript) async throws -> RecipeDraft {
        var last: RecipeDraft?
        for try await draft in RecipeWriter.write(transcript) { last = draft }
        return try #require(last)
    }

    private func show(_ draft: RecipeDraft) {
        let content = draft.content
        print("##", content.title, "| serves", content.servings ?? 0, "| rim", content.rim)
        for line in content.ingredients { print("  *", line.amount, "|", line.name) }
        for step in content.steps { print("  -", step.text, step.minutes.map { "[\($0) min]" } ?? "") }
        print("  notes:", content.notes)
        for flag in draft.flags { print("  !", flag.reason, flag.moment?.quote ?? "", flag.moment?.time ?? 0) }
    }

    @Test(.timeLimit(.minutes(5))) func `writes the English recording`() async throws {
        let transcript = try await Transcriber.transcribe(recording("english"))
        print(transcript.text)
        #expect(transcript.language == "en")
        #expect(transcript.words.last?.start ?? 0 > 30)

        let draft = try await draft(from: transcript)
        show(draft)
        let garlic = try #require(
            draft.content.ingredients.first { $0.name.localizedCaseInsensitiveContains("garlic") }
        )
        #expect(garlic.amount.hasPrefix("5"))
        #expect(draft.flags.contains { $0.id == garlic.id && $0.reason == .corrected(from: "4") })
        #expect(draft.content.steps.count >= 4)
    }

    /// Apple's filter refuses the sentence about the chiles, and long talk makes the model repeat itself.
    @Test(.timeLimit(.minutes(5))) func `writes words that Apple's filter refuses`() async throws {
        let said = """
            Agarras una olla y acomodas seis piezas de pollo. Y agarras unos dos chiles, le quitas la cola, los \
            enjuagas y se los pones también ahí adentro.
            """
        let draft = try await draft(from: Transcript(text: said, language: "es"))
        show(draft)
        #expect(draft.content.ingredients.contains { $0.name.localizedCaseInsensitiveContains("chile") })
        #expect(draft.content.steps.contains { $0.text.localizedCaseInsensitiveContains("cola") })
    }

    @Test(.timeLimit(.minutes(5))) func `writes the Spanish recording in Spanish`() async throws {
        let transcript = try await Transcriber.transcribe(recording("spanish"))
        print(transcript.text)
        #expect(transcript.language == "es")

        let draft = try await draft(from: transcript)
        show(draft)
        let chiles = try #require(draft.content.ingredients.first { $0.name.localizedCaseInsensitiveContains("chile") })
        #expect(chiles.amount.hasPrefix("3"))
        #expect(draft.content.steps.count >= 2)
    }
}
