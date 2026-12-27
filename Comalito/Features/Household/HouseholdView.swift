import ComalitoKit
import SwiftData
import SwiftUI

/// Whose list or week this is, under its title. The system's subtitle doesn't show with titles of this size.
struct HouseholdName: View {
    @Query private var households: [HouseholdRecord]

    var body: some View {
        if let home = households.first {
            Text(home.name).type(.supporting).foregroundStyle(Color.secondaryInk).lineLimit(1)
        }
    }
}

/// Who shares this kitchen, and how.
struct HouseholdView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var households: [HouseholdRecord]
    @Query(filter: #Predicate<PersonRecord> { $0.leftAt == nil }, sort: \PersonRecord.joinedAt)
    private var people: [PersonRecord]
    @Query(filter: #Predicate<RecipeRecord> { $0.isAtHome && $0.deletedAt == nil })
    private var recipes: [RecipeRecord]
    @State private var table: Int?
    @State private var renaming: Renaming?
    @State private var newName = ""
    @State private var removing: UUID?
    @State private var isLeaving = false
    @State private var isWorking = false

    private enum Renaming { case home, you }

    private var me: PersonRecord? { people.first { $0.id == model.library.me } }

    var body: some View {
        ScrollView {
            if let home = households.first {
                VStack(alignment: .leading, spacing: 0) {
                    Text(home.name).type(.profileName).accessibilityAddTraits(.isHeader).padding(.bottom, 14)
                    line
                    ForEach(people) { row($0, home) }
                    Button("Invite", systemImage: "person.badge.plus") { model.kitchen = .invite }
                        .buttonStyle(.secondaryFill).padding(.vertical, 16)
                    line
                    settings(home)
                    Button("Leave \(home.name)") { isLeaving = true }
                        .type(.body).foregroundStyle(Color.destructive).frame(minHeight: 48)
                        .contentShape(.rect).buttonStyle(.plain)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 32)
            }
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isWorking)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Rename", systemImage: "pencil") { rename(.home, from: households.first?.name) }
                    Button("Choose recipes", systemImage: "book") { model.kitchen = .choose(then: .done) }
                }
            }
        }
        .alert(renaming == .you ? "What do they call you?" : "What is it called?", isPresented: isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveName() }
        }
        .sheet(isPresented: $isLeaving) { LeaveView(recipes: recipes.count) }
        .onChange(of: households.isEmpty) { _, isGone in if isGone { dismiss() } }
        .task(id: table) {
            // Several taps are one change.
            guard let table, table != households.first?.tableSize else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            if await !model.atHome({ try await $0.updateHousehold(tableSize: table) }) { self.table = nil }
        }
        .task { await model.session.sync?.sync() }
    }

    private var line: some View { Rectangle().fill(Color.line).frame(height: 0.5) }

    // MARK: - People

    private func row(_ person: PersonRecord, _ home: HouseholdRecord) -> some View {
        let isMe = person.id == model.library.me
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name ?? "").type(.dishName)
                    Text(detail(person, home)).type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                .accessibilityElement(children: .combine)
                if !isMe, home.startedByID == model.library.me {
                    Menu {
                        Button("Remove \(person.name ?? "")", systemImage: "person.badge.minus", role: .destructive) {
                            removing = person.id
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("More for \(person.name ?? "")")
                    .confirmationDialog(
                        "Remove \(person.name ?? "")?",
                        isPresented: Binding(get: { removing == person.id }, set: { if !$0 { removing = nil } }),
                        titleVisibility: .visible
                    ) {
                        Button("Remove \(person.name ?? "")", role: .destructive) {
                            change { try await $0.removeFromHousehold(person.id) }
                        }
                    } message: {
                        Text(
                            "Both sides keep every recipe in our cookbook, the week and the groceries. Nothing new is shared."
                        )
                    }
                }
            }
            line
        }
    }

    private func detail(_ person: PersonRecord, _ home: HouseholdRecord) -> String {
        let isMe = person.id == model.library.me
        let count = recipes.count { ($0.ownerID ?? model.library.me) == person.id }
        let month = person.joinedAt.formatted(.dateTime.month(.wide))
        let what =
            if person.id == home.startedByID {
                String(localized: "Started it in \(month)")
            } else if count == 0 {
                String(localized: "Joined in \(month)")
            } else {
                count == 1 ? String(localized: "Put in 1 recipe") : String(localized: "Put in \(count) recipes")
            }
        return isMe ? String(localized: "You. \(what)") : what
    }

    // MARK: - Settings

    @ViewBuilder private func settings(_ home: HouseholdRecord) -> some View {
        let count = table ?? home.tableSize ?? max(2, people.count)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("At the table").type(.body)
                    Text("With the children. New plans serve this many.")
                        .type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(count.formatted()).type(.dishName).contentTransition(.numericText())
                HStack(spacing: 0) {
                    Button("Fewer", systemImage: "minus") { table = count - 1 }.disabled(count <= 1)
                        .frame(width: 50, height: 44)
                    Button("More", systemImage: "plus") { table = count + 1 }.disabled(count >= 30)
                        .frame(width: 50, height: 44)
                }
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .background(Color.fill, in: .capsule)
            }
            .padding(.vertical, 10)
            line
        }
        SwitchRow(
            title: "New recipes go in our cookbook",
            isOn: Binding(
                get: { home.takesNewRecipes },
                set: { takes in model.save { try model.library.setTakesNewRecipes(takes) } }
            )
        )
        SwitchRow(
            title: "Show my plates",
            detail: "The photo, the day and what you say about it. You can choose again for each meal.",
            isOn: Binding(
                get: { me?.showsPlates ?? true },
                set: { shows in change { try await $0.updateMe(showsPlates: shows) } }
            )
        )
        Button {
            rename(.you, from: me?.name)
        } label: {
            LinkRow(title: "They call you", value: me?.name ?? "", icon: "pencil")
        }
        .buttonStyle(.plain)
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private func rename(_ what: Renaming, from name: String?) {
        newName = name ?? ""
        renaming = what
    }

    private func saveName() {
        let name = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty, let what = renaming else { return }
        change {
            switch what {
            case .home: try await $0.updateHousehold(name: name)
            case .you: try await $0.updateMe(name: name)
            }
        }
    }

    private func change(_ change: @escaping (SyncEngine) async throws -> Void) {
        isWorking = true
        Task {
            _ = await model.atHome(change)
            isWorking = false
        }
    }
}

