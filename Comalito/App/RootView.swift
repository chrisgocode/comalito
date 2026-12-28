import ComalitoKit
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.section) {
            Tab("Home", systemImage: "house", value: .home) { HomeView() }
            Tab("Recipes", systemImage: "book", value: .recipes) { RecipesView() }
            Tab("Meals", systemImage: "calendar", value: .meals) { MealsView() }
            Tab("Groceries", systemImage: "cart", value: .groceries) { GroceriesView() }
            Tab("Search", systemImage: "magnifyingglass", value: .search, role: .search) { SearchView() }
        }
        .tint(Color.ink)
        .fullScreenCover(item: $model.talk) { talk in TalkFlow(start: talk) }
        .fullScreenCover(item: $model.cooking) { CookView(cooking: $0) }
        .sheet(item: $model.adding) { way in
            switch way {
            case .link: LinkView()
            case .photos: PhotosView()
            case .memo: ImportMemoView()
            }
        }
        .sheet(item: $model.linkedRecipe) { link in
            NavigationStack { LinkedRecipeView(id: link.id) }.presentsMessages()
        }
        .sheet(item: $model.kitchen) { KitchenSheet(step: $0) }
        .alert(
            "You’re no longer in \(model.session.sync?.removedFrom ?? "")",
            isPresented: Binding(
                get: { model.session.sync?.removedFrom != nil },
                set: { if !$0 { model.session.sync?.removedFrom = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text("You have your own copy of every recipe, the week and the groceries.")
        }
        .presentsMessages(isRoot: true)
        .onOpenURL { model.open($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { model.open(url) }
        }
        .task {
            await model.library.recoverRecordings()
            model.session.resume()
            await model.takeInbox()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.session.sync?.schedule()
                model.session.memos.resumePaused()
                model.work.becameActive()
                Task { await model.takeInbox() }
                // The recording on screen finished while the app was closed.
                if let memo = model.openMemo { Notices.clear(memo) }
            case .background: model.work.enterBackground()
            default: break
            }
        }
    }
}

extension View {
    /// Talk, above the tabs. Belongs to the first screen of each tab, so it leaves with the tab bar.
    /// Small while somebody reads on. `isAlways` is for a screen that isn't itself the way to start.
    func talkBar(isSmall: Bool = false, isAlways: Bool = false) -> some View {
        modifier(WithTalkBar(isSmall: isSmall, isAlways: isAlways))
    }
}

private struct WithTalkBar: ViewModifier {
    var isSmall: Bool
    var isAlways: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.safeAreaBar(edge: .bottom) {
            TalkBar(isSmall: isSmall, isAlways: isAlways, colorScheme: colorScheme)
        }
    }
}

/// One action on every tab: Talk. A running timer takes its place, a paused one waits above it.
private struct TalkBar: View {
    var isSmall: Bool
    var isAlways: Bool
    /// The screen's. A bar takes on that of the photo passing under it, and Talk would blink between black and white.
    var colorScheme: ColorScheme

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(CookTimers.self) private var timers
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }) private var recipes: [RecipeRecord]

    var body: some View {
        VStack(spacing: 8) {
            RunningTimer()
            if timers.next == nil, isAlways || !recipes.isEmpty {
                // On first run the whole comal is the Talk button.
                Button {
                    model.talk = .new
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "microphone")
                        if !isSmall { Text("Talk") }
                    }
                    .frame(minWidth: 50, maxWidth: isSmall ? 50 : .infinity)
                }
                .buttonStyle(TalkButtonStyle())
                .environment(\.colorScheme, colorScheme)
                .accessibilityLabel("Talk")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.1), value: isSmall)
            }
        }
        .padding(.horizontal, 21)
        .padding(.bottom, 8)
    }
}

/// The timer that ends first, or a paused one.
struct RunningTimer: View {
    @Environment(CookTimers.self) private var timers

    var body: some View { if let timer = timers.next ?? timers.nextPaused { CookingBar(timer: timer) } }
}

/// Back to the step a timer belongs to.
private struct CookingBar: View {
    var timer: CookTimer

    @Environment(AppModel.self) private var model
    @Environment(CookTimers.self) private var timers

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let hasFinished = timer.hasFinished(at: timeline.date)
            HStack(spacing: 0) {
                Button {
                    model.cooking = .init(recipeID: timer.recipeID, step: timer.step, servings: timer.servings)
                } label: {
                    HStack {
                        // The state and Stop leave no room for the step.
                        Text(
                            timer.isPaused || hasFinished ? timer.title : "\(timer.title), step \(timer.step + 1)"
                        )
                        .type(.supporting).lineLimit(1)
                        Spacer()
                        if timer.isPaused {
                            Image(systemName: "pause.fill").font(.footnote).foregroundStyle(Color.secondaryInk)
                                .accessibilityLabel("Paused")
                        }
                        // Blue only while it runs.
                        TimerText(timer: timer).type(.amount)
                            .foregroundStyle(timer.isPaused || hasFinished ? Color.ink : Color.live)
                            .fixedSize()
                    }
                    .padding(.leading, 20)
                    .padding(.trailing, timer.isPaused || hasFinished ? 4 : 20)
                    .frame(minHeight: 50)
                    .contentShape(.rect)
                }
                if timer.isPaused || hasFinished {
                    Button("Stop") { timers.stop(timer) }
                        .type(.button).padding(.leading, 8).padding(.trailing, 20)
                        .frame(minHeight: 50)
                        .contentShape(.rect)
                }
            }
            .foregroundStyle(Color.ink)
            .buttonStyle(.plain)
        }
        // One line for the name, the time and Stop. The step itself is shown at full size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .glassEffect(.regular.interactive(), in: .capsule)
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
