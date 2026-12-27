import ComalitoKit
import SwiftData
import SwiftUI

struct RecipesView: View {
    enum Order: String, CaseIterable {
        case opened, cooked, name

        var title: LocalizedStringKey {
            switch self {
            case .opened: "Last opened"
            case .cooked: "Most cooked"
            case .name: "Name"
            }
        }
    }

    enum Shelf: String { case all, ours, mine }

    @Environment(AppModel.self) private var model
    @AppStorage("recipeShelf") private var chosenShelf = Shelf.all
    @AppStorage("recipeOrder") private var order = Order.opened
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }, sort: \RecipeRecord.openedAt, order: .reverse)
    private var recipes: [RecipeRecord]
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]
    @Query private var households: [HouseholdRecord]
    @Query(sort: \MemoRecord.createdAt, order: .reverse) private var memos: [MemoRecord]
    @Namespace private var comals
    @State private var isTyping = false

    var body: some View {
        @Bindable var model = model
        let cooked = Dictionary(
            grouping: Served.all(meals, plates).filter { $0.recipeID != nil },
            by: { $0.recipeID }
        )
        NavigationStack(path: $model.recipePath) {
            Group {
                if recipes.isEmpty, openMemos.isEmpty {
                    FirstRunView(type: { isTyping = true })
                } else {
                    list(cooked)
                }
            }
            .talkBar()
            .background(Color.ground)
            .navigationTitle("Recipes")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { toolbar }
            .navigationDestination(for: RecipeRecord.self) { recipe in
                // A copy can take the place of the recipe it was made from.
                RecipeView(recipe: recipe).id(recipe.id)
                    .navigationTransition(.zoom(sourceID: recipe.id, in: comals))
            }
            .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
            .navigationDestination(for: Destination.self) { $0.screen }
        }
        .sheet(isPresented: $isTyping) { NavigationStack { RecipeEditor(recipe: nil) } }
    }

    private var openMemos: [MemoRecord] { memos.filter { $0.stage != .reviewed } }

    private var shelf: Shelf { households.isEmpty ? .all : chosenShelf }

    private func sorted(_ cooked: [UUID?: [Served]]) -> [RecipeRecord] {
        let recipes =
            switch shelf {
            case .all: recipes
            case .ours: recipes.filter(\.isAtHome)
            case .mine: recipes.filter { $0.isMine && !$0.isAtHome }
            }
        return switch order {
        case .opened: recipes
        case .cooked: recipes.sorted { (cooked[$0.id]?.count ?? 0) > (cooked[$1.id]?.count ?? 0) }
        case .name: recipes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func list(_ cooked: [UUID?: [Served]]) -> some View {
        let shown = sorted(cooked)
        return ScrollView {
            LazyVStack(spacing: 0) {
                if (model.session.sync?.state) == .signedOut { SignedOutNotice().padding(.bottom, 12) }
                if !households.isEmpty {
                    Picker("Show", selection: $chosenShelf) {
                        Text("All").tag(Shelf.all)
                        Text("Our cookbook").tag(Shelf.ours)
                        Text("Only mine").tag(Shelf.mine)
                    }
                    .pickerStyle(.segmented)
                    .padding(.bottom, 10)
                }
                if shelf != .ours { ForEach(openMemos) { MemoRow(memo: $0) } }
                if shown.isEmpty, shelf != .all { emptyShelf }
                ForEach(shown) { recipe in
                    NavigationLink(value: recipe) {
                        RecipeRow(recipe: recipe, meals: cooked[recipe.id] ?? [], transition: comals)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 24)
        }
        .scrollClipDisabled()
    }

    private var emptyShelf: some View {
        Message(
            title: shelf == .ours ? "Nothing in it yet" : "Nothing only yours",
            text: shelf == .ours
                ? "Put in the recipes everyone at home can cook and change."
                : "Every recipe of yours is in our cookbook. Take one out under Who can see this."
        ) {
            if shelf == .ours, recipes.contains(where: \.isMine) {
                Button("Choose recipes") { model.kitchen = .choose(then: .done) }.buttonStyle(.secondaryFill)
                    .padding(.top, 8)
            }
        }
        .padding(.top, 12)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if recipes.count > 1 {
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort", selection: $order) {
                        ForEach(Order.allCases, id: \.self) { Text($0.title) }
                    }
                }
            }
            Menu("Add", systemImage: "plus") {
                Button("From a link", systemImage: "link") { model.adding = .link }
                Button("From photos or video", systemImage: "photo") { model.adding = .photos }
                Button("Import memo", systemImage: "waveform") { model.adding = .memo }
                Button("Type", systemImage: "keyboard") { isTyping = true }
            }
            NavigationLink(value: Destination.profile) { Label("You", systemImage: "person") }
        }
    }
}

