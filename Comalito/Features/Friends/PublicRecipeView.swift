import ComalitoKit
import SwiftData
import SwiftUI

/// Someone else's recipe: their one published plate, and no comal, because it isn't yours.
struct PublicRecipeView: View {
    var recipe: PublicRecipe

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var copies: [RecipeRecord]
    @State private var servings: Int?
    @State private var follows: Bool
    @State private var isReporting = false
    @State private var isBlocking = false

    init(recipe: PublicRecipe) {
        self.recipe = recipe
        let id: UUID? = recipe.recipeId
        _copies = Query(filter: #Predicate { $0.forkedRecipeID == id && $0.deletedAt == nil })
        _follows = State(initialValue: recipe.author.following ?? false)
    }

    private var author: Person { recipe.author }
    private var isMine: Bool { author.id == model.session.account?.userID }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if recipe.photoId != nil, !typeSize.isAccessibilitySize {
                    ZStack(alignment: .bottomLeading) {
                        PublicPlate(recipe: recipe, diameter: 240)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, -(30 + Space.margin))
                        authorLink.frame(maxWidth: 120, alignment: .leading).padding(.bottom, 10)
                    }
                    .padding(.top, -30)
                } else {
                    authorLink
                }
                Text(dish: recipe.content.title)
                    .type(.recipeName)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 8)
                if let from = recipe.content.from {
                    Text("from \(from)").type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 12)
                }
                RecipeBody(content: recipe.content, servings: $servings) {}.padding(.top, 14)
                changes
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 28)
        }
        .recipeTop(recipe.content.title, hasPlate: recipe.photoId != nil && !typeSize.isAccessibilitySize)
        .background(Color.ground)
        .toolbarVisibility(.hidden, for: .tabBar)
        .safeAreaBar(edge: .bottom) { action.padding(.horizontal, Space.margin).padding(.bottom, 4) }
        .toolbar { toolbar }
        .sheet(isPresented: $isReporting) {
            ReportView(person: author.id, name: author.name, about: .recipe(recipe.recipeId))
        }
    }

    private var authorLink: some View {
        NavigationLink(value: Destination.person(author.id)) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(author.name).type(.button).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 44)
        }
    }

    @ViewBuilder private var action: some View {
        if let mine = copies.first {
            NavigationLink(value: mine) { Text("Open yours") }.buttonStyle(.primary)
        } else if !isMine {
            Button("Make it mine") { model.makeItMine(recipe) }.buttonStyle(.primary)
        }
    }

    @ViewBuilder private var changes: some View {
        let fromOriginal = recipe.changesFromOriginal
        if !fromOriginal.isEmpty, let source = recipe.forkedFrom {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Changed from \(source.name)’s recipe").padding(.top, 28)
                ForEach(fromOriginal) { ChangeRow(name: $0.name, old: $0.old, new: $0.new, isStep: $0.isStep) }
            }
        } else if !recipe.changes.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Changes").padding(.top, 28)
                ForEach(recipe.changes, id: \.self) { change in
                    let day = change.date.formatted(.dateTime.day().month(.wide))
                    ChangeRow(
                        name: change.name,
                        old: change.old,
                        new: change.new,
                        detail: change.reason.map { "\($0), \(day)" } ?? day
                    )
                }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            ShareLink(item: recipe.link(from: model.session.api.baseURL))
            if !isMine {
                Menu("More", systemImage: "ellipsis") {
                    if follows {
                        Button("Unfollow \(author.name)", systemImage: "minus") { follow(false) }
                    } else {
                        Button("Follow \(author.name)", systemImage: "plus") { follow(true) }
                    }
                    Divider()
                    Button("Report this recipe", systemImage: "flag", role: .destructive) {
                        model.signedIn(for: .friends) { isReporting = true }
                    }
                    Button("Block \(author.name)", systemImage: "nosign", role: .destructive) {
                        model.signedIn(for: .friends) { isBlocking = true }
                    }
                }
                .confirmationDialog("Block \(author.name)?", isPresented: $isBlocking, titleVisibility: .visible) {
                    Button("Block", role: .destructive, action: block)
                } message: {
                    Text("You won’t see each other’s meals, recipes or replies. Recipes you already made yours stay.")
                }
            }
        }
    }

    private func follow(_ new: Bool) { model.follow(author, new) { follows = new } }

    private func block() {
        Task { if await model.block(author.id) { dismiss() } }
    }
}

