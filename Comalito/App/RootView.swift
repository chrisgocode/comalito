import ComalitoKit
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(CookTimers.self) private var timers
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }) private var recipes: [RecipeRecord]

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.section) {
            Tab("Recipes", systemImage: "book", value: .recipes) { RecipesView() }
            Tab("Meals", systemImage: "calendar", value: .meals) { MealsView() }
            Tab("Friends", systemImage: "person.2", value: .friends) { FriendsView() }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) { SearchView() }
        }
        // On first run the whole comal is the Talk button.
        .modifier(Accessory(isShown: !recipes.isEmpty || timers.next != nil))
        .tint(Color.ink)
        .fullScreenCover(item: $model.talk) { talk in TalkFlow(start: talk) }
        .fullScreenCover(item: $model.cooking) { CookView(cooking: $0) }
        .sheet(isPresented: $model.isImporting) { ImportMemoView() }
        .sheet(item: $model.linkedRecipe) { link in
            NavigationStack { LinkedRecipeView(id: link.id) }.presentsMessages()
        }
        .presentsMessages(isRoot: true)
        .onOpenURL { model.open($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { model.open(url) }
        }
        .task {
            await model.library.recoverRecordings()
            model.session.resume()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.session.sync?.schedule() }
        }
    }
}

private struct Accessory: ViewModifier {
    var isShown: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isShown) { BottomAccessory() }
        } else if isShown {
            // iOS 26.0 can't hide it in place, so the tabs are built again once, after the first recipe.
            content.tabViewBottomAccessory { BottomAccessory() }
        } else {
            content
        }
    }
}

/// One action on every tab: Talk. A running timer takes its place.
private struct BottomAccessory: View {
    @Environment(AppModel.self) private var model
    @Environment(CookTimers.self) private var timers

    var body: some View {
        if let timer = timers.next {
            Button {
                model.cooking = .init(recipeID: timer.recipeID, step: timer.step)
            } label: {
                HStack {
                    Text("\(timer.title), step \(timer.step + 1)").type(.supporting).lineLimit(1)
                    Spacer()
                    TimerText(timer: timer).type(.amount).foregroundStyle(Color.live)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 18)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                model.talk = .new
            } label: {
                Label("Talk", systemImage: "microphone")
                    .type(.button)
                    .foregroundStyle(Color.onAction)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.action, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .padding(4)
        }
    }
}
