import ComalitoKit
import SwiftData
import SwiftUI

struct FriendsView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil && $0.forkedRecipeID != nil }) private var copies:
        [RecipeRecord]
    @State private var feed: Feed?
    @State private var isOffline = false
    @State private var isFinding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.session.account == nil {
                        signedOut
                    } else if let feed {
                        if isOffline { offline }
                        if feed.recipes.isEmpty, !isOffline { nobody }
                        ForEach(feed.recipes) { recipe in
                            row(recipe).onAppear { if recipe.id == feed.recipes.last?.id { loadMore() } }
                        }
                    } else if isOffline {
                        StatusBox(
                            icon: "wifi.slash",
                            title: "You’re offline",
                            text: "The recipes of people you follow show up once you’re connected."
                        )
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                    }
                }
                .padding(.horizontal, Space.margin)
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
            .talkBar()
            .background(Color.ground)
            .refreshable { await load() }
            .navigationTitle("Friends")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if model.session.account != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Follow someone", systemImage: "person.badge.plus") { isFinding = true }
                    }
                }
            }
            .navigationDestination(for: PublicRecipe.self) { PublicRecipeView(recipe: $0) }
            .navigationDestination(for: RecipeRecord.self) { RecipeView(recipe: $0) }
            .navigationDestination(for: MealRecord.self) { MealView(meal: $0) }
            .navigationDestination(for: Destination.self) { $0.screen }
        }
        .task(id: model.session.account?.userID) { await load() }
        .sheet(isPresented: $isFinding, onDismiss: { Task { await load() } }) { FindPeopleView() }
    }

    @ViewBuilder private func row(_ recipe: PublicRecipe) -> some View {
        if recipe.forkedFrom?.userId == model.session.account?.userID, !recipe.changesFromOriginal.isEmpty {
            NavigationLink(value: recipe) { ChangedYours(recipe: recipe) }.buttonStyle(.plain)
        } else {
            PublicRecipeRow(recipe: recipe, mine: model.copy(of: recipe, in: copies))
        }
    }

    // MARK: - Messages

    private var signedOut: some View {
        Message(
            title: "Cook from each other’s recipes",
            text:
                "Follow people you know, see the recipes they make public, and make them yours. You need an account for this part only."
        ) {
            Button("Sign in") { model.signedIn(for: .friends, needsProfile: false) { await load() } }
                .buttonStyle(.primary).padding(.top, 8)
        }
        .padding(.top, 12)
    }

    private var nobody: some View {
        Message(
            title: "You don’t follow anyone yet",
            text:
                "Search for someone by name or @handle. The recipes they make public show up here, and you can make them yours."
        ) {
            Button("Follow someone") { isFinding = true }.buttonStyle(.primary).padding(.top, 8)
        }
        .padding(.top, 12)
    }

    private var offline: some View {
        StatusBox(
            icon: "wifi.slash",
            title: "You’re offline",
            text:
                "These are the recipes from last time. You can still make them yours."
        )
    }

    // MARK: - Loading

    /// The first page from last time, for when there is no connection.
    private var saved: URL? {
        model.session.account.map {
            URL.cachesDirectory.appending(path: "friends-\($0.userID.uuidString.lowercased())")
        }
    }

    private func load() async {
        guard let saved else { return feed = nil }
        if feed == nil, let data = try? Data(contentsOf: saved) {
            feed = try? JSONDecoder().decode(Feed.self, from: data)
        }
        do {
            let latest = try await model.session.api.feed()
            feed = latest
            isOffline = false
            try? JSONEncoder().encode(latest).write(to: saved, options: .atomic)
        } catch is CancellationError {
            return
        } catch {
            isOffline = !Task.isCancelled
        }
    }

    private func loadMore() {
        guard let next = feed?.next, !isOffline else { return }
        Task {
            guard let page = try? await model.session.api.feed(before: next), feed?.next == next else { return }
            feed?.recipes += page.recipes.filter { new in feed?.recipes.contains { $0.id == new.id } == false }
            feed?.next = page.next
        }
    }
}