/// Screens reached from more than one place.
enum Destination: Hashable {
    case profile, settings, deletedRecipes, household
    case person(UUID)
    case mealsOf(UUID)
    /// What somebody else at home cooked.
    case plate(UUID)
    case post(UUID)
    /// The same, ready to answer.
    case replies(UUID)
    case following, followers

    @ViewBuilder var screen: some View {
        switch self {
        case .profile: OwnProfileView()
        case .settings: SettingsView()
        case .deletedRecipes: DeletedRecipesView()
        case .household: HouseholdView()
        case .person(let id): ProfileView(personID: id)
        case .mealsOf(let id): RecipeMealsView(recipeID: id)
        case .plate(let id): PlateView(id: id)
        case .post(let id): PostView(id: id)
        case .replies(let id): PostView(id: id, isReplying: true)
        case .following: FollowingView()
        case .followers: FollowersView()
        }
    }
}

struct RecipeRow: View {
    var recipe: RecipeRecord
    /// Everyone's, newest first.
    var meals: [Served]
    var transition: Namespace.ID?
    /// Replaces "from Mamá, cooked 7 times", to show what a search matched.
    var detail: String?

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let size: CGFloat = isLarge ? 72 : 108
        let hidden: CGFloat = isLarge ? 0 : 32
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dish: recipe.title).type(.dishName).lineLimit(isLarge ? nil : 2)
                Text(detail ?? summary).type(.supporting).foregroundStyle(Color.secondaryInk).lineLimit(
                    isLarge ? nil : 2
                )
            }
            .foregroundStyle(Color.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            comal(size: size, hidden: hidden)
        }
        .frame(minHeight: 98)
        .padding(.vertical, isLarge ? 10 : 0)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func comal(size: CGFloat, hidden: CGFloat) -> some View {
        let comal = Comal(meal: meals.first, title: recipe.title, diameter: size, hidden: hidden)
            .padding(1.5)
            .background(Color.ground, in: .circle)
        Group {
            if let transition { comal.matchedTransitionSource(id: recipe.id, in: transition) } else { comal }
        }
        // Taller than its row, so neighbours touch like pans on a rail.
        .padding(.vertical, hidden == 0 ? 6 : -6)
        .padding(.trailing, -(hidden + (hidden == 0 ? 0 : Space.margin)))
    }

    private var summary: String {
        if let news { return news }
        let cooked =
            meals.isEmpty ? String(localized: "not cooked yet") : String(localized: "cooked \(meals.count.times)")
        let from = recipe.from ?? model.library.name(of: recipe.ownerID)
        let text = from.map { String(localized: "from \($0), \(cooked)") } ?? cooked
        return from == nil ? text.prefix(1).localizedUppercase + text.dropFirst() : text
    }
}

extension RecipeRow {
    /// What somebody at home did with it since it was last opened.
    private var news: String? {
        if recipe.leftHomeAt != nil {
            return String(localized: "\(model.library.called(recipe.ownerID)) took it out of our cookbook")
        }
        if recipe.isNewAtHome { return String(localized: "New from \(model.library.called(recipe.ownerID))") }
        guard let news = model.library.news(of: recipe) else { return nil }
        return String(localized: "\(news.name) changed it \(news.date.asWhen)")
    }
}

extension Date {
    /// "today", "yesterday", "on Friday" or "on 3 May".
    var asWhen: String {
        let (today, day) = (Day(), Day(self))
        if day >= today { return String(localized: "today") }
        if day == today.adding(-1) { return String(localized: "yesterday") }
        let name = day > today.adding(-7) ? formatted(.dateTime.weekday(.wide)) : dayAndMonth
        return String(localized: "on \(name)")
    }
}

