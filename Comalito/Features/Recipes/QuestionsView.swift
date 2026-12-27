import ComalitoKit
import SwiftUI

/// What two people changed at the same time, side by side. The one that was saved first stays unless the other is
/// chosen here.
struct QuestionsView: View {
    var recipe: RecipeRecord
    var changes: [DatedChange]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var questions: [RecipeMerge.Question]
    @State private var usesMine: Set<RecipeMerge.Question.Part> = []

    init(recipe: RecipeRecord, changes: [DatedChange]) {
        self.recipe = recipe
        self.changes = changes
        _questions = State(initialValue: recipe.questions)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(questions) { section($0) }
                }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) {
                Button("Save", action: save).buttonStyle(.primary)
                    .padding(.horizontal, Space.margin).padding(.bottom, 4)
            }
            .navigationTitle(recipe.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
    }

    private func section(_ question: RecipeMerge.Question) -> some View {
        let change = change(for: question)
        let other: String? = if case .person(let name)? = change?.author { name } else { nil }
        return VStack(alignment: .leading, spacing: 6) {
            Text(heading(question, other)).type(.screenTitle).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
            choice(
                question.theirs,
                detail: change?.summary ?? String(localized: "Saved first"),
                isChosen: !usesMine.contains(question.part)
            ) { usesMine.remove(question.part) }
            choice(
                question.mine,
                detail: String(localized: "What you wrote"),
                isChosen: usesMine.contains(question.part)
            ) { usesMine.insert(question.part) }
        }
    }

    private func choice(
        _ text: String,
        detail: String,
        isChosen: Bool,
        choose: @escaping () -> Void
    ) -> some View {
        ChoiceRow(title: text.isEmpty ? "Nothing" : "\(text)", detail: "\(detail)", isChosen: isChosen, choose: choose)
    }

    private func heading(_ question: RecipeMerge.Question, _ other: String?) -> LocalizedStringKey {
        let what =
            switch question.part {
            case .title: String(localized: "the name")
            case .from: String(localized: "who it’s from")
            case .servings: String(localized: "how many it serves")
            case .notes: String(localized: "the notes")
            case .amount: String(localized: "the \(question.about)")
            case .name: String(localized: "an ingredient")
            case .step: String(localized: "a step")
            }
        return other.map { "You and \($0) both changed \(what)" } ?? "Two devices changed \(what)"
    }

    /// The change that was saved first, if it is one of a line.
    private func change(for question: RecipeMerge.Question) -> DatedChange? {
        let line: UUID? =
            switch question.part {
            case .amount(let id), .name(let id), .step(let id): id
            default: nil
            }
        let theirs = changes.filter { $0.author != .me }
        return theirs.first { $0.change.id == line } ?? theirs.first { $0.versionID == recipe.versionID }
    }

    private func save() {
        let isSaved = model.save {
            for question in questions {
                try model.library.answer(question, in: recipe.id, useMine: usesMine.contains(question.part))
            }
        }
        if isSaved { dismiss() }
    }
}
