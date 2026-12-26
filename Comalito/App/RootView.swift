import ComalitoKit
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.section) {
            Tab("Recipes", systemImage: "book", value: .recipes) { RecipesView() }
            Tab("Meals", systemImage: "calendar", value: .meals) { MealsView() }
            Tab("Friends", systemImage: "person.2", value: .friends) { FriendsView() }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) { SearchView() }
        }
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

extension View {
    /// Talk, above the tabs. Belongs to the first screen of each tab, so it leaves with the tab bar.
    func talkBar() -> some View { safeAreaBar(edge: .bottom) { TalkBar() } }
}

/// One action on every tab: Talk. A running timer takes its place.
private struct TalkBar: View {
    @Environment(AppModel.self) private var model
    @Environment(CookTimers.self) private var timers
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }) private var recipes: [RecipeRecord]

    var body: some View {
        Group {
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
                    .padding(.horizontal, 20)
                    .frame(minHeight: 50)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            } else if !recipes.isEmpty {
                // On first run the whole comal is the Talk button.
                Button {
                    model.talk = .new
                } label: {
                    Label("Talk", systemImage: "microphone").frame(maxWidth: .infinity)
                }
                .buttonStyle(TalkButtonStyle())
            }
        }
        .padding(.horizontal, 21)
        .padding(.bottom, 8)
    }
}

private struct TalkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(.primaryButton).foregroundStyle(Color.onAction)
            .frame(minHeight: 50)
            .background(Color.action, in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
