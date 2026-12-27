import ComalitoKit
import SwiftData
import SwiftUI

/// Starting, inviting and joining, one step after another in the same sheet.
struct KitchenSheet: View {
    var step: AppModel.Kitchen

    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .start: StartView()
                case .choose(let next): ChooseRecipesView(next: next)
                case .invite: InviteView()
                case .join(let token): JoinView(token: token)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { model.kitchen = nil }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentsMessages()
    }
}

/// A heading, whatever is needed to decide, and the one action below.
private struct KitchenPage<Content: View, Action: View>: View {
    /// The names are last, so there is room for them above the keyboard.
    var isTyping = false
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action
    @State private var position = ScrollPosition()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 24)
        }
        .scrollPosition($position)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.ground)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) { action }.padding(.horizontal, Space.margin).padding(.bottom, 4)
        }
        .task(id: isTyping) {
            guard isTyping else { return }
            // Once the keyboard is up.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { position.scrollTo(edge: .bottom) }
        }
    }
}

/// A button that shows it is busy. Nothing can be tapped twice.
struct WorkButton: View {
    var title: LocalizedStringKey
    var isDestructive = false
    var isWorking: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if isWorking { ProgressView().tint(isDestructive ? .white : Color.onAction) } else { Text(title) }
        }
        .buttonStyle(PrimaryButtonStyle(isDestructive: isDestructive))
        .disabled(isWorking)
    }
}

private struct NameRow: View {
    var title: LocalizedStringKey
    var hint: LocalizedStringKey
    @Binding var text: String
    var focus: FocusState<Int?>.Binding
    var place = 0
    /// Whether another one follows.
    var hasNext = false

    var body: some View {
        FormRow(title: title) {
            TextField(title, text: $text, prompt: .hint(hint)).multilineTextAlignment(.trailing).tint(Color.live)
                .focused(focus, equals: place)
                .submitLabel(hasNext ? .next : .done)
                .onSubmit { focus.wrappedValue = hasNext ? place + 1 : nil }
                .onChange(of: text) { _, new in if new.count > 40 { text = String(new.prefix(40)) } }
        }
    }
}

extension AppModel {
    /// What people at home may call this person: their first name, if it is known.
    var firstName: String {
        let name = session.account?.name ?? session.account?.suggestedName ?? ""
        return name.split(separator: " ").first.map(String.init) ?? ""
    }

    /// Runs something the household's server has to agree to, and says why if it can't.
    func atHome(_ change: (SyncEngine) async throws -> Void) async -> Bool {
        guard let sync = session.sync else { return false }
        do {
            try await change(sync)
            return true
        } catch let error as ServerError {
            problem =
                switch error.code {
                case "invitation_closed":
                    "This invitation can’t be used any more. Ask for a new one."
                case "already_in_household": "You already share a kitchen. Leave that one first."
                case "too_many_invitations": "Ten invitations are still open. Cancel one first."
                default: "That didn’t work. Check your connection and try again."
                }
            return false
        } catch {
            problem = "That didn’t work. Check your connection and try again."
            return false
        }
    }
}

// MARK: - Start

private struct StartView: View {
    @Environment(AppModel.self) private var model
    /// The same if it is tried again after a lost connection.
    @State private var id = UUID()
    @State private var name = ""
    @State private var you = ""
    @State private var isWorking = false
    @FocusState private var focus: Int?

    var body: some View {
        KitchenPage(isTyping: focus != nil) {
            Text("Share your kitchen").type(.screenTitle).accessibilityAddTraits(.isHeader).padding(.bottom, 22)
            VStack(alignment: .leading, spacing: 18) {
                PointRow(
                    icon: "calendar",
                    title: "One week, one grocery list",
                    text: "Everyone plans, adds and ticks on the same ones."
                )
                PointRow(
                    icon: "book",
                    title: "Our cookbook",
                    text:
                        "The recipes you choose. Anyone at home can cook and change them, and every change has a name on it."
                )
                PointRow(
                    icon: "circle.circle",
                    title: "Everyone’s plates",
                    text: "The photo, the day and who cooked. You choose for each meal who sees it."
                )
                PointRow(
                    icon: "lock",
                    title: "The rest stays yours",
                    text: "Recordings, stars, notes, and every recipe you leave out."
                )
            }
            .padding(.bottom, 24)
            Rectangle().fill(Color.line).frame(height: 0.5)
            NameRow(title: "Name", hint: "Our kitchen", text: $name, focus: $focus, hasNext: true)
            NameRow(title: "They call you", hint: "Your name", text: $you, focus: $focus, place: 1)
                .textContentType(.givenName)
        } action: {
            WorkButton(title: "Start", isWorking: isWorking, action: start)
        }
        .onAppear { if you.isEmpty { you = model.firstName } }
    }

