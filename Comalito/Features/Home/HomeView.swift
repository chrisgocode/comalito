import ComalitoKit
import SwiftData
import SwiftUI

/// The first screen: what is for dinner tonight, then what people cooked and shared.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Day()
    @State private var isAdding = false
    @State private var isFinding = false
    @State private var width: CGFloat = 370
    /// Reading on, so Talk makes room.
    @State private var isReading = false
    @State private var isAtTop = true

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.homePath) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Tonight(today: today)
                    page
                }
                .foregroundStyle(Color.ink)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .onScrollGeometryChange(for: Int.self) { scroll in
                // In steps, so a slow finger counts too. The bounce at either end doesn't.
                let end = scroll.contentSize.height + scroll.contentInsets.bottom - scroll.containerSize.height
                let place = min(scroll.contentOffset.y, end) + scroll.contentInsets.top
                return max(0, Int(place / 16))
            } action: { old, new in
                isAtTop = new < 6
                isReading = new >= 6 && new > old
            }
            .modifier(CalmEdges())
            .talkBar(isSmall: isReading, isAlways: true)
            .background(Color.ground)
            .refreshable { await model.feed?.refresh() }
            .navigationTitle("Home")
            .toolbarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                // The bar's fixed colours would take the wide face from the usual large title.
                ToolbarItem(placement: .topBarLeading) {
                    Text("Home").type(.screenTitle).foregroundStyle(Color.ink).fixedSize()
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add a meal", systemImage: "camera") { isAdding = true }
                    NavigationLink(value: Destination.profile) { Label("You", systemImage: "person") }
                }
            }
            .navigationDestination(for: Destination.self) { $0.screen }
            .navigationDestination(for: RecipeRecord.self) { RecipeView(recipe: $0) }
            .navigationDestination(for: PublicRecipe.self) { PublicRecipeView(recipe: $0) }
            .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
        }
        .sheet(isPresented: $isAdding) { MealEditor(meal: nil, recipe: nil) }
        .sheet(
            isPresented: $isFinding,
            onDismiss: { Task { await model.feed?.refresh() } },
            content: { FindPeopleView() }
        )
        // A new meal is on its way, or somebody at home did something. Never while somebody reads further down.
        .onChange(of: model.session.sync?.lastSynced) { model.feed?.isStale = true }
        .task(id: Reload(isHere: isHere, isStale: model.feed?.isStale == true)) {
            guard isHere else { return }
            model.feed?.showSaved()
            await model.feed?.refreshIfOld()
        }
        .onChange(of: scenePhase) { if scenePhase == .active { today = Day() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Day()
        }
    }

    private struct Reload: Hashable {
        var isHere: Bool
        var isStale: Bool
    }

    private var isHere: Bool { model.section == .home && isAtTop && scenePhase == .active }

    @ViewBuilder private var page: some View {
        if let feed = model.feed {
            let posts = feed.posts
            if feed.isOffline, feed.isLoaded { offline.padding(Space.margin) }
            ForEach(posts) { post in
                VStack(spacing: 0) {
                    Band()
                    PostRow(post: post, diameter: min(330, width - 2 * Space.margin))
                }
                .onAppear { if post.id == posts.suffix(3).first?.id { Task { await feed.loadMore() } } }
            }
            if !feed.isLoaded, feed.isOffline {
                Band()
                offline.padding(Space.margin)
            } else if !feed.isLoaded {
                Band()
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            } else if posts.isEmpty {
                Band()
                nobody
            } else if feed.isAtEnd {
                Band()
                end
            } else if !feed.isOffline {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        } else {
            Band()
            signedOut
        }
    }

    // MARK: - Messages

    private var end: some View {
        VStack(spacing: 4) {
            Text("You’re caught up").type(.section).accessibilityAddTraits(.isHeader)
            Text("That’s everything so far.").type(.reading).foregroundStyle(Color.secondaryInk)
            Button("Follow someone") { isFinding = true }.buttonStyle(.secondaryFill).padding(.top, 14)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.margin)
        .padding(.vertical, 32)
    }

    private var signedOut: some View {
        Message(
            title: "See what your people are cooking",
            text:
                "The meals they share and the recipes they make public show up here. You need an account for this part only."
        ) {
            Button("Sign in") { model.signedIn(for: .friends) {} }.buttonStyle(.primary).padding(.top, 8)
        }
        .padding(Space.margin)
    }

    private var nobody: some View {
        Message(
            title: "See what your people are cooking",
            text: "Follow people you know. The meals they share and the recipes they make public show up here."
        ) {
            VStack(spacing: 10) {
                Button("Follow someone") { isFinding = true }.buttonStyle(.primary)
                if model.library.household == nil {
                    Button("Share your kitchen", action: model.shareKitchen).buttonStyle(.secondaryFill)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
        .padding(Space.margin)
    }

    private var offline: some View {
        StatusBox(
            icon: "wifi.slash",
            title: "Couldn’t look for anything new",
            text: "Check your connection."
        ) {
            Button("Try again") { Task { await model.feed?.refresh() } }.buttonStyle(.box).padding(.top, 8)
        }
    }
}

/// Photos pass under the bars all the time. The system's haze and the title turn with each one, so both are fixed here.
private struct CalmEdges: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(for: .all)
            .overlay {
                GeometryReader { area in
                    VStack(spacing: 0) {
                        Color.ground.frame(height: area.safeAreaInsets.top)
                        Spacer(minLength: 0)
                        LinearGradient(
                            stops: [
                                .init(color: .ground.opacity(0), location: 0),
                                .init(color: .ground.opacity(0.9), location: 0.5),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: area.safeAreaInsets.bottom)
                    }
                    .ignoresSafeArea()
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .toolbarColorScheme(colorScheme, for: .navigationBar)
    }
}

// MARK: - Tonight

/// Today's planned dinner until somebody has cooked it.
private struct Tonight: View {
    @Environment(AppModel.self) private var model
    @Query private var plans: [PlanRecord]
    @Query private var meals: [MealRecord]

    init(today: Day) {
        let day = today.text
        _plans = Query(
            filter: #Predicate { $0.deletedAt == nil && $0.dayText == day && $0.cookedByID == nil },
            sort: \PlanRecord.title
        )
        let start = today.date
        _meals = Query(filter: #Predicate { $0.deletedAt == nil && $0.cookedAt >= start })
    }

    var body: some View {
        let waiting = plans.filter { plan in
            !meals.contains { plan.recipeID == nil ? $0.title == plan.title : $0.recipeID == plan.recipeID }
        }
        if let first = waiting.first {
            let recipe = waiting.count == 1 ? first.recipeID.flatMap { model.library.recipe($0) } : nil
            Group {
                if let recipe, recipe.deletedAt == nil {
                    NavigationLink(value: recipe) { label(waiting, recipe) }
                } else {
                    Button {
                        model.mealsPage = .week
                        model.section = .meals
                    } label: {
                        label(waiting, nil)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.margin)
            .padding(.top, 6)
            .padding(.bottom, 18)
        }
    }

    private func label(_ plans: [PlanRecord], _ recipe: RecipeRecord?) -> some View {
        HStack(spacing: 14) {
            LatestComal(recipeID: plans[0].recipeID, title: plans[0].title)
            VStack(alignment: .leading, spacing: 0) {
                Text(who(plans)).type(.supporting).foregroundStyle(Color.secondaryInk)
                Text((recipe.map { [$0.title] } ?? plans.map(\.title)).formatted(.list(type: .and))).type(.button)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func who(_ plans: [PlanRecord]) -> String {
        guard plans.count == 1, let cook = plans[0].cookID else { return String(localized: "Tonight") }
        if cook == model.library.me { return String(localized: "Tonight, you cook") }
        return model.library.name(of: cook).map { String(localized: "Tonight, \($0) cooks") }
            ?? String(localized: "Tonight")
    }
}

/// A recipe's comal with its newest plate, from anybody at home.
private struct LatestComal: View {
    var title: String
    @Query private var meals: [MealRecord]
    @Query private var plates: [PlateRecord]

    init(recipeID: UUID?, title: String) {
        self.title = title
        // Never the ID of a recipe, so nothing is found.
        let id = recipeID ?? UUID(uuid: UUID_NULL)
        let mealID: UUID? = id
        var meals = FetchDescriptor<MealRecord>(
            predicate: #Predicate { $0.recipeID == mealID && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.cookedAt, order: .reverse)]
        )
        meals.fetchLimit = 1
        _meals = Query(meals)
        _plates = Query(filter: #Predicate { $0.recipeID == id })
    }

    var body: some View { Comal(meal: Served.all(meals, plates).first, title: title, diameter: 56) }
}
