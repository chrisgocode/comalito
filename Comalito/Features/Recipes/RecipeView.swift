import ComalitoKit
import SwiftData
import SwiftUI

struct RecipeView: View {
    var recipe: RecipeRecord

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]
    @Query private var households: [HouseholdRecord]
    @Query private var groceries: [GroceryRecord]
    @State private var servings: Int?
    @State private var changes: [DatedChange] = []
    @State private var sheet: Sheet?
    @State private var isDeleting = false
    /// A copy is about to take this screen's place.
    @State private var isCopying = false

    enum Sheet: Identifiable {
        case edit, visibility, meal, groceries, plan, questions, check(MemoRecord)

        var id: String {
            switch self {
            case .edit: "edit"
            case .visibility: "visibility"
            case .meal: "meal"
            case .groceries: "groceries"
            case .plan: "plan"
            case .questions: "questions"
            case .check: "check"
            }
        }
    }

    init(recipe: RecipeRecord) {
        self.recipe = recipe
        let id: UUID? = recipe.id
        _meals = Query(
            filter: #Predicate { $0.recipeID == id && $0.deletedAt == nil },
            sort: \MealRecord.cookedAt,
            order: .reverse,
            animation: .spring(duration: 0.4)
        )
        _groceries = Query(filter: #Predicate { $0.recipeID == id && $0.deletedAt == nil })
        let recipeID = recipe.id
        _plates = Query(filter: #Predicate { $0.recipeID == recipeID }, animation: .spring(duration: 0.4))
    }

    /// Everyone's at home, newest first.
    private var cooked: [Served] { Served.all(meals, plates) }

    var body: some View {
        let content = recipe.content
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(content)
                VStack(alignment: .leading, spacing: 14) {
                    if cooked.isEmpty {
                        Text("Not cooked yet").type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 4)
                    }
                    notices
                }
                RecipeBody(content: content, servings: $servings, changes: changes) { groceriesButton }
                    .padding(.top, 10)
                if !changes.isEmpty { changesSection }
            }
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 28)
        }
        .recipeTop(recipe.title, hasPlate: !cooked.isEmpty)
        .safeAreaBar(edge: .bottom) {
            Group {
                // Without steps there is nothing to walk through.
                if content.steps.isEmpty {
                    Button("Add a meal") { sheet = .meal }
                } else {
                    Button("Start cooking") { model.cooking = .init(recipeID: recipe.id, servings: servings) }
                }
            }
            .buttonStyle(.primary)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 4)
        }
        .background(Color.ground)
        .toolbar { toolbar }
        .toolbarVisibility(.hidden, for: .tabBar)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .edit: NavigationStack { RecipeEditor(recipe: recipe) }
            case .visibility: VisibilityView(recipe: recipe, meals: meals)
            case .meal: MealEditor(meal: nil, recipe: recipe)
            case .groceries: AddGroceriesSheet(recipe: recipe, servings: servings)
            case .plan: PlanDaySheet(title: recipe.title, servings: servings) { recipe }
            case .questions: QuestionsView(recipe: recipe, changes: changes)
            case .check(let memo): NavigationStack { DraftView(memo: memo) }
            }
        }
        .task(id: recipe.versionID) { changes = model.library.changes(in: recipe) }
        .task { try? model.library.markOpened(recipe.id) }
        .onDisappear { model.player.stop() }
        // Whoever it belongs to left, or this person did. There is a copy in its place.
        .onChange(of: recipe.deletedAt) { _, gone in
            if gone != nil, !recipe.isMine, !isCopying { dismiss() }
        }
    }

    @ViewBuilder private var groceriesButton: some View {
        Group {
            if groceries.contains(where: { !$0.isChecked }) {
                Button("On your groceries", systemImage: "checkmark") { model.section = .groceries }
            } else {
                Button("Add to groceries", systemImage: "cart") { sheet = .groceries }
            }
        }
        .buttonStyle(.secondaryFill)
        .padding(.top, 12)
    }

    // MARK: - Header

    @ViewBuilder private func header(_ content: RecipeContent) -> some View {
        let name = Text(dish: content.title)
            .type(.recipeName)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            .minimumScaleFactor(0.7)
            .foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
        let cooked = cooked
        if cooked.isEmpty || typeSize.isAccessibilitySize {
            name.padding(.top, 8)
            if !cooked.isEmpty { cookedLink(cooked).padding(.vertical, 6) }
        } else {
            ZStack(alignment: .bottomLeading) {
                ComalPile(meals: cooked, recipeID: recipe.id)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, -(30 + Space.margin))
                cookedLink(cooked).frame(maxWidth: 120, alignment: .leading).padding(.bottom, 10)
            }
            // The pile rises behind the glass buttons.
            .padding(.top, -30)
            name.padding(.top, 8)
        }
        if let memo, memo.hasSound {
            HearButton(text: hearText, time: memo.duration, url: model.library.memoURL(memo.id))
                .padding(.top, 14).padding(.bottom, 8)
        } else if let source = recipe.forkedName {
            origin("Yours, from \(source)")
        } else if let from = content.from {
            origin(recipe.isAtHome ? "from \(from), in our cookbook" : "from \(from)")
        } else if recipe.isAtHome {
            origin(recipe.isMine ? "In our cookbook" : "\(model.library.called(recipe.ownerID)) put it in our cookbook")
        } else {
            // The tails of the name's letters hang below it.
            Spacer().frame(height: 14)
        }
        if let page = content.link.flatMap(URL.init(string:)), let site = RecipeSource.site(of: page) {
            Link(destination: page) {
                Label("Saved from \(site)", systemImage: "link").type(.supporting)
                    .frame(minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(Color.ink)
            // The recipe came from the cook's own site, and this led there. Known only on this iPhone.
            if let start = memo?.source?.url, start != page, let place = RecipeSource.site(of: start), place != site {
                Link(destination: start) {
                    Label("Found on \(place)", systemImage: "play.rectangle").type(.supporting)
                        .frame(minHeight: 44).contentShape(.rect)
                }
                .foregroundStyle(Color.ink)
            }
        }
    }

    private func origin(_ text: LocalizedStringKey) -> some View {
        Text(text).type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 12).padding(.bottom, 6)
    }

    private var memo: MemoRecord? { recipe.memoID.flatMap { model.library.memo($0) } }

    private var hearText: String {
        recipe.from.map { String(localized: "Hear \($0) tell it,") } ?? String(localized: "Hear the recording,")
    }

    /// "Cooked 9 times by three of you"
    private func cookedText(_ cooked: [Served]) -> String {
        let cooks = Set(cooked.map(\.cookID))
        guard cooks.count > 1 else {
            guard let only = cooks.first ?? nil else { return String(localized: "Cooked \(cooked.count.times)") }
            return String(localized: "Cooked \(cooked.count.times) by \(model.library.called(only))")
        }
        let number = NumberFormatter.localizedString(from: cooks.count as NSNumber, number: .spellOut)
        return String(localized: "Cooked \(cooked.count.times) by \(number) of you")
    }

    private func cookedLink(_ cooked: [Served]) -> some View {
        NavigationLink(value: Destination.mealsOf(recipe.id)) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(cookedText(cooked)).type(.button).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 44)
        }
    }

    // MARK: - Notices

    @ViewBuilder private var notices: some View {
        if recipe.isReadOnly {
            StatusBox(
                icon: "arrow.down.circle",
                title: "Update Comal to edit this",
                text: "It was saved by a newer Comal."
            )
        }
        if recipe.leftHomeAt != nil {
            StatusBox(
                icon: "book",
                title: "\(model.library.called(recipe.ownerID)) took this out of our cookbook",
                text: "Keep a copy if you want to go on cooking it. This one goes after 30 days."
            ) {
                Button("Keep a copy", action: keepCopy).buttonStyle(.box).padding(.top, 8)
            }
        }
        if !recipe.questions.isEmpty {
            StatusBox(
                icon: "arrow.triangle.merge",
                title: "Two of you changed the same line",
                text: "The one that was saved first is here. Look at both."
            ) {
                Button("Look") { sheet = .questions }.buttonStyle(.box).padding(.top, 8)
            }
        }
        if let id = recipe.conflictVersionID, let mine = model.library.version(id) {
            StatusBox(
                icon: "arrow.triangle.branch",
                title: "Changed on two devices",
                text: "This is the one that was saved first. The other is kept."
            ) {
                let layout =
                    typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Button("Use the other") {
                        model.save { try model.library.saveRecipe(recipe.id, mine.content, reason: mine.reason) }
                    }
                    Button("Keep this") { model.save { try model.library.dismissConflict(recipe.id) } }
                }
                .buttonStyle(.box)
                .padding(.top, 8)
            }
        }
        if let memo, let count = memo.draft?.flags.count, count > 0 {
            StatusBox(
                icon: "text.badge.checkmark",
                title: "\(count.lines) to check",
                text: memo.isRecording ? "From the recording." : "From what you saved."
            ) {
                Button("Check") { sheet = .check(memo) }.buttonStyle(.box).padding(.top, 8)
            }
        }
        if recipe.isMine { PublicationBox(recipe: recipe, edit: { sheet = .edit }, publish: { sheet = .visibility }) }
    }

    private var changesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(recipe.forkedName == nil ? "Changes" : "What you changed").padding(.top, 28)
            ForEach(changes) { change in
                ChangeRow(
                    name: change.change.name,
                    old: change.change.old,
                    new: change.change.new,
                    isStep: change.change.isStep,
                    detail: change.summary
                )
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if case .isPublic = recipe.publication {
                ShareLink(item: PublicRecipe.link(recipe.id, from: model.session.api.baseURL))
            } else if let page = recipe.content.link.flatMap(URL.init(string:)) {
                ShareLink(item: page)
            } else {
                ShareLink(item: recipe.content.plainText(title: recipe.title))
            }
            Menu("More", systemImage: "ellipsis") {
                Button("Edit", systemImage: "pencil") { sheet = .edit }
                    .disabled(recipe.isReadOnly || recipe.leftHomeAt != nil)
                Button("Plan it", systemImage: "calendar") { sheet = .plan }
                if !recipe.content.ingredients.isEmpty {
                    Button("Add to groceries", systemImage: "cart") { sheet = .groceries }
                }
                Button("Add a meal", systemImage: "plus") { sheet = .meal }
                if recipe.isMine {
                    Button("Who can see this", systemImage: "eye") { sheet = .visibility }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) { isDeleting = true }
                } else {
                    // For cooking it another way without changing everyone's.
                    Button("Make it mine", systemImage: "square.and.arrow.down", action: keepCopy)
                }
            }
            .confirmationDialog("Delete \(recipe.title)?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete recipe", role: .destructive) {
                    guard model.save({ try model.library.deleteRecipe(recipe.id) }) else { return }
                    model.timers.stopAll { $0 == recipe.id }
                    dismiss()
                }
            } message: {
                if recipe.isAtHome, let others = model.library.othersNames {
                    Text("\(others) can keep a copy. You can put it back for 30 days, and the meals you cooked stay.")
                } else {
                    Text("You can put it back for 30 days. The meals you cooked stay.")
                }
            }
        }
    }

    private func keepCopy() {
        var copy: UUID?
        isCopying = true
        guard model.save({ copy = try model.library.keepCopy(of: recipe.id) }) else { return isCopying = false }
        guard let record = copy.flatMap({ model.library.recipe($0) }) else { return }
        // The list underneath is the same in every tab, so the copy opens where recipes are.
        // Going back and replacing the path at once would leave an empty screen.
        if model.section != .recipes {
            dismiss()
            model.section = .recipes
        }
        model.recipePath = NavigationPath([record])
    }
}