    private func start() {
        // The one thing that is missing.
        guard !you.isBlank else { return focus = 1 }
        isWorking = true
        Task {
            defer { isWorking = false }
            let name = name.isBlank ? String(localized: "Our kitchen") : name.trimmed
            guard await model.atHome({ try await $0.startHousehold(id, name: name, you: you.trimmed) }) else { return }
            model.arrivedHome(then: .invite)
        }
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    fileprivate var isBlank: Bool { trimmed.isEmpty }
}

extension AppModel {
    /// After starting or joining: which recipes to share, if there are any, and then what comes next.
    fileprivate func arrivedHome(then next: Kitchen.Next) {
        guard library.household != nil else {
            // It worked, but the answer hasn't arrived. It will with the next sync.
            problem = "It’s ready, but your connection dropped. It shows up as soon as you’re online."
            kitchen = nil
            return
        }
        kitchen = .choose(then: next)
    }

    fileprivate func finishKitchen(_ next: Kitchen.Next) {
        switch next {
        case .invite: kitchen = .invite
        case .done: kitchen = nil
        case .ourCookbook:
            kitchen = nil
            section = .recipes
            recipePath = NavigationPath()
        }
    }
}

// MARK: - What goes in

/// One list of this person's recipes. Everything is ticked the first time.
private struct ChooseRecipesView: View {
    var next: AppModel.Kitchen.Next

    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil && $0.ownerID == nil }, sort: \RecipeRecord.title)
    private var recipes: [RecipeRecord]
    @Query(filter: #Predicate<MealRecord> { $0.deletedAt == nil }, sort: \MealRecord.cookedAt, order: .reverse)
    private var meals: [MealRecord]
    @State private var chosen: Set<UUID> = []
    /// The same as one that somebody else put in, which is what coming back after leaving looks like.
    @State private var twice: Set<UUID> = []
    @State private var takesNew = true
    @State private var isReady = false

    private var isFirstTime: Bool { next != .done }

    var body: some View {
        let cooked = Dictionary(grouping: meals, by: \.recipeID)
        KitchenPage {
            Text("What goes in our cookbook?").type(.screenTitle).accessibilityAddTraits(.isHeader)
            Text(
                recipes.isEmpty
                    ? "You have no recipes yet. Later ones can go in by themselves."
                    : "Untick what is only yours. You can change this later."
            )
            .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 8)
            SwitchRow(title: "Also the ones I add later", isOn: $takesNew).padding(.top, 10)
            if recipes.count > 5 {
                let isAll = chosen.count == recipes.count
                Button(isAll ? "Untick all" : "Tick all") { chosen = isAll ? [] : Set(recipes.map(\.id)) }
                    .buttonStyle(.secondaryFill).padding(.top, 14)
            }
            LazyVStack(spacing: 0) {
                ForEach(recipes) { recipe in
                    row(recipe, cooked[recipe.id] ?? [])
                }
            }
            .padding(.vertical, 6)
        } action: {
            Button(title, action: save).buttonStyle(.primary)
        }
        .onAppear {
            guard !isReady else { return }
            isReady = true
            twice = model.library.alreadyAtHome(recipes)
            chosen = Set(recipes.filter { isFirstTime ? !twice.contains($0.id) : $0.isAtHome }.map(\.id))
            takesNew = isFirstTime || model.library.household?.takesNewRecipes == true
        }
    }

    private var title: LocalizedStringKey {
        if !isFirstTime { return "Done" }
        if chosen.isEmpty { return "Continue" }
        return chosen.count == 1 ? "Put in 1 recipe" : "Put in \(chosen.count) recipes"
    }

    private func row(_ recipe: RecipeRecord, _ meals: [MealRecord]) -> some View {
        let isChosen = chosen.contains(recipe.id)
        return Button {
            if isChosen { chosen.remove(recipe.id) } else { chosen.insert(recipe.id) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(isChosen ? Color.action : Color.secondaryInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dish: recipe.title).type(.dishName)
                    Text(detail(recipe, meals.count)).type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Comal(meal: meals.first.map(Served.mine), title: recipe.title, diameter: 56)
            }
            .foregroundStyle(Color.ink)
            .multilineTextAlignment(.leading)
            .padding(.vertical, 8)
            .frame(minHeight: 72)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func detail(_ recipe: RecipeRecord, _ count: Int) -> String {
        if twice.contains(recipe.id) { return String(localized: "Already in our cookbook") }
        if let from = recipe.from { return String(localized: "from \(from)") }
        return count == 0 ? String(localized: "Not cooked yet") : String(localized: "Cooked \(count.times)")
    }

    private func save() {
        let all = recipes
        let isSaved = model.save {
            try model.library.setAtHome(all.map(\.id).filter(chosen.contains), true)
            try model.library.setAtHome(all.map(\.id).filter { !chosen.contains($0) }, false)
            try model.library.setTakesNewRecipes(takesNew)
        }
        if isSaved { model.finishKitchen(next) }
    }
}

// MARK: - Invite

private struct InviteView: View {
    @Environment(AppModel.self) private var model
    @Query private var households: [HouseholdRecord]
    @Query(filter: #Predicate<PersonRecord> { $0.leftAt == nil }, sort: \PersonRecord.joinedAt)
    private var people: [PersonRecord]
    @State private var invitation: OpenInvitation?
    @State private var others: [OpenInvitation] = []
    @State private var cannotLoad = false
    /// Who was there when this opened, to notice who comes in.
    @State private var before: Set<UUID>?

    private var arrived: PersonRecord? { before.flatMap { before in people.last { !before.contains($0.id) } } }
    private var link: URL? {
        invitation?.token.map { Invitation.link($0, from: model.session.api.baseURL) }
    }

    var body: some View {
        KitchenPage {
            if let arrived {
                Message(
                    title: "\(arrived.name ?? "") is in",
                    text: "You share the week, the groceries and our cookbook now."
                ) {
                    Button("Invite someone else", systemImage: "person.badge.plus") { Task { await again() } }
                        .buttonStyle(.secondaryFill).padding(.top, 8)
                }
            } else {
                invite
            }
        } action: {
            if arrived != nil {
                Button("Done") { model.kitchen = nil }.buttonStyle(.primary)
            } else if let link {
                ShareLink(item: link, message: Text("Come and share \(households.first?.name ?? "") on Comal.")) {
                    Text("Send a link instead")
                }
                .buttonStyle(.primary)
                // Whoever gets it uses it up, so the next person needs another.
                .simultaneousGesture(TapGesture().onEnded { model.unusedInvitation = nil })
            }
        }
        .task {
            if before == nil { before = Set(people.map(\.id)) }
            await load()
            // Somebody may be pointing their camera at it right now.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { await model.session.sync?.sync() }
            }
        }
    }

    @ViewBuilder private var invite: some View {
        Text("Invite to \(households.first?.name ?? "")").type(.screenTitle).accessibilityAddTraits(.isHeader)
        Text("In the same kitchen? They point their camera at this.")
            .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 8)
        Group {
            if let link {
                CodeImage(text: link.absoluteString)
            } else if cannotLoad {
                Button("Try again") { Task { await load() } }.buttonStyle(.secondaryFill)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 306)
        .padding(.top, 20)
        Text("For one person, for 7 days.").type(.supporting).foregroundStyle(Color.secondaryInk)
            .frame(maxWidth: .infinity).padding(.top, 14)
        if !others.isEmpty {
            SectionTitle("Still open").padding(.top, 28).padding(.bottom, 8)
            Rectangle().fill(Color.line).frame(height: 0.5)
            ForEach(others) { open in
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("An invitation from \(open.invitedBy ?? model.library.called(model.library.me))")
                                .type(.body)
                            Text("Works until \(open.expires.formatted(.dateTime.month(.wide).day()))")
                                .type(.supporting).foregroundStyle(Color.secondaryInk)
                        }
                        Spacer(minLength: 8)
                        Button("Cancel") { cancel(open) }.type(.button).buttonStyle(.plain)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .padding(.vertical, 8)
                    Rectangle().fill(Color.line).frame(height: 0.5)
                }
            }
        }
    }

    /// Shows the last one again if nobody used it, so looking at this screen doesn't use them up.
    private func load() async {
        cannotLoad = false
        do {
            let open = try await model.session.api.openInvitations()
            if let unused = model.unusedInvitation, open.contains(where: { $0.id == unused.id }) {
                invitation = unused
            } else {
                invitation = nil
                invitation = try await model.session.api.invite()
                model.unusedInvitation = invitation
            }
            others = open.filter { $0.id != invitation?.id }
        } catch let error as ServerError where error.code == "too_many_invitations" {
            others = (try? await model.session.api.openInvitations()) ?? []
            cannotLoad = true
            model.problem = "Ten invitations are still open. Cancel one first."
        } catch {
            cannotLoad = !Task.isCancelled
        }
    }

    private func again() async {
        before = Set(people.map(\.id))
        await load()
    }

    private func cancel(_ open: OpenInvitation) {
        Task {
            do {
                try await model.session.api.cancelInvitation(open.id)
                withAnimation { others.removeAll { $0.id == open.id } }
                if invitation == nil { await load() }
            } catch {
                model.problem = "That didn’t work. Check your connection and try again."
            }
        }
    }
}