/// Someone made your recipe theirs and changed it.
private struct ChangedYours: View {
    var recipe: PublicRecipe
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let changes = recipe.changesFromOriginal
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Text(recipe.author.name).fontWeight(.semibold).foregroundStyle(Color.ink)) changed your recipe")
                    .foregroundStyle(Color.secondaryInk)
                    .type(.supporting)
                Text(dish: recipe.content.title).type(.draftName)
                if typeSize.isAccessibilitySize || changes.prefix(2).contains(where: \.isWording) {
                    ForEach(changes.prefix(2)) { change in
                        ChangeRow(name: change.name, old: change.old, new: change.new, isStep: change.isStep)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) { marks(changes) }
                        VStack(alignment: .leading, spacing: 10) { marks(changes) }
                    }
                }
                if changes.count > 2 {
                    Text("And \(changes.count - 2) more").type(.supporting).foregroundStyle(Color.secondaryInk)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.body.weight(.semibold)).padding(.top, 12)
        }
        .foregroundStyle(Color.ink)
        .multilineTextAlignment(.leading)
        .padding(.vertical, 8)
        .contentShape(.rect)
    }

    private func marks(_ changes: [RecipeChange]) -> some View {
        ForEach(changes.prefix(2)) { change in
            VStack(alignment: .leading, spacing: 4) {
                CorrectionMark(old: change.old, new: change.new, size: 44)
                Text(
                    change.old == nil
                        ? "\(change.name), added" : change.new == nil ? "\(change.name), removed" : change.name
                )
                .type(.supporting)
                .frame(maxWidth: 130, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension RecipeChange {
    /// Too long to show as a mark.
    fileprivate var isWording: Bool { isStep || max(old?.count ?? 0, new?.count ?? 0) > 5 }
}

/// Finds people by name or handle.
struct FindPeopleView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var people: [Person] = []
    @State private var state = Search.idle
    @FocusState private var isSearching: Bool

    private enum Search { case idle, searching, done, failed }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(people) { PersonRow(person: $0) }
                    if people.isEmpty { message.type(.body).foregroundStyle(Color.secondaryInk) }
                }
                .padding(.horizontal, Space.margin)
            }
            .background(Color.ground)
            .navigationTitle("Follow someone")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Destination.self) { $0.screen }
            .navigationDestination(for: PublicRecipe.self) { PublicRecipeView(recipe: $0) }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or @handle")
            .searchFocused($isSearching)
            .onAppear { isSearching = people.isEmpty }
            .textInputAutocapitalization(.never)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .task(id: text) {
            guard text.count >= 2 else {
                people = []
                return state = .idle
            }
            state = .searching
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                people = try await model.session.api.searchPeople(text)
                state = .done
            } catch {
                if !Task.isCancelled { state = .failed }
            }
        }
        .presentsMessages()
    }

    @ViewBuilder private var message: some View {
        switch state {
        case .idle: Text("Only people who chose a @handle can be found.")
        case .searching: ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        case .done: Text("Nobody called “\(text)”.")
        case .failed: Text("Couldn’t search. Check your connection.")
        }
    }
}

struct PersonRow: View {
    var person: Person
    @Environment(AppModel.self) private var model
    @State private var follows: Bool

    init(person: Person) {
        self.person = person
        _follows = State(initialValue: person.following ?? false)
    }

    var body: some View {
        HStack {
            NavigationLink(value: Destination.person(person.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).type(.button)
                    Text(verbatim: "@\(person.handle)").type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if person.id != model.session.account?.userID {
                FollowButton(person: person, follows: $follows)
            }
        }
        .foregroundStyle(Color.ink)
    }
}

struct FollowButton: View {
    var person: Person
    @Binding var follows: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        if follows {
            Button("Following") { change(false) }.buttonStyle(.secondaryFill)
                .accessibilityHint("Unfollows \(person.name)")
        } else {
            Button("Follow") { change(true) }.buttonStyle(SmallActionStyle())
        }
    }

    private func change(_ new: Bool) { model.follow(person, new) { follows = new } }
}
