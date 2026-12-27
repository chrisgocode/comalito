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

    /// All that is known about a recipe before it is written: what its recording was called.
    static func unwritten(recordingName: String?, source: RecipeSource? = nil) -> RecipeDraft? {
        guard recordingName != nil || source != nil else { return nil }
        var draft = RecipeDraft(content: RecipeContent(link: source?.url?.absoluteString))
        draft.source = source
        draft.use(recordingName: recordingName)
        return draft
    }

    /// How many lines are worth a look, the name included.
    public var checks: Int { flags.count + (nameCheck == nil ? 0 : 1) }

    /// The recording had no recipe in it.
    public var isEmpty: Bool { content.ingredients.isEmpty && content.steps.isEmpty }

    /// Written like this when no amount was said.
    public static func unsaidAmount(language: String) -> String { language.hasPrefix("es") ? "algo" : "some" }
}
