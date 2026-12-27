import Foundation

/// What was said, word by word, with the moment of each word in the recording.
public struct Transcript: Codable, Hashable, Sendable {
    public struct Word: Codable, Hashable, Sendable {
        /// As written, with its punctuation: "tomatoes,".
        public var text: String
        public var start: TimeInterval

        public init(_ text: String, at start: TimeInterval) {
            self.text = text
            self.start = start
        }
    }

    public var words: [Word]
    /// The language that was spoken, such as "en" or "es".
    public var language: String
    /// Read, not heard. Then there is no recording to play, and nobody corrected themselves.
    public internal(set) var isWritten: Bool?

    public init(words: [Word], language: String) {
        self.words = words
        self.language = language
    }

    /// For tests and typed text. Words are half a second apart.
    public init(text: String, language: String) {
        let parts = text.split(whereSeparator: \.isWhitespace)
        self.init(words: parts.enumerated().map { Word(String($1), at: Double($0) / 2) }, language: language)
    }

    public var text: String { words.map(\.text).joined(separator: " ") }
}

/// Words from the recording that explain a line, and where to play from.
public struct SpokenMoment: Codable, Hashable, Sendable {
    public var quote: String
    public var time: TimeInterval

    public init(quote: String, time: TimeInterval) {
        self.quote = quote
        self.time = time
    }
}
