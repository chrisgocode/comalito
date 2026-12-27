import ComalitoKit
import SwiftUI

/// Check the recipe: what was unclear first in line, everything editable, Save always works.
struct DraftView: View {
    var memo: MemoRecord

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var content: RecipeContent
    @State private var flags: [RecipeDraft.Flag]
    /// Answered lines and the amount each had before, for Undo.
    @State private var answered: [UUID: String] = [:]
    /// Lines that go away on saving. Until then they can come back.
    @State private var removed: Set<UUID> = []
    @State private var nameCheck: RecipeDraft.NameCheck?
    @State private var editing: LineEditor.Line?
    @FocusState private var isNaming: Bool
    private let isByHand: Bool
    private let isSaved: Bool

    init(memo: MemoRecord) {
        self.memo = memo
        let draft = memo.draft ?? RecipeDraft(content: RecipeContent())
        isByHand = draft.isByHand
        isSaved = memo.stage == .reviewed
        var content = draft.content
        if draft.isByHand {
            // Somewhere to start.
            if content.ingredients.isEmpty { content.ingredients = [Ingredient()] }
            if content.steps.isEmpty { content.steps = [Step()] }
        }
        _content = State(initialValue: content)
        _flags = State(initialValue: draft.flags)
        _nameCheck = State(initialValue: draft.nameCheck)
    }

    private var open: [RecipeDraft.Flag] { flags.filter { answered[$0.id] == nil && !removed.contains($0.id) } }
    private var checks: Int { open.count + (nameCheck == nil ? 0 : 1) }

