import ComalitoKit
import SwiftUI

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

/// Who this person follows.
struct FollowingView: View {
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

/// Who sees what this person shows to followers. Anyone can be one, so this says who is.
struct FollowersView: View {
    @Environment(AppModel.self) private var model
    @State private var people: [Post.Author]?
    @State private var removing: Post.Author?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let people {
                    Text("Anyone who knows your @handle can follow you. They see the meals you show to followers.")
                        .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.vertical, 12)
                    if people.isEmpty { Text("Nobody yet").type(.body) }
                    ForEach(people) { row($0) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
        }
        .background(Color.ground)
        .navigationTitle("Followers")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog(
            "Block \(removing.map(name) ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { person in
            Button("Block", role: .destructive) { block(person) }
        } message: { _ in
            Text("You won’t see each other’s meals, recipes or replies. Recipes you already made yours stay.")
        }
    }

    /// Following needs no public name.
    private func name(_ person: Post.Author) -> String { person.name ?? String(localized: "Someone without a name") }

    private func row(_ person: Post.Author) -> some View {
        HStack {
            if let known = person.person { PersonRow(person: known) } else { Text(name(person)).type(.button) }
            Spacer(minLength: 0)
            Menu {
                Button("Block \(name(person))", systemImage: "nosign", role: .destructive) { removing = person }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("More for \(name(person))")
        }
        .frame(minHeight: 60)
    }

    private func load() async {
        do {
            people = try await model.session.api.followers()
        } catch {
            guard !Task.isCancelled, people == nil else { return }
            people = []
            model.problem = "Couldn’t load who follows you. Check your connection."
        }
    }

    private func block(_ person: Post.Author) {
        Task {
            guard await model.block(person.id) else { return }
            people?.removeAll { $0.id == person.id }
        }
    }
}
