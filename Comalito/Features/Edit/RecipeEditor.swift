import ComalitoKit
import SwiftUI

/// Edits a recipe, or writes a new one when `recipe` is nothing.
struct RecipeEditor: View {
    var recipe: RecipeRecord?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var content: RecipeContent
    @State private var isAskingWhy = false
    @State private var isDiscarding = false

    init(recipe: RecipeRecord?) {
        self.recipe = recipe
        var content = recipe?.content ?? RecipeContent()
        if recipe == nil {
            content.ingredients = [Ingredient()]
            content.steps = [Step()]
        }
        _content = State(initialValue: content)
    }

    var body: some View {
        RecipeForm(content: $content, changes: recipe.map { RecipeChange.between($0.content, content) } ?? [])
            .navigationTitle(recipe == nil ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasEdits)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { if hasEdits { isDiscarding = true } else { dismiss() } }
                        .confirmationDialog(
                            "Discard your changes?",
                            isPresented: $isDiscarding,
                            titleVisibility: .visible
                        ) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SaveButton(action: save).disabled(
                        content.title.trimmingCharacters(in: .whitespaces).isEmpty
                    )
                }
            }
            .presentsMessages()
            .sheet(isPresented: $isAskingWhy) {
                WhyView(changes: lineChanges) { reason in finish(reason: reason) }
            }
    }

    private var hasEdits: Bool {
        recipe.map { $0.content.tidied() != content.tidied() }
            ?? !(content.title.isEmpty && content.tidied().ingredients.isEmpty && content.tidied().steps.isEmpty)
    }

    private var lineChanges: [RecipeChange] { recipe.map { RecipeChange.between($0.content, prepared) } ?? [] }

    /// Timers follow the wording: "cook 20 minutes" gets a 20 minute timer.
    private var prepared: RecipeContent {
        var content = content.tidied()
        let old = Dictionary((recipe?.content.steps ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in content.steps.indices {
            let step = content.steps[index]
            if let minutes = StepReader.minutes(in: step.text) {
                content.steps[index].minutes = minutes
            } else if old[step.id]?.text != step.text {
                content.steps[index].minutes = nil
            }
        }
        if recipe == nil { content.rim = .suggested(title: content.title, ingredients: content.ingredients) }
        return content
    }

    private func save() {
        // Only changes to amounts, ingredients and steps are worth explaining.
        if lineChanges.isEmpty { finish(reason: nil) } else { isAskingWhy = true }
    }

    private func finish(reason: String?) {
        let id = recipe?.id ?? UUID()
        guard model.save({ try model.library.saveRecipe(id, prepared, reason: reason) }) else { return }
        dismiss()
        if recipe == nil, let saved = model.library.recipe(id) {
            model.section = .recipes
            model.recipePath.append(saved)
        }
    }
}

/// The fields of a recipe. Used for editing, typing a new one, and writing beside a recording's words.
struct RecipeForm: View {
    @Binding var content: RecipeContent
    var changes: [RecipeChange] = []

    private enum Field: Hashable { case title, from, amount(UUID), name(UUID), step(UUID), notes }

    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        List {
            Section {
                TextField("Name of the dish", text: $content.title, prompt: .hint("Name of the dish"), axis: .vertical)
                    .type(.draftName)
                    .focused($focus, equals: .title)
                    .submitLabel(.next)
                    .padding(12)
                    .background(Color.fill, in: .rect(cornerRadius: 10))
                FormRow(title: "From") {
                    TextField(
                        "Who told you?",
                        text: Binding(get: { content.from ?? "" }, set: { content.from = $0 }),
                        prompt: .hint("Who told you?")
                    )
                    .multilineTextAlignment(.trailing)
                    .focused($focus, equals: .from)
                }
                FormRow(title: "Serves") { ServingsMenu(servings: $content.servings) }
                FormRow(title: "Plate") { rim }
            }
            .plainRow()
            Section {
                SectionTitle("Ingredients").padding(.top, 12)
                ForEach($content.ingredients) { $line in ingredient($line) }
                    .onMove { content.ingredients.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { content.ingredients.remove(atOffsets: $0) }
                add("Add ingredient") {
                    let line = Ingredient()
                    content.ingredients.append(line)
                    focus = .amount(line.id)
                }
            }
            .plainRow()
            Section {
                SectionTitle("Steps").padding(.top, 12)
                ForEach($content.steps) { $step in
                    self.step($step, number: (content.steps.firstIndex { $0.id == step.id } ?? 0) + 1)
                }
                .onMove { content.steps.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { content.steps.remove(atOffsets: $0) }
                add("Add step") {
                    let step = Step()
                    content.steps.append(step)
                    focus = .step(step.id)
                }
            }
            .plainRow()
            Section {
                SectionTitle("Notes").padding(.top, 12)
                TextField(
                    "Anything worth remembering",
                    text: $content.notes,
                    prompt: .hint("Anything worth remembering"),
                    axis: .vertical
                )
                .type(.body)
                .lineLimit(3...)
                .focused($focus, equals: .notes)
                .padding(12)
                .background(Color.fill, in: .rect(cornerRadius: 10))
            }
            .plainRow()
        }
        .listStyle(.plain)
        .listRowSpacing(8)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.ground)
        .foregroundStyle(Color.ink)
        // The caret is live, so it is blue.
        .tint(Color.live)
    }

    private var rim: some View {
        Menu {
            ForEach(Rim.allCases, id: \.self) { rim in
                Button {
                    content.rim = rim
                } label: {
                    Label {
                        Text(rim.name)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(rim.color)
                    }
                }
            }
        } label: {
            Plate(rim: content.rim, diameter: 30).frame(minHeight: 44)
        }
        .accessibilityLabel("Plate color")
        .accessibilityValue(Text(content.rim.name))
    }

    private func ingredient(_ line: Binding<Ingredient>) -> some View {
        let change = changes.first { $0.id == line.wrappedValue.id && $0.old != nil && $0.new != nil }
        let isLarge = typeSize.isAccessibilitySize
        let fields =
            isLarge
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        return HStack(alignment: .top, spacing: 6) {
            fields {
                TextField("Amount", text: line.amount, prompt: .hint("Amount"))
                    .type(.amount)
                    .focused($focus, equals: .amount(line.wrappedValue.id))
                    .submitLabel(.next)
                    .onSubmit { focus = .name(line.wrappedValue.id) }
                    .field()
                    .frame(width: isLarge ? nil : 112)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Ingredient", text: line.name, prompt: .hint("Ingredient"), axis: .vertical)
                        .type(.body)
                        .focused($focus, equals: .name(line.wrappedValue.id))
                    if let old = change?.old {
                        Text("Was \(old)").type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                }
                .field()
            }
            handle
        }
    }

    private func step(_ step: Binding<Step>, number: Int) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(number)").type(.amount).frame(width: 24, alignment: .leading).padding(.top, 12)
            VStack(alignment: .leading, spacing: 4) {
                TextField(
                    "Step",
                    text: step.text,
                    prompt: .hint(number == 1 ? "First step" : "Next step"),
                    axis: .vertical
                )
                .type(.body)
                .focused($focus, equals: .step(step.wrappedValue.id))
                if let minutes = StepReader.minutes(in: step.wrappedValue.text) {
                    Label("\(minutes.durationText) timer", systemImage: "timer")
                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                }
            }
            .field()
            handle
        }
    }

    private var handle: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(Color.secondaryInk)
            .frame(width: 32, height: 44)
            .accessibilityHidden(true)
    }

    private func add(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus").type(.button)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    fileprivate func field() -> some View {
        padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.fill, in: .rect(cornerRadius: 10))
    }

    fileprivate func plainRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Space.margin, bottom: 0, trailing: Space.margin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.ground)
    }
}