/// Says what everybody keeps before anything happens.
private struct LeaveView: View {
    var recipes: Int

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    /// What it said when it opened, so nothing changes while it is being left.
    @State private var name = ""
    @State private var others: String?
    /// Only one other person, for the verb.
    @State private var isPair = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Leave \(name)?").type(.screenTitle).accessibilityAddTraits(.isHeader)
                    Text("You stop sharing right away. Nobody loses a recipe.")
                        .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 8)
                    list("You keep") {
                        FactRow("book", "\(all) in our cookbook, as your own")
                        FactRow("cart", "A copy of the week and the groceries")
                        FactRow("circle.circle", "All your meals, with their photos")
                    }
                    if let others {
                        list(isPair ? "\(others) keeps" : "\(others) keep") {
                            FactRow("book", "\(all), with your name on what you changed")
                            FactRow("cart", "The week and the groceries")
                        }
                        list("They no longer see") {
                            FactRow("circle.circle", "Your plates")
                            FactRow("lock", "Anything you change from now on")
                        }
                    }
                }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 24)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: 4) {
                    WorkButton(title: "Leave", isDestructive: true, isWorking: isWorking, action: leave)
                    Button("Stay") { dismiss() }.type(.button).frame(minHeight: 48).foregroundStyle(Color.ink)
                }
                .padding(.horizontal, Space.margin).padding(.bottom, 4)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(isWorking)
        .presentsMessages()
        .onAppear {
            guard name.isEmpty else { return }
            name = model.library.household?.name ?? ""
            others = model.library.othersNames
            isPair = model.library.others.count == 1
        }
    }

    private var all: String {
        switch recipes {
        case 0: String(localized: "Every recipe")
        case 1: String(localized: "The recipe")
        default: String(localized: "All \(recipes) recipes")
        }
    }

    private func list(_ title: LocalizedStringKey, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            rows()
        }
        .padding(.top, 26)
    }

    private func leave() {
        guard let me = model.library.me else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await model.atHome({ try await $0.removeFromHousehold(me) }) else { return }
            dismiss()
        }
    }
}
