import Foundation

/// A recipe written from a recording, waiting for the cook to check it.
public struct RecipeDraft: Codable, Hashable, Sendable {
    /// A line worth a second look.
    public struct Flag: Codable, Hashable, Identifiable, Sendable {
        public enum Reason: Codable, Hashable, Sendable {
            /// The speaker changed their mind. Holds the first amount, such as "2".
            case corrected(from: String)
            /// Mentioned without saying how much.
            case missingAmount
        }

        /// The ingredient it is about.
        public var id: UUID
        public var reason: Reason
        public var moment: SpokenMoment?

        public init(id: UUID, reason: Reason, moment: SpokenMoment?) {
            self.id = id
            self.reason = reason
            self.moment = moment
        }
    }

    /// Why the dish's name is worth a second look.
    public enum NameCheck: Codable, Hashable, Sendable {
        /// Nobody said a name, so the model came up with one.
        case suggested
        /// It is what the recording was called. Holds the model's name, if it had one.
        case fromRecording(suggestion: String?)
    }

    public var content: RecipeContent
    public var flags: [Flag]
    /// The cook writes it, beside the recording's words.
    public var isByHand: Bool
    /// Nothing once the name was said, or the cook has looked at it.
    public var nameCheck: NameCheck?
    /// Our server wrote it. Otherwise it can still be written again there.
    public internal(set) var isFromServer: Bool?
    /// What someone called the recording before it was imported.
    public internal(set) var recordingName: String?
    /// Nothing for a recording.
    public internal(set) var source: RecipeSource?
    /// Copied from a page that describes its recipe exactly, so nothing had to be written.
    public internal(set) var isAsPublished: Bool?
    /// Worked out from what a video shows. Every amount is an estimate.
    public internal(set) var isFromPictures: Bool?
    /// The words turned out to hold no recipe, so writing from them again is no use.
    var needsPictures: Bool?

    public init(
        content: RecipeContent,
        flags: [Flag] = [],
        isByHand: Bool = false,
        nameCheck: NameCheck? = nil
    ) {
        self.nameCheck = nameCheck
        self.content = content
        self.flags = flags
        self.isByHand = isByHand
    }

    /// What the model saw in a video. There are no words to check it against.
    init(seen: WrittenRecipe) {
        var content = RecipeContent(
            title: DishName.tidied(seen.title),
            servings: seen.servings > 0 ? seen.servings : nil,
            ingredients: seen.ingredients.map { Ingredient(amount: Amount.display($0.quantity), name: $0.name) },
            steps: seen.steps.map { Step(text: $0.text, minutes: $0.minutes > 0 ? $0.minutes : nil) }
        )
        content.rim = .suggested(title: content.title, ingredients: content.ingredients)
        self.init(content: content.tidied())
        isFromPictures = true
        isFromServer = true
    }

    /// All that is known about a recipe before it is written: what its recording was called.
    static func unwritten(recordingName: String?, source: RecipeSource? = nil) -> RecipeDraft? {
        guard recordingName != nil || source != nil else { return nil }
        var draft = RecipeDraft(content: RecipeContent(link: source?.url?.absoluteString))
        draft.source = source
        draft.use(recordingName: recordingName)
        return draft
    }

    /// Says in the notes how sure a recipe is, since that should stay with it.
    mutating func explainPictures(language: String) {
        guard !isEmpty else { return }
        let isSpanish = language.hasPrefix("es")
        var notes = content.notes.isEmpty ? [] : [content.notes]
        if isFromPictures == true {
            notes.append(
                isSpanish
                    ? "Deducida de las imágenes de un video. Las cantidades son aproximadas."
                    : "Worked out from what a video shows. Amounts are estimates."
            )
        }
        if let page = source?.cooksPage?.absoluteString, content.link != page {
            notes.append(isSpanish ? "La receta original: \(page)" : "The cook’s own recipe: \(page)")
        }
        content.notes = notes.joined(separator: "\n")
    }

    /// How many lines are worth a look, the name included.
    public var checks: Int { flags.count + (nameCheck == nil ? 0 : 1) }

    /// The recording had no recipe in it.
    public var isEmpty: Bool { content.ingredients.isEmpty && content.steps.isEmpty }

    /// Too little to cook from. Then a video's pictures tell more than its words.
    var isThin: Bool { content.ingredients.count < 3 || content.steps.count < 2 }

    /// Written like this when no amount was said.
    public static func unsaidAmount(language: String) -> String { language.hasPrefix("es") ? "algo" : "some" }
}
