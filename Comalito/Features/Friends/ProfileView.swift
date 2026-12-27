import ComalitoKit
import SwiftData
import SwiftUI

/// Another person: their name and what they made public.
struct ProfileView: View {
    var personID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil && $0.forkedRecipeID != nil }) private var copies:
        [RecipeRecord]
    @State private var profile: Profile?
    @State private var follows = false
    @State private var isMissing = false
    @State private var isReporting = false
    @State private var isBlocking = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let profile {
                    Text(profile.person.name).type(.profileName).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "@\(profile.person.handle)").type(.supporting).foregroundStyle(Color.secondaryInk)
                    if personID != model.session.account?.userID {
                        FollowButton(person: profile.person, follows: $follows)
                    }
                    SectionTitle("Public recipes").padding(.top, 18)
                    if profile.recipes.isEmpty {
                        Text("None yet").type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                    ForEach(profile.recipes) { recipe in
                        PublicRecipeRow(recipe: recipe, mine: model.copy(of: recipe, in: copies), showsAuthor: false)
                            .onAppear { if recipe.id == profile.recipes.last?.id { loadMore() } }
                    }
                } else if isMissing {
                    Message(title: "Can’t show this profile", text: "Check your connection, or it may be gone.") {
                        Button("Try again") { Task { await load() } }.buttonStyle(.secondaryFill)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 24)
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let person = profile?.person, personID != model.session.account?.userID {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Report \(person.name)", systemImage: "flag", role: .destructive) { isReporting = true }
                        Button("Block \(person.name)", systemImage: "nosign", role: .destructive) { isBlocking = true }
                    }
                    .confirmationDialog(
                        "Block \(profile?.person.name ?? "")?",
                        isPresented: $isBlocking,
                        titleVisibility: .visible
                    ) {
                        Button("Block", role: .destructive) {
                            Task {
                                do {
                                    try await model.session.api.setBlocked(personID, true)
                                    dismiss()
                                } catch {
                                    model.problem = "That didn’t work. Check your connection and try again."
                                }
                            }
                        }
                    } message: {
                        if let home = model.library.household,
                            model.library.people.contains(where: { $0.id == personID })
                        {
                            Text(
                                "You still share \(home.name) with them. To stop that, leave it under You. You won’t see each other’s public recipes or profiles."
                            )
                        } else {
                            Text(
                                "You won’t see each other’s recipes or profiles. Recipes you already made yours stay."
                            )
                        }
                    }
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $isReporting) { if let person = profile?.person { ReportView(person: person) } }
    }

    private func load() async {
        isMissing = false
        do {
            let loaded = try await model.session.api.profile(personID)
            profile = loaded
            follows = loaded.person.following ?? false
        } catch let error as ServerError where error.status == 404 {
            // Gone, or blocked a moment ago from one of their recipes.
            profile = nil
            isMissing = true
        } catch {
            isMissing = !Task.isCancelled
        }
    }

    private func loadMore() {
        guard let next = profile?.next else { return }
        Task {
            guard let page = try? await model.session.api.profile(personID, before: next), profile?.next == next else {
                return
            }
            profile?.recipes += page.recipes
            profile?.next = page.next
        }
    }
}