/// A code for a camera. Dark on white in both appearances, because not every camera reads the reverse.
private struct CodeImage: View {
    var text: String

    var body: some View {
        if let image = Self.draw(text) {
            Image(uiImage: image).interpolation(.none).resizable().frame(width: 250, height: 250)
                .padding(24)
                .background(.white, in: .rect(cornerRadius: 14))
                .accessibilityLabel("The invitation, as a code for a camera")
        }
    }

    private static func draw(_ text: String) -> UIImage? {
        let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8)])
        guard let output = filter?.outputImage,
            let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

// MARK: - Join

private struct JoinView: View {
    var token: String

    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<GroceryRecord> { $0.deletedAt == nil && !$0.isChecked }) private var groceries:
        [GroceryRecord]
    @Query private var plans: [PlanRecord]
    @Query private var households: [HouseholdRecord]
    @State private var invitation: Invitation?
    @State private var problem: Problem?
    @State private var you = ""
    @State private var isWorking = false
    @FocusState private var focus: Int?

    private enum Problem { case closed, offline }

    init(token: String) {
        self.token = token
        let today = Day().text
        _plans = Query(filter: #Predicate { $0.deletedAt == nil && $0.dayText >= today })
    }

    var body: some View {
        KitchenPage(isTyping: focus != nil) {
            // Not while joining, when it is there for a moment before the next step.
            if let home = households.first, !isWorking {
                Message(
                    title: "You already share a kitchen",
                    text: "You are in \(home.name). Leave it first, then open the invitation again."
                ) {}
            } else if let invitation {
                offer(invitation)
            } else if let problem {
                Message(
                    title: problem == .closed ? "This invitation can’t be used" : "Can’t open the invitation",
                    text: problem == .closed
                        ? "Each one is for one person, for 7 days. Ask for a new one."
                        : "Check your connection and try again."
                ) {}
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        } action: {
            if let home = households.first, !isWorking {
                Button("Open \(home.name)") { model.showHousehold() }.buttonStyle(.primary)
            } else if invitation != nil {
                if model.isSignedIn {
                    WorkButton(title: "Join", isWorking: isWorking, action: join)
                } else {
                    Button("Sign in to join") { model.signedIn(for: .kitchen) {} }.buttonStyle(.primary)
                }
                Button("Not now") { model.kitchen = nil }.type(.button).frame(minHeight: 48)
            } else if problem == .offline {
                Button("Try again") { Task { await load() } }.buttonStyle(.primary)
            }
        }
        .foregroundStyle(Color.ink)
        .task { await load() }
        .onAppear { if you.isEmpty { you = model.firstName } }
    }

    @ViewBuilder private func offer(_ invitation: Invitation) -> some View {
        Text(
            invitation.invitedBy.map { "\($0) invites you to \(invitation.household)" }
                ?? "Come and join \(invitation.household)"
        )
        .type(.screenTitle).accessibilityAddTraits(.isHeader).padding(.bottom, 22)
        VStack(alignment: .leading, spacing: 18) {
            PointRow(icon: "calendar", title: "Your week and groceries join theirs", text: joining)
            PointRow(
                icon: "book",
                title: "You choose your recipes next",
                text: "And you get the ones that are in their cookbook. Anyone at home can cook and change them."
            )
            PointRow(
                icon: "circle.circle",
                title: "Everyone’s plates",
                text: "The photo, the day and who cooked. You choose for each meal who sees it."
            )
            PointRow(
                icon: "lock",
                title: "The rest stays yours",
                text: "Recordings, stars, notes, and every recipe you leave out. You can leave at any time."
            )
        }
        .padding(.bottom, 24)
        if model.isSignedIn {
            Rectangle().fill(Color.line).frame(height: 0.5)
            NameRow(title: "They call you", hint: "Your name", text: $you, focus: $focus).textContentType(.givenName)
        }
    }

    private var joining: LocalizedStringKey {
        let things = GroceryLine.lines(groceries.map(\.item)).count
        let toBuy = things == 1 ? String(localized: "1 thing to buy") : String(localized: "\(things) things to buy")
        let meals =
            plans.count == 1
            ? String(localized: "1 planned meal") : String(localized: "\(plans.count) planned meals")
        return switch (things, plans.count) {
        case (0, 0): "From then on, everyone plans, adds and ticks on the same ones."
        case (_, 0): "You have \(toBuy). All of it is added to theirs, nothing is replaced."
        case (0, _): "You have \(meals). All of it is added to theirs, nothing is replaced."
        default: "You have \(toBuy) and \(meals). All of it is added to theirs, nothing is replaced."
        }
    }

    private func load() async {
        guard invitation == nil else { return }
        problem = nil
        do {
            invitation = try await model.session.api.invitation(token)
        } catch let error as ServerError where error.status == 404 {
            problem = .closed
        } catch {
            if !Task.isCancelled { problem = .offline }
        }
    }

    private func join() {
        guard !you.isBlank else { return focus = 0 }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await model.atHome({ try await $0.join(token, you: you.trimmed) }) else { return }
            model.arrivedHome(then: .ourCookbook)
        }
    }
}
