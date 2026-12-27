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
        print(
            "##",
            content.title,
            "| serves",
            content.servings ?? 0,
            "| rim",
            content.rim,
            "| name",
            draft.nameCheck ?? "said"
        )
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

    /// The way people really explain things: shopping first, out of order, with other dishes and the stove in between.
    @Test(.timeLimit(.minutes(5))) func `writes a messy recording in order`() async throws {
        let said = """
            Bueno, ahorita te digo, compras un cuarto de crema y un queso crema chiquito, de los que están \
            ahí con los yogures, ahí están. Y compras tres chiles poblanos, de los grandes, y una bolsa de \
            rigatoni. Eso alcanza como para seis personas, no hagas mucho. Primero pones a cocer el \
            rigatoni con tantita sal y un chorrito de aceite para que no se te pegue. Ya que esté, lo \
            escurres y ahí lo dejas. Mientras, en la licuadora echas el queso crema, echas la crema, pero \
            antes de eso los chiles los asas en el comal, los pelas, les sacas las semillas y las venas, \
            todo. Y ya van a la licuadora también, con un diente de ajo y un cubito de ese de pollo, del \
            que tiene tu tía, no del otro. Si lo ves muy espeso le echas media taza de leche. Lo mueles \
            bien, bien molidito. Luego en una cazuela derrites dos cucharadas de mantequilla y echas la \
            salsa esa que moliste. La mueves unos cinco minutos. Y luego le echas el rigatoni arriba y le \
            pones la mecha bien bajita, y ahí lo dejas unos diez minutos. El elote se lo pones al último, \
            una lata. Y ya, el arroz ya sabes hacerlo tú. Ya es todo, ya quedó.
            """
        let draft = try await draft(from: Transcript(text: said, language: "es"))
        show(draft)
        let foods = draft.content.ingredients.map(\.name).joined(separator: ", ")
        #expect(draft.content.servings == 6)
        for food in ["rigatoni", "chiles poblanos", "ajo", "crema", "leche", "mantequilla", "elote"] {
            #expect(foods.localizedCaseInsensitiveContains(food))
        }
        #expect(!foods.localizedCaseInsensitiveContains("mecha"))
        let steps = draft.content.steps.map(\.text)
        #expect((7...20).contains(steps.count))
        let peeling = try #require(steps.firstIndex { $0.localizedCaseInsensitiveContains("pela") })
        let butter = try #require(steps.firstIndex { $0.localizedCaseInsensitiveContains("mantequilla") })
        #expect(peeling < butter)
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

    @Test(
        .timeLimit(.minutes(5)),
        arguments: [
            (
                """
                Pones dos pechugas de pollo en agua con sal. Mientras, licúas tres chiles guajillo con un diente de ajo. \
                Fríes la salsa cinco minutos y le echas el pollo. Lo dejas otros diez minutos. Y así queda la tinga de mi \
                mamá.
                """, "es", "tinga"
            ),
            (
                """
                Brown a pound of beef, then add two chopped onions and a can of tomatoes. Simmer it for an hour. Serve it \
                over rice. That's what my grandma called Sunday gravy.
                """, "en", "sunday gravy"
            ),
            ("Agarras seis piezas de pollo y las pones en una olla con dos papas. Las cueces media hora.", "es", nil),
        ] as [(String, String, String?)]
    )
    func `takes the name from anywhere in the recording`(said: String, language: String, name: String?) async throws {
        let draft = try await draft(from: Transcript(text: said, language: language))
        show(draft)
        #expect((draft.nameCheck == nil) == (name != nil))
        if let name { #expect(draft.content.title.localizedCaseInsensitiveContains(name)) }
    }
}