/// You: your name, who you follow, settings, and what is public.
struct OwnProfileView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }, sort: \RecipeRecord.title) private var recipes:
        [RecipeRecord]
    @Query private var households: [HouseholdRecord]
    @State private var following: [Person] = []
    @State private var isEditing = false

    private var shared: [RecipeRecord] { recipes.filter { $0.publication != .onlyMe } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let account = model.session.account {
                    Text(account.name ?? String(localized: "You")).type(.profileName).accessibilityAddTraits(.isHeader)
                    if let handle = account.handle {
                        Text(verbatim: "@\(handle)").type(.supporting).foregroundStyle(Color.secondaryInk).padding(
                            .top,
                            2
                        )
                    } else {
                        Button("Choose a name and @handle") { isEditing = true }.buttonStyle(.secondaryFill).padding(
                            .top,
                            10
                        )
                    }
                    NavigationLink {
                        FollowingView()
                    } label: {
                        LinkRow(title: "Following", value: followingText)
                    }
                    .buttonStyle(.plain).padding(.top, 14)
                } else {
                    Message(
                        title: "You’re not signed in",
                        text:
                            "Everything works without an account. Sign in to keep your recipes on your other devices and share them."
                    ) {
                        Button("Sign in") { model.signedIn(for: .friends) {} }.buttonStyle(.primary).padding(
                            .vertical,
                            8
                        )
                    }
                }
                if let home = households.first {
                    NavigationLink(value: Destination.household) {
                        LinkRow(
                            title: "\(home.name)",
                            value: model.library.othersNames.map { String(localized: "with \($0)") } ?? ""
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: model.shareKitchen) { LinkRow(title: "Share your kitchen") }.buttonStyle(.plain)
                }
                NavigationLink(value: Destination.settings) { LinkRow(title: "Settings") }.buttonStyle(.plain)
                NavigationLink(value: Destination.deletedRecipes) { LinkRow(title: "Deleted recipes") }.buttonStyle(
                    .plain
                )
                if model.session.account != nil { publicRecipes }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 24)
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.session.account?.handle != nil {
                ToolbarItem(placement: .topBarTrailing) { Button("Edit") { isEditing = true } }
            }
        }
        .sheet(isPresented: $isEditing) { NavigationStack { ProfileEditor { isEditing = false } } }
        .task(id: model.session.account?.userID) {
            guard model.session.account != nil else { return }
            following = (try? await model.session.api.following()) ?? following
        }
    }

    private var followingText: String {
        let names = following.prefix(3).map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }
        if following.isEmpty { return "" }
        let more = following.count - names.count
        return more > 0
            ? String(localized: "\(names.joined(separator: ", ")) and \(more) more")
            : names.formatted(.list(type: .and))
    }

    @ViewBuilder private var publicRecipes: some View {
        SectionTitle("Public recipes").padding(.top, 28)
        Text(
            shared.isEmpty
                ? "None yet. Open a recipe and choose Who can see this."
                : "Other people see only the ones marked Public."
        )
        .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 2).padding(.bottom, 8)
        ForEach(shared) { recipe in
            NavigationLink(value: recipe) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(dish: recipe.title).type(.dishName)
                    Text(recipe.publication.summary).type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

extension RecipeRecord.Publication {
    var summary: LocalizedStringKey {
        switch self {
        case .onlyMe: "Only me"
        case .checking: "Being checked"
        case .isPublic: "Public"
        case .refused: "Not published. Tap to see why"
        case .hidden: "Hidden while someone looks at reports"
        }
    }
}

/// A form row that opens something.
struct LinkRow: View {
    var title: LocalizedStringKey
    var value = ""
    var icon: String? = "chevron.forward"

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).type(.body)
                        if !value.isEmpty { Text(value).type(.supporting).foregroundStyle(Color.secondaryInk) }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 8)
                    Spacer(minLength: 12)
                } else {
                    Text(title).type(.body)
                    Spacer(minLength: 12)
                    Text(value).type(.body).foregroundStyle(Color.secondaryInk).lineLimit(1)
                }
                if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
            }
            .frame(minHeight: 48)
            Rectangle().fill(Color.line).frame(height: 0.5)
        }
        .foregroundStyle(Color.ink)
        .contentShape(.rect)
    }
}

private struct FollowingView: View {
    @Environment(AppModel.self) private var model
    @State private var people: [Person]?
    @State private var isFinding = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let people {
                    if people.isEmpty {
                        Message(title: "You don’t follow anyone yet", text: "Search for someone by name or @handle.") {}
                    }
                    ForEach(people) { PersonRow(person: $0) }
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .padding(.horizontal, Space.margin)
        }
        .background(Color.ground)
        .navigationTitle("Following")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Follow someone", systemImage: "person.badge.plus") { isFinding = true }
            }
        }
        .sheet(isPresented: $isFinding, onDismiss: { Task { await load() } }) { FindPeopleView() }
        .task { await load() }
    }

    private func load() async {
        do {
            // The list is of people you follow, whether or not the reply repeats that.
            people = try await model.session.api.following().map {
                Person(id: $0.id, name: $0.name, handle: $0.handle, following: true)
            }
        } catch {
            guard !Task.isCancelled, people == nil else { return }
            people = []
            model.problem = "Couldn’t load the people you follow. Check your connection."
        }
    }
}
