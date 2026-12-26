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

    public var content: RecipeContent
    public var flags: [Flag]
    /// The cook writes it, beside the recording's words.
    public var isByHand: Bool

    public init(content: RecipeContent, flags: [Flag] = [], isByHand: Bool = false) {
        self.content = content
        self.flags = flags
        self.isByHand = isByHand
    }

    /// The recording had no recipe in it.
    public var isEmpty: Bool { content.ingredients.isEmpty && content.steps.isEmpty }

    /// Written like this when no amount was said.
    public static func unsaidAmount(language: String) -> String { language.hasPrefix("es") ? "algo" : "some" }
}
