import Foundation

/// Puts together what two people changed in a recipe at the same time, line by line.
///
/// Different lines, or different parts of one line, need no question. Where both changed the same thing, theirs stands
/// because it was saved first, and the question says what this person had written. Nothing anybody wrote is dropped:
/// a line one of them changed stays even if the other took it out.
public struct RecipeMerge: Hashable, Sendable {
    public struct Question: Codable, Hashable, Identifiable, Sendable {
        public enum Part: Codable, Hashable, Sendable {
            case title, from, servings, notes
            case amount(UUID), name(UUID), step(UUID)
        }

        public var part: Part
        /// What it is about, such as "garlic cloves". Empty when the texts speak for themselves.
        public var about: String
        public var theirs: String
        public var mine: String
        public var id: Part { part }
    }

    public var content: RecipeContent
    public var questions: [Question]

    /// `base` is what both started from.
    public init(base: RecipeContent, mine: RecipeContent, theirs: RecipeContent) {
        var questions: [Question] = []

        /// The one that changed. If both did, theirs, and a question.
        func pick<Value: Equatable>(
            _ base: Value?,
            _ mine: Value,
            _ theirs: Value,
            _ ask: (() -> Question)? = nil
        ) -> Value {
            if mine == theirs || mine == base { return theirs }
            if theirs == base { return mine }
            if let ask { questions.append(ask()) }
            return theirs
        }

        var content = theirs
        content.title = pick(base.title, mine.title, theirs.title) {
            .init(part: .title, about: "", theirs: theirs.title, mine: mine.title)
        }
        content.from = pick(base.from, mine.from, theirs.from) {
            .init(part: .from, about: "", theirs: theirs.from ?? "", mine: mine.from ?? "")
        }
        content.servings = pick(base.servings, mine.servings, theirs.servings) {
            .init(
                part: .servings,
                about: "",
                theirs: theirs.servings.map(String.init) ?? "",
                mine: mine.servings.map(String.init) ?? ""
            )
        }
        content.notes = pick(base.notes, mine.notes, theirs.notes) {
            .init(part: .notes, about: "", theirs: theirs.notes, mine: mine.notes)
        }
        content.rim = pick(base.rim, mine.rim, theirs.rim)
        content.link = pick(base.link, mine.link, theirs.link)
        content.ingredients = Self.lines(base.ingredients, mine.ingredients, theirs.ingredients) { was, mine, theirs in
            var line = theirs
            line.amount = pick(was?.amount, mine.amount, theirs.amount) {
                .init(part: .amount(theirs.id), about: theirs.name, theirs: theirs.amount, mine: mine.amount)
            }
            line.name = pick(was?.name, mine.name, theirs.name) {
                .init(part: .name(theirs.id), about: "", theirs: theirs.name, mine: mine.name)
            }
            return line
        }
        content.steps = Self.lines(base.steps, mine.steps, theirs.steps) { was, mine, theirs in
            var line = theirs
            line.text = pick(was?.text, mine.text, theirs.text) {
                .init(part: .step(theirs.id), about: "", theirs: theirs.text, mine: mine.text)
            }
            line.minutes = pick(was?.minutes, mine.minutes, theirs.minutes)
            return line
        }
        self.content = content
        self.questions = questions
    }

    /// In their order. What only this person added goes after the line it was written under.
    private static func lines<Line: Identifiable & Equatable>(
        _ base: [Line],
        _ mine: [Line],
        _ theirs: [Line],
        merge: (Line?, Line, Line) -> Line
    ) -> [Line] {
        func byID(_ lines: [Line]) -> [Line.ID: Line] {
            Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let (before, my, their) = (byID(base), byID(mine), byID(theirs))
        var result: [Line] = theirs.compactMap { line in
            guard let own = my[line.id] else {
                // Taken out here. It stays only if they added or changed it meanwhile.
                return before[line.id] == line ? nil : line
            }
            return merge(before[line.id], own, line)
        }
        for (index, line) in mine.enumerated() where their[line.id] == nil && before[line.id] != line {
            let above = mine[..<index].last { line in result.contains { $0.id == line.id } }
            let place = above.flatMap { above in result.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
            result.insert(line, at: place)
        }
        return result
    }
}

extension RecipeContent {
    /// The recipe with this person's answer in place of the other's.
    public func answering(_ question: RecipeMerge.Question) -> RecipeContent {
        var content = self
        switch question.part {
        case .title: content.title = question.mine
        case .from: content.from = question.mine.nonEmpty
        case .servings: content.servings = Int(question.mine)
        case .notes: content.notes = question.mine
        case .amount(let id):
            for index in content.ingredients.indices where content.ingredients[index].id == id {
                content.ingredients[index].amount = question.mine
            }
        case .name(let id):
            for index in content.ingredients.indices where content.ingredients[index].id == id {
                content.ingredients[index].name = question.mine
            }
        case .step(let id):
            for index in content.steps.indices where content.steps[index].id == id {
                content.steps[index].text = question.mine
            }
        }
        return content
    }
}