extension Rim {
    var name: LocalizedStringResource {
        switch self {
        case .tomato: "Red"
        case .herb: "Green"
        case .bean: "Brown"
        case .jamaica: "Pink"
        case .steel: "Grey blue"
        }
    }
}

/// Asks once why something changed. The answer is what makes the history worth reading.
struct WhyView: View {
    var changes: [RecipeChange]
    var save: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Why did you change it?").type(.draftName).accessibilityAddTraits(.isHeader)
                ForEach(changes.prefix(changes.count == 1 ? 1 : 3)) { change in
                    ChangeRow(
                        name: change.name,
                        old: change.old,
                        new: change.new,
                        isStep: change.isStep,
                        size: changes.count == 1 ? 66 : 34
                    )
                }
                if changes.count > 3 {
                    Text("And \(changes.count - 3) more").type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                TextField("Mamá said more", text: $reason, prompt: .hint("Mamá said more"), axis: .vertical)
                    .type(.body)
                    .lineLimit(2...5)
                    .focused($isFocused)
                    .tint(Color.live)
                    .padding(12)
                    .background(Color.fill, in: .rect(cornerRadius: 10))
                VStack(spacing: 4) {
                    Button("Save") { finish(reason) }.buttonStyle(.primary)
                        .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Save without a reason") { finish(nil) }
                        .type(.button).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: 48)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(Space.margin)
            .padding(.top, 10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
        .presentationDetents([.medium, .large])
        .onAppear { isFocused = true }
    }

    private func finish(_ reason: String?) {
        dismiss()
        save(reason)
    }
}
