import Foundation

/// Finds where the speaker changed their mind about a number: "four cloves, no wait, five cloves".
/// Rules do this, not the model, because the model kept the first number when it was tested.
enum SelfCorrections {
    struct Correction: Hashable, Sendable {
        var old: Double
        var new: Double
        /// Stems of the words both numbers are about, such as ["garlic", "clove"].
        var subject: [String]
        var moment: SpokenMoment
    }

    struct Result: Sendable {
        /// What was meant, ready for the model.
        var text: String
        var corrections: [Correction]
    }

    private static let cues: [[String]] = [
        ["no", "wait"], ["no", "weight"], ["no", "way"], ["no", "sorry"], ["no", "no"], ["scratch", "that"],
        ["make", "that"], ["make", "it"], ["i", "mean"], ["i", "meant"], ["or", "rather"], ["mejor", "dicho"],
        ["no", "perdon"], ["quise", "decir"], ["actually"], ["sorry"], ["perdon"], ["digo"], ["no"],
    ]
    /// Only a correction when the speaker paused, because "wait three minutes" is an instruction.
    private static let pausedCues: Set<String> = ["wait", "weight", "espera"]
    private static let fillers: Set<String> = [
        "um", "uh", "eh", "este", "like", "well", "bueno", "its", "it's", "son", "que",
    ]
    private static let joiners: Set<String> = ["and", "y", "e", "then", "but", "pero", "luego", "of", "de", "or", "o"]

    static func resolve(_ transcript: Transcript) -> Result {
        if transcript.isWritten == true { return Result(text: transcript.text, corrections: []) }
        let words = transcript.words.map { spellOutUnits($0.text) }
        let keys = words.map { Words.key($0) }
        var output: [String] = []
        var corrections: [Correction] = []
        var index = 0
        while index < words.count {
            if let match = correction(at: index, words, keys) {
                corrections.append(
                    Correction(
                        old: match.old,
                        new: match.new,
                        subject: match.subject.map { Words.stem($0) },
                        moment: moment(in: transcript, from: index, to: match.quoteEnd)
                    )
                )
                output += match.replacement
                index = match.next
            } else {
                output.append(words[index])
                index += 1
            }
        }
        return Result(text: output.joined(separator: " "), corrections: corrections)
    }

    private struct Match {
        var old: Double
        var new: Double
        var subject: [String]
        var replacement: [String]
        var quoteEnd: Int
        var next: Int
    }

    private static func correction(at start: Int, _ words: [String], _ keys: [String]) -> Match? {
        guard let (old, used) = number(from: start, words, keys) else { return nil }
        let subjectStart = start + used
        // Up to four words may sit between the number and the change of mind.
        for cueStart in subjectStart...min(subjectStart + 4, keys.count) where cueStart < keys.count {
            guard let cueEnd = skipCues(from: cueStart, words, keys) else {
                // The change of mind may start a new sentence ("4 cloves. No, 5 cloves."), but nothing else may.
                let endsSentence = ".!?".contains(words[cueStart].last ?? " ") && !words[cueStart].hasSuffix("...")
                if endsSentence, skipCues(from: cueStart + 1, words, keys) == nil { return nil }
                if number(from: cueStart, words, keys) != nil { return nil }
                continue
            }
            guard let (new, newUsed) = number(from: cueEnd, words, keys), new != old else { return nil }
            let subject = Array(subjectStart..<cueStart)
            let after = cueEnd + newUsed
            let newWords = Array(words[cueEnd..<after])

            if subject.isEmpty {
                // "two, no, three tomatoes"
                let following = keys[after...].prefix(2).filter { !joiners.contains($0) }
                return Match(
                    old: old,
                    new: new,
                    subject: Array(following),
                    replacement: newWords,
                    quoteEnd: min(after + 1, words.count),
                    next: after
                )
            }
            if after < keys.count, Words.stem(keys[after]) == Words.stem(keys[subject[0]]) {
                // "four cloves, no wait, five cloves"
                return Match(
                    old: old,
                    new: new,
                    subject: subject.map { keys[$0] },
                    replacement: newWords,
                    quoteEnd: min(after + 1, words.count),
                    next: after
                )
            }
            let endsHere = after >= keys.count || joiners.contains(keys[after])
            if endsHere || ",.;:!?…".contains(words[after - 1].last ?? " ") {
                // "two tomatoes... no, three, and half an onion"
                var carried = subject.map { words[$0] }
                let ending = String(words[after - 1].reversed().prefix { ",.;:!?…".contains($0) }.reversed())
                carried[carried.count - 1] =
                    carried[carried.count - 1].trimmingCharacters(in: .punctuationCharacters) + ending
                let bare = newWords.map { $0.trimmingCharacters(in: .init(charactersIn: ",.;:!?…")) }
                return Match(
                    old: old,
                    new: new,
                    subject: subject.map { keys[$0] },
                    replacement: bare + carried,
                    quoteEnd: after,
                    next: after
                )
            }
            return nil
        }
        return nil
    }

    /// Reads up to the next pause, so "three, and a half onion" is not 3½.
    private static func number(from start: Int, _ words: [String], _ keys: [String]) -> (value: Double, count: Int)? {
        let pause = words[start...].firstIndex { ",.;:!?…".contains($0.last ?? " ") } ?? words.count - 1
        guard start <= pause else { return nil }
        let keys = keys[start...pause]
        if let number = SpokenNumber.read(keys) { return number }
        return keys.first == "a" || keys.first == "an" ? (1, 1) : nil
    }

    /// The index after one or more ways of saying "no, I mean", or nothing if there are none here.
    private static func skipCues(from start: Int, _ words: [String], _ keys: [String]) -> Int? {
        var index = start
        var found = false
        while index < keys.count {
            if let cue = cues.first(where: { keys[index...].starts(with: $0) }) {
                index += cue.count
                found = true
            } else if pausedCues.contains(keys[index]), found || ",.…".contains(words[index].last ?? " ") {
                index += 1
                found = true
            } else if fillers.contains(keys[index]) {
                index += 1
            } else {
                break
            }
        }
        return found ? index : nil
    }

    private static func moment(in transcript: Transcript, from start: Int, to end: Int) -> SpokenMoment {
        let words = transcript.words[start..<min(end, transcript.words.count)]
        let quote = words.map(\.text).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: ",.;: "))
        return SpokenMoment(quote: quote, time: transcript.words[start].start)
    }

    /// Dictation writes "two pounds" as "£2".
    private static func spellOutUnits(_ word: String) -> String {
        guard let match = word.wholeMatch(of: /£(\d+(?:[.,]\d+)?)([,.;:!?]*)/) else { return word }
        return "\(match.1) \(match.1 == "1" ? "pound" : "pounds")\(match.2)"
    }
}