    var body: some View {
        Group {
            if isByHand {
                RecipeForm(content: $content)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let transcript = memo.transcript, !transcript.words.isEmpty {
                            SpokenWords(transcript: transcript, url: sound)
                        }
                    }
            } else {
                draft
            }
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            Button("Save recipe", action: save)
                .buttonStyle(.primary)
                .disabled(content.title.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 4)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isSaved {
                    DiscardButton(hasEdits: hasEdits)
                } else {
                    DeleteMemoButton(id: memo.id)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let sound { play(sound) } else { PageLink(source: memo.source) }
            }
        }
        .sheet(item: $editing, onDismiss: dropEmptyLines) { LineEditor(line: $0, content: $content) }
        .protectsEdits(isSaved && hasEdits)
        // Also when the app is put away, since it may not come back.
        .onChange(of: scenePhase) { if scenePhase != .active { keep() } }
        .onDisappear {
            model.player.stop()
            keep()
        }
        .onAppear {
            // Saved before, and perhaps edited since: check the recipe as it is now.
            if isSaved, let recipe { content = recipe.content }
        }
    }

    /// Set once it was saved before.
    private var recipe: RecipeRecord? { memo.recipeID.flatMap { model.library.recipe($0) } }

    private var hasEdits: Bool { !answered.isEmpty || recipe.map { $0.content != kept } ?? false }

    /// The recipe without the lines that were removed.
    private var kept: RecipeContent {
        var kept = content
        kept.ingredients.removeAll { removed.contains($0.id) || $0.name.isEmpty }
        kept.steps.removeAll { removed.contains($0.id) || $0.text.isEmpty }
        return kept
    }

    /// "Keep for later" keeps what was checked too. Does nothing once the recipe is saved or the recording deleted.
    private func keep() {
        model.save {
            try model.library.keepDraft(memo.id, isByHand ? content : kept, openFlags: open, nameCheck: nameCheck)
        }
    }

    private var sound: URL? { memo.hasSound ? model.library.memoURL(memo.id) : nil }

    private func play(_ url: URL) -> some View {
        let isPlaying = model.player.isPlaying(url, from: 0)
        return Button(isPlaying ? "Stop" : "Hear the recording", systemImage: isPlaying ? "stop.fill" : "play.fill") {
            model.player.toggle(url)
        }
    }

    private var draft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TextField("Name of the dish", text: $content.title, prompt: .hint("Name of the dish"), axis: .vertical)
                    .type(.draftName).tint(Color.live).focused($isNaming)
                    .onChange(of: content.title) { nameCheck = nil }
                if let nameCheck {
                    NameCheckView(
                        check: nameCheck,
                        wasSaid: memo.isRecording,
                        keep: { self.nameCheck = nil },
                        use: { content.title = $0 },
                        change: { isNaming = true }
                    )
                }
                Text(
                    checks == 0 ? "Tap any line to edit it." : "\(checks.lines) to check. Tap any line to edit it."
                )
                .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 2)
                if memo.draft?.isFromPictures == true {
                    StatusBox(
                        icon: "eye",
                        title: "Worked out from the video",
                        text:
                            "Nobody says how to make this in the video, so Comal looked at what it shows. Check the amounts and times."
                    ) {
                        if let page = memo.source?.cooksPage {
                            Link("Open the cook’s own recipe", destination: page).buttonStyle(.box).padding(.top, 8)
                        }
                    }
                    .padding(.vertical, 14)
                }
                FormRow(title: "From") {
                    TextField(
                        "Who told you?",
                        text: Binding(get: { content.from ?? "" }, set: { content.from = $0 }),
                        prompt: .hint("Who told you?")
                    )
                    .multilineTextAlignment(.trailing).tint(Color.live)
                }
                FormRow(title: "Serves") { ServingsMenu(servings: $content.servings) }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach($content.ingredients) { $line in
                        RemovableLine(name: line.name, isRemoved: isRemoved(line.id)) {
                            if let flag = flags.first(where: { $0.id == line.id }) {
                                FlagView(
                                    flag: flag,
                                    line: $line,
                                    answered: $answered[line.id],
                                    wasSaid: memo.isRecording,
                                    url: sound
                                ) { editing = .ingredient(line) }
                            } else {
                                Button {
                                    editing = .ingredient(line)
                                } label: {
                                    AmountRow(amount: Amount.display(line.amount), name: line.name)
                                        .frame(minHeight: 44).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    AddLineButton(title: "Add ingredient") {
                        let line = Ingredient()
                        content.ingredients.append(line)
                        editing = .ingredient(line)
                    }
                }
                .padding(.top, 8)
                SectionTitle("Steps").padding(.top, 22).padding(.bottom, 4)
                ForEach(content.steps) { step in
                    RemovableLine(name: step.text, isRemoved: isRemoved(step.id)) {
                        Button {
                            editing = .step(step)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(number(of: step)).type(.amount).frame(minWidth: 26, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.text).type(.body)
                                    if let minutes = step.minutes {
                                        Text(minutes.durationText).type(.supporting).foregroundStyle(Color.secondaryInk)
                                    }
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                AddLineButton(title: "Add step") {
                    let step = Step()
                    content.steps.append(step)
                    editing = .step(step)
                }
                if !content.notes.isEmpty {
                    SectionTitle("Notes").padding(.top, 22).padding(.bottom, 6)
                    Text(linked: content.notes).type(.body)
                }
                if !isSaved, let draft = memo.draft, !draft.isByHand, draft.isFromServer != true,
                    draft.isAsPublished != true
                {
                    StatusBox(
                        icon: "arrow.trianglehead.2.clockwise",
                        title: "Not quite right?",
                        text:
                            "Your iPhone wrote this. Comal’s server can write it again from the same words. What you changed here is replaced."
                    ) {
                        Button("Write it again") { model.writeAgain(memo.id) }.buttonStyle(.box).padding(.top, 8)
                    }
                    .padding(.top, 28)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 24)
            .animation(.easeInOut(duration: 0.3), value: answered)
            .animation(.easeInOut(duration: 0.3), value: nameCheck)
            .animation(.easeInOut(duration: 0.3), value: removed)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func isRemoved(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { removed.contains(id) },
            set: { if $0 { removed.insert(id) } else { removed.remove(id) } }
        )
    }

    /// Counts only the steps that stay.
    private func number(of step: Step) -> String {
        let before = content.steps.prefix { $0.id != step.id }
        return "\(before.count { !removed.contains($0.id) } + 1)"
    }

    /// A new line that was closed without writing anything.
    private func dropEmptyLines() {
        content.ingredients.removeAll { $0.name.isEmpty }
        content.steps.removeAll { $0.text.isEmpty }
    }

    private func save() {
        var id: UUID?
        var checked = (isByHand ? content : kept).tidied()
        if !isSaved { checked.rim = .suggested(title: checked.title, ingredients: checked.ingredients) }
        guard model.save({ id = try model.library.finishMemo(memo.id, as: checked, openFlags: open) }) else { return }
        dismiss()
        if !isSaved, let recipe = id.flatMap({ model.library.recipe($0) }) {
            model.section = .recipes
            model.recipePath = NavigationPath([recipe])
        }
    }
}

struct ServingsMenu: View {
    @Binding var servings: Int?

    var body: some View {
        Menu {
            Button("Not said") { servings = nil }
            ForEach(1...24, id: \.self) { count in Button("\(count)") { servings = count } }
        } label: {
            HStack(spacing: 8) {
                Text(servings.map(String.init) ?? String(localized: "Not said"))
                    .foregroundStyle(servings == nil ? Color.secondaryInk : Color.ink)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.secondaryInk)
            }
            .frame(minHeight: 44)
        }
    }
}

/// A line with a button to remove it. Removed, it stays as a struck row with Undo until the recipe is saved.
private struct RemovableLine<Content: View>: View {
    var name: String
    @Binding var isRemoved: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if isRemoved {
            HStack {
                Text(name).type(.body).strikethrough().lineLimit(1).foregroundStyle(Color.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Removed: \(name)")
                Button("Undo") { isRemoved = false }.type(.button).frame(minHeight: 44)
            }
        } else {
            HStack(alignment: .top, spacing: 4) {
                content.frame(maxWidth: .infinity, alignment: .leading)
                Button("Remove \(name)", systemImage: "minus.circle") { isRemoved = true }
                    .labelStyle(.iconOnly).foregroundStyle(Color.secondaryInk)
                    .frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect)
                    .buttonStyle(.plain)
            }
        }
    }
}

private struct AddLineButton: View {
    var title: LocalizedStringKey
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus").type(.button)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Under a name that nobody said. Editing the name answers it too.
private struct NameCheckView: View {
    var check: RecipeDraft.NameCheck
    var wasSaid: Bool
    var keep: () -> Void
    var use: (String) -> Void
    var change: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                switch check {
                case .suggested where !wasSaid: Text("It had no name, so this is a suggestion.")
                case .suggested: Text("The name wasn’t said, so this is a suggestion.")
                case .fromRecording: Text("The name wasn’t said, so this is what the recording was called.")
                }
            }
            .type(.supporting).foregroundStyle(Color.secondaryInk)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var buttons: some View {
        Button("Keep it", action: keep).buttonStyle(ChosenButtonStyle())
        if case .fromRecording(let suggestion?) = check {
            Button("Use “\(suggestion)”") { use(suggestion) }.buttonStyle(.secondaryFill)
        } else {
            Button("Change it", action: change).buttonStyle(.secondaryFill)
        }
    }
}

/// A line that needs a decision, with the moment it was said.
private struct FlagView: View {
    var flag: RecipeDraft.Flag
    @Binding var line: Ingredient
    /// The amount before it was answered.
    @Binding var answered: String?
    var wasSaid: Bool
    /// The recording, if there is one to play.
    var url: URL?
    var edit: () -> Void

    var body: some View {
        if let before = answered {
            HStack {
                Button(action: edit) {
                    AmountRow(amount: Amount.display(line.amount), name: line.name, isChanged: isCorrection)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Button("Undo") {
                    line.amount = before
                    answered = nil
                }
                .type(.button)
                .frame(minHeight: 44)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                switch flag.reason {
                case .corrected(let old):
                    FlaggedLine(line: line, old: old, size: 44)
                    moment
                    HStack(spacing: 8) {
                        Button("Keep \(number)") { answered = line.amount }.buttonStyle(ChosenButtonStyle())
                        Button("Use \(old)") {
                            answered = line.amount
                            line.amount = [old, Amount(line.amount)?.unit ?? ""].filter { !$0.isEmpty }.joined(
                                separator: " "
                            )
                        }
                        .buttonStyle(.secondaryFill)
                    }
                case .missingAmount:
                    HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                        Text(line.amount).font(.system(size: 28, weight: .semibold).width(.expanded))
                        Text(line.name).type(.dishName)
                    }
                    Text(wasSaid ? "You didn’t say how much." : "It doesn’t say how much.").type(.supporting)
                        .foregroundStyle(Color.secondaryInk)
                    moment
                    HStack(spacing: 8) {
                        Button("Add an amount", action: edit)
                        Button("Keep “\(line.amount)”") { answered = line.amount }
                    }
                    .buttonStyle(.secondaryFill)
                }
            }
            .padding(.vertical, 14)
            .onChange(of: line.amount) { old, new in if answered == nil, old != new { answered = old } }
        }
    }

    private var isCorrection: Bool {
        if case .corrected = flag.reason { return true }
        return false
    }

    private var number: String { Amount(line.amount)?.number ?? line.amount }

    @ViewBuilder private var moment: some View {
        if let moment = flag.moment { Moment(moment, url: url) }
    }
}

/// The words a line came from. They can be heard if there is a recording.
struct Moment: View {
    var moment: SpokenMoment
    var url: URL?

    init(_ moment: SpokenMoment, url: URL?) {
        self.moment = moment
        self.url = url
    }

    var body: some View {
        if let url {
            HearButton(text: "“\(moment.quote)”", time: moment.time, url: url, moment: moment.time)
        } else {
            Text("“\(moment.quote)”").type(.supporting).foregroundStyle(Color.secondaryInk)
        }
    }
}

/// The answer already in place, 44 high.
private struct ChosenButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.button).foregroundStyle(Color.onAction)
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(Color.action, in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Edits one line of a draft.
struct LineEditor: View {
    enum Line: Identifiable {
        case ingredient(Ingredient), step(Step)

        var id: UUID {
            switch self {
            case .ingredient(let line): line.id
            case .step(let step): step.id
            }
        }
    }

    @Binding var content: RecipeContent
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var text: String
    @FocusState private var focus: Field?
    private let line: Line

    private enum Field { case amount, text }

    init(line: Line, content: Binding<RecipeContent>) {
        self.line = line
        _content = content
        switch line {
        case .ingredient(let line):
            // "Some" is what was missing, so there is nothing worth keeping in the field.
            _amount = State(initialValue: ["some", "algo"].contains(line.amount) ? "" : line.amount)
            _text = State(initialValue: line.name)
        case .step(let step): _text = State(initialValue: step.text)
        }
    }

    private var isStep: Bool {
        if case .step = line { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if !isStep { field("Amount", text: $amount).focused($focus, equals: .amount) }
                field(isStep ? "Step" : "Ingredient", text: $text).focused($focus, equals: .text)
                Button("Remove line", role: .destructive) { finish(removing: true) }
                    .type(.button).foregroundStyle(Color.destructive).frame(minHeight: 44)
                Spacer(minLength: 0)
            }
            .tint(Color.live)
            .padding(Space.margin)
            .background(Color.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SaveButton(title: "Done") { finish() } }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focus = isStep ? .text : .amount }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).type(.supporting).foregroundStyle(Color.secondaryInk)
            TextField(title, text: text, axis: .vertical).type(.body)
                .padding(12).background(Color.fill, in: .rect(cornerRadius: 10))
        }
    }

    private func finish(removing isRemoving: Bool = false) {
        let isRemoving = isRemoving || text.trimmingCharacters(in: .whitespaces).isEmpty
        if let index = content.ingredients.firstIndex(where: { $0.id == line.id }) {
            if isRemoving {
                content.ingredients.remove(at: index)
            } else {
                content.ingredients[index].amount = amount
                content.ingredients[index].name = text
            }
        } else if let index = content.steps.firstIndex(where: { $0.id == line.id }) {
            if isRemoving {
                content.steps.remove(at: index)
            } else if content.steps[index].text != text {
                content.steps[index].text = text
                content.steps[index].minutes = StepReader.minutes(in: text)
            }
        }
        dismiss()
    }
}

/// What was said, above the form. Tap a word to hear it from there.
private struct SpokenWords: View {
    var transcript: Transcript
    var url: URL?

    @Environment(Player.self) private var player
    @State private var isTyping = false

    var body: some View {
        ScrollView {
            Text(words).type(.body).tint(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(maxHeight: isTyping ? 88 : 220)
        .background(Color.fill, in: .rect(cornerRadius: 14))
        .padding(.horizontal, Space.margin)
        .padding(.bottom, 8)
        .background(Color.ground)
        .animation(.easeInOut(duration: 0.25), value: isTyping)
        .environment(
            \.openURL,
            OpenURLAction { link in
                guard let url, let start = link.host().flatMap(Int.init), transcript.words.indices.contains(start)
                else {
                    return .discarded
                }
                player.toggle(url, from: max(0, transcript.words[start].start - 0.3))
                return .handled
            }
        )
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isTyping = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isTyping = false
        }
    }

    private var words: AttributedString {
        guard url != nil else { return AttributedString(transcript.text) }
        var text = AttributedString()
        for (index, word) in transcript.words.enumerated() {
            var part = AttributedString(word.text)
            part.link = URL(string: "word://\(index)")
            text += part + AttributedString(" ")
        }
        return text
    }
}