/// A recording that isn't a recipe yet. Sits at the top until it is.
private struct MemoRow: View {
    var memo: MemoRecord
    @Environment(AppModel.self) private var model

    private var work: MemoPipeline.Work? { model.session.memos.work[memo.id] }

    var body: some View {
        Button {
            model.talk = .memo(memo.id)
        } label: {
            HStack(spacing: 14) {
                Group {
                    if work != nil { SmallBurner() } else { Image(systemName: memo.icon).font(.title3) }
                }
                .frame(minWidth: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.button)
                    Group {
                        if let work { Text(work.status).monospacedDigit() } else { Text(detail) }
                    }
                    .type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                Spacer()
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.ink)
            .padding(14)
            .background(Color.fill, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(.vertical, 6)
    }

    private var title: String {
        // An imported recording has a name before its recipe does.
        let title = work?.draft?.content.title.nonEmptyTitle ?? memo.draft?.content.title.nonEmptyTitle
        if let title { return title }
        return memo.placeholder
    }

    private var detail: LocalizedStringKey {
        switch (memo.stage, memo.problem) {
        case (.drafted, _): "Ready to check"
        case (_, .cannotWrite), (_, .writingFailed): "Needs you to continue"
        case (_, .appleIntelligenceOff): "Needs Apple Intelligence"
        case (_, .waitingForWriter): "Waiting for Apple Intelligence"
        case (_, .nothingHeard): memo.nothingFound
        case (_, .needsPictures): "The video doesn’t say how"
        case (_, .cannotOpen): "The page didn’t open"
        case (_, .waitingForSpeechModel): "Waiting for the language download"
        default: "Not finished yet"
        }
    }
}

extension String {
    var nonEmptyTitle: String? { isEmpty ? nil : self }
}

private struct SignedOutNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        StatusBox(
            icon: "person.crop.circle.badge.exclamationmark",
            title: "You’re signed out",
            text: "Everything is still here. Sign in to keep it the same on your other devices."
        ) {
            Button("Sign in") { model.signIn = .init(reason: .friends) }
                .buttonStyle(.box)
                .padding(.top, 8)
        }
    }
}

/// The whole comal is the button.
private struct FirstRunView: View {
    var type: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Message(
                    title: "Talk through a dish you know by heart",
                    text:
                        "Or ask someone who does, and put the phone between you. English or Spanish. Comal writes the recipe."
                ) {}
                Button {
                    model.talk = .new
                } label: {
                    ZStack {
                        FlameRing(heat: .off, radius: 146, jets: 44).frame(width: 330, height: 330)
                        Iron(diameter: 292)
                        VStack(spacing: 12) {
                            Image(systemName: "microphone").font(.system(size: 34))
                            Text("Talk").type(.primaryButton)
                        }
                        .foregroundStyle(Color.onIron)
                    }
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
                Text("Or bring one in").type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 14)
                ViewThatFits(in: .horizontal) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            link; photos
                        }
                        HStack(spacing: 8) {
                            memo; typing
                        }
                    }
                    VStack(spacing: 8) {
                        link; photos; memo; typing
                    }
                }
                .buttonStyle(.secondaryFill)
                .padding(.top, 8)
            }
            .padding(.horizontal, Space.margin)
            .padding(.top, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var link: some View { Button("Link", systemImage: "link") { model.adding = .link } }
    private var photos: some View { Button("Photos", systemImage: "photo") { model.adding = .photos } }
    private var memo: some View { Button("Import memo", systemImage: "waveform") { model.adding = .memo } }
    private var typing: some View { Button("Type", systemImage: "keyboard", action: type) }
}

struct DeletedRecipesView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt != nil && $0.ownerID == nil }, sort: \RecipeRecord.title)
    private var recipes: [RecipeRecord]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if recipes.isEmpty {
                    Message(title: "Nothing here", text: "Recipes you delete stay here for 30 days.") {}
                }
                ForEach(recipes) { recipe in
                    FormRow(title: "\(recipe.title)") {
                        Button("Put back") { model.save { try model.library.restoreRecipe(recipe.id) } }.fontWeight(
                            .semibold
                        )
                    }
                }
            }
            .padding(Space.margin)
        }
        .background(Color.ground)
        .navigationTitle("Deleted recipes")
        .navigationBarTitleDisplayMode(.inline)
    }
}