/// A recipe opened from a link, which may be gone.
struct LinkedRecipeView: View {
    var id: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recipe: PublicRecipe?
    @State private var problem: Problem?

    private enum Problem { case gone, offline }

    var body: some View {
        Group {
            if let recipe {
                PublicRecipeView(recipe: recipe)
            } else if problem == .gone {
                Message(title: "This recipe isn’t public", text: "The person who made it may have taken it back.") {}
                    .padding(Space.margin).frame(maxHeight: .infinity, alignment: .top)
            } else if problem == .offline {
                Message(title: "Couldn’t open the recipe", text: "Check your connection.") {
                    Button("Try again") { Task { await load() } }.buttonStyle(.primary).padding(.top, 8)
                }
                .padding(Space.margin).frame(maxHeight: .infinity, alignment: .top)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.ground)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        .navigationDestination(for: Destination.self) { $0.screen }
        .navigationDestination(for: RecipeRecord.self) { RecipeView(recipe: $0) }
        .navigationDestination(for: PublicRecipe.self) { PublicRecipeView(recipe: $0) }
        .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
        .task { await load() }
    }

    private func load() async {
        problem = nil
        do {
            recipe = try await model.session.api.recipe(id)
        } catch let error as ServerError where error.status == 404 {
            problem = .gone
        } catch {
            problem = .offline
        }
    }
}

struct ReportView: View {
    enum Subject: Hashable {
        case person
        case recipe(UUID)
        case meal(UUID)
        case reply(UUID, post: UUID)
    }

    var person: UUID
    var name: String
    var about: Subject

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReportReason?
    @State private var isSent = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if isSent {
                        Message(
                            title: "Thank you",
                            text:
                                "Someone will look at it. You can also block \(name), so you don’t see each other."
                        ) {}
                    } else {
                        Text("What’s wrong with it? \(name) won’t be told who reported it.")
                            .type(.body).foregroundStyle(Color.ink).padding(.bottom, 10)
                        ForEach(reasons, id: \.self) { option in
                            ChoiceRow(title: option.title, isChosen: reason == option) { reason = option }
                        }
                    }
                }
                .padding(Space.margin)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) {
                Group {
                    if isSent {
                        Button("Done") { dismiss() }
                    } else {
                        Button("Send report", action: send).disabled(reason == nil)
                    }
                }
                .buttonStyle(.primary).padding(.horizontal, Space.margin)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
    }

    private var title: LocalizedStringKey {
        switch about {
        case .person: "Report \(name)"
        case .recipe: "Report this recipe"
        case .meal: "Report this meal"
        case .reply: "Report this reply"
        }
    }

    /// Only a recipe is supposed to be one, or can be cooked from.
    private var reasons: [ReportReason] {
        switch about {
        case .recipe, .person: ReportReason.allCases
        case .meal, .reply: ReportReason.allCases.filter { $0 != .notARecipe && $0 != .dangerous }
        }
    }

    private func send() {
        guard let reason else { return }
        Task {
            do {
                let api = model.session.api
                switch about {
                case .person: try await api.report(person: person, reason: reason)
                case .recipe(let id): try await api.report(person: person, recipe: id, reason: reason)
                case .meal(let id): try await api.report(person: person, post: id, reason: reason)
                case .reply(let id, let post):
                    try await api.report(person: person, post: post, reply: id, reason: reason)
                }
                isSent = true
            } catch {
                model.problem = "The report couldn’t be sent. Check your connection and try again."
            }
        }
    }
}

extension ReportReason {
    var title: LocalizedStringKey {
        switch self {
        case .notARecipe: "It isn’t a recipe"
        case .copied: "It was copied from someone else"
        case .privateDetails: "It shows someone’s private details"
        case .hatefulOrSexual: "It’s hateful or sexual"
        case .dangerous: "Following it could hurt someone"
        case .other: "Something else"
        }
    }
}