extension View {
    /// The top of a recipe: the name moves into the bar once it has scrolled away, and a plate under the bar never
    /// hides the clock or the battery.
    func recipeTop(_ title: String, hasPlate: Bool) -> some View {
        modifier(RecipeTop(title: title, hasPlate: hasPlate))
    }
}

private struct RecipeTop: ViewModifier {
    var title: String
    var hasPlate: Bool

    private enum Place { case top, underBar, pastName }

    @State private var place = Place.top

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Place.self) {
                let offset = $0.contentOffset.y + $0.contentInsets.top
                return offset > (hasPlate ? 210 : 60) ? .pastName : offset > 8 ? .underBar : .top
            } action: {
                place = $1
            }
            // The iron under the bar would tint its fade a muddy grey, so there is no fade until the pile is past.
            .scrollEdgeEffectHidden(place != .pastName && hasPlate, for: .top)
            .overlay(alignment: .top) {
                if hasPlate {
                    statusStrip.opacity(place == .top ? 0 : 1).animation(.easeInOut(duration: 0.2), value: place)
                }
            }
            .navigationTitle(place == .pastName ? title : "")
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Plain ground behind the clock and battery, fading out before the buttons.
    private var statusStrip: some View {
        GeometryReader { area in
            LinearGradient(
                stops: [.init(color: .ground, location: 0.7), .init(color: .ground.opacity(0), location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
            // What is left without the 54 of the buttons.
            .frame(height: max(0, area.safeAreaInsets.top - 54) + 12)
            .offset(y: -area.safeAreaInsets.top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Servings, ingredients, steps and notes. Shared by your recipes and other people's.
struct RecipeBody<Shopping: View>: View {
    var content: RecipeContent
    @Binding var servings: Int?
    var changes: [DatedChange] = []
    /// Below the ingredients.
    @ViewBuilder var shopping: Shopping

    var body: some View {
        let factor = Double(servings ?? content.servings ?? 1) / Double(content.servings ?? 1)
        VStack(alignment: .leading, spacing: 0) {
            if let original = content.servings {
                ServingsStepper(servings: Binding(get: { servings ?? original }, set: { servings = $0 }))
                    .padding(.bottom, 8)
            }
            ForEach(content.ingredients) { line in
                // Marks compare written amounts, so they are left out while the amounts are scaled.
                let change = factor == 1 ? changes.first { $0.change.id == line.id && $0.change.new != nil } : nil
                AmountRow(
                    amount: Amount.display(line.amount, scaledBy: factor),
                    name: line.name,
                    note: change?.note,
                    isChanged: change?.change.old != nil,
                    hasColumn: content.ingredients.contains { !$0.amount.isEmpty }
                )
            }
            if !content.ingredients.isEmpty { shopping }
            if !content.steps.isEmpty {
                SectionTitle("Steps").padding(.top, 24).padding(.bottom, 10)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(content.steps.enumerated()), id: \.element.id) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1)").type(.amount).frame(minWidth: 26, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.text).type(.body)
                                if let minutes = step.minutes {
                                    Text(minutes.durationText).type(.supporting).foregroundStyle(Color.secondaryInk)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !content.notes.isEmpty {
                SectionTitle("Notes").padding(.top, 28).padding(.bottom, 8)
                Text(linked: content.notes).type(.body)
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ServingsStepper: View {
    @Binding var servings: Int

    var body: some View {
        HStack {
            Text("Serves \(servings)").type(.button).contentTransition(.numericText())
            Spacer()
            HStack(spacing: 0) {
                button("minus") { servings -= 1 }.disabled(servings <= 1)
                button("plus") { servings += 1 }.disabled(servings >= 99)
            }
            .background(Color.fill, in: .capsule)
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Serves \(servings)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: servings = min(99, servings + 1)
            case .decrement: servings = max(1, servings - 1)
            @unknown default: break
            }
        }
    }

    private func button(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 50, height: 44).contentShape(.rect) }
    }
}

extension DatedChange {
    /// "Mamá said more, 3 May", or "Beto changed it, 3 May. Never enough" when several people change it.
    var summary: String {
        let day = date.formatted(.dateTime.day().month(.wide))
        guard let author else { return reason.map { "\($0), \(day)" } ?? day }
        let who =
            switch author {
            case .me: String(localized: "You changed it, \(day)")
            case .person(let name): String(localized: "\(name) changed it, \(day)")
            case .someoneWhoLeft: String(localized: "Someone who left changed it, \(day)")
            }
        return reason.map { "\(who). \($0)" } ?? who
    }

    /// "Was 4. Mamá said more, 3 May"
    var note: String? {
        guard let old = change.old else { return nil }
        return String(localized: "Was \(old). \(summary)")
    }
}

extension Int {
    /// "once" or "7 times".
    var times: String { self == 1 ? String(localized: "once") : String(localized: "\(self) times") }

    /// "1 line" or "2 lines".
    var lines: String { self == 1 ? String(localized: "1 line") : String(localized: "\(self) lines") }

    /// Minutes as "20 min" or "1 hr, 30 min".
    var durationText: String {
        Duration.seconds(self * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension RecipeContent {
    /// For sharing a recipe that isn't public: just the words.
    func plainText(title: String) -> String {
        let lines = ingredients.map {
            [Amount.display($0.amount), $0.name].filter { !$0.isEmpty }.joined(separator: " ")
        }
        let numbered = steps.enumerated().map { "\($0 + 1). \($1.text)" }
        return ([title, ""] + lines + [""] + numbered + (notes.isEmpty ? [] : ["", notes])).joined(separator: "\n")
    }
}
