import ComalitoKit
import SwiftData
import SwiftUI

/// One list for everything, in the order of a shop.
struct GroceriesView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<GroceryRecord> { $0.deletedAt == nil }, sort: \GroceryRecord.addedAt)
    private var records: [GroceryRecord]
    @Query private var plans: [PlanRecord]
    @State private var editing: GroceryLine?
    @State private var isShoppingForWeek = false
    @State private var isClearing = false

    init() {
        let today = Day().text
        _plans = Query(filter: #Predicate { $0.deletedAt == nil && $0.dayText >= today && !$0.hasGroceries })
    }

    var body: some View {
        let lines = GroceryLine.lines(records.map(\.item))
        let left = lines.filter { !$0.isChecked }
        let basket = lines.filter(\.isChecked)
        NavigationStack {
            List {
                Group {
                    if left.isEmpty { empty(hasBasket: !basket.isEmpty) } else if !toShop.isEmpty { weekButton }
                    ForEach(Aisle.allCases, id: \.self) { aisle in
                        let here = left.filter { $0.aisle == aisle }
                        if !here.isEmpty {
                            SectionTitle("\(aisle.title)").padding(.top, 18).padding(.bottom, 4)
                            ForEach(here) { row($0) }
                        }
                    }
                    if !basket.isEmpty {
                        HStack {
                            SectionTitle("In the basket")
                            Button("Clear") { isClearing = true }.type(.button).buttonStyle(.plain)
                                .frame(minWidth: 44, minHeight: 44)
                                .confirmationDialog(
                                    "Clear the basket?",
                                    isPresented: $isClearing,
                                    titleVisibility: .visible
                                ) {
                                    Button("Clear", role: .destructive) { remove(basket) }
                                } message: {
                                    Text("What you still need stays on the list.")
                                }
                        }
                        .foregroundStyle(Color.ink)
                        .padding(.top, 22)
                        ForEach(basket) { row($0) }
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: Space.margin, bottom: 0, trailing: Space.margin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.ground)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) { AddBar() }
            .navigationTitle("Groceries")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if !left.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: Self.text(left)) }
                }
            }
        }
        .sheet(item: $editing) { EditGrocerySheet(line: $0) }
        .sheet(isPresented: $isShoppingForWeek) { AddGroceriesSheet(plans: toShop) }
    }

    private func row(_ line: GroceryLine) -> some View {
        GroceryRow(
            name: line.name,
            amount: line.amount,
            detail: line.recipes.isEmpty ? nil : line.recipes.formatted(.list(type: .and)),
            isChecked: line.isChecked,
            isStruck: line.isChecked
        ) {
            withAnimation(.easeInOut(duration: 0.25)) {
                _ = model.save { try model.library.checkGroceries(line.items.map(\.id), !line.isChecked) }
            }
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = line }
            Menu("Move to", systemImage: "arrow.turn.down.right") {
                ForEach(Aisle.allCases.filter { $0 != line.aisle }, id: \.self) { aisle in
                    Button(aisle.title) {
                        withAnimation {
                            _ = model.save { try model.library.moveGroceries(line.items.map(\.id), to: aisle) }
                        }
                    }
                }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { remove([line]) }
        }
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { remove([line]) }
            Button("Edit", systemImage: "pencil") { editing = line }.tint(Color.action)
        }
    }

    private func remove(_ lines: [GroceryLine]) {
        withAnimation {
            _ = model.save { try model.library.removeGroceries(lines.flatMap(\.items).map(\.id)) }
        }
    }

    // MARK: - The week

    /// Planned meals whose ingredients aren't on the list yet.
    private var toShop: [PlanRecord] { plans.shoppable(in: model.library) }

    private var weekButton: some View {
        Button("Add what the week needs", systemImage: "calendar") { isShoppingForWeek = true }
            .buttonStyle(.secondaryFill)
            .padding(.top, 8)
    }

    private func empty(hasBasket: Bool) -> some View {
        Message(
            title: hasBasket ? "That’s everything" : "Nothing to buy",
            text: hasBasket
                ? "Clear the basket when you’re home."
                : "Type what you need below, or tap Add to groceries on a recipe. The same thing for two recipes is added up."
        ) {
            if !toShop.isEmpty {
                weekButton
            } else if !hasBasket {
                Button("Plan the week", systemImage: "calendar") {
                    model.mealsPage = .week
                    model.section = .meals
                }
                .buttonStyle(.secondaryFill).padding(.top, 8)
            }
        }
        .padding(.top, 8)
    }

    /// The list as words, to send to whoever is at the shop.
    private static func text(_ lines: [GroceryLine]) -> String {
        Aisle.allCases.compactMap { aisle in
            let here = lines.filter { $0.aisle == aisle }
            guard !here.isEmpty else { return nil }
            let rows = here.map { "- " + [$0.amount, $0.name].filter { !$0.isEmpty }.joined(separator: " ") }
            return ([String(localized: aisle.title)] + rows).joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }
}

/// The whole row ticks it, for a thumb and a shopping cart.
struct GroceryRow: View {
    var name: String
    var amount: String
    var detail: String?
    var isChecked: Bool
    /// Ticked and done with, not ticked to be added.
    var isStruck = false
    var toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // "2 cups + 1 can" would squeeze the name.
        let isWide = typeSize.isAccessibilitySize || amount.count > 9
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(isChecked && !isStruck ? Color.action : Color.secondaryInk)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).type(.body).strikethrough(isStruck)
                    if isWide, !amount.isEmpty { Text(amount).type(.amount) }
                    if let detail {
                        Text(detail).type(.supporting).foregroundStyle(Color.secondaryInk)
                    }
                }
                Spacer(minLength: 8)
                if !isWide, !amount.isEmpty { Text(amount).type(.amount) }
            }
            .foregroundStyle(isStruck ? Color.secondaryInk : Color.ink)
            .multilineTextAlignment(.leading)
            .padding(.vertical, 9)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isChecked)
        .accessibilityLabel([name, amount, detail ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

/// Where Talk is on the other tabs. Stays open, since nobody needs only one thing.
private struct AddBar: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 8) {
            RunningTimer()
            HStack(spacing: 4) {
                TextField("Add something", text: $text, prompt: .hint("Add something"))
                    .type(.body).tint(Color.live)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit { if add() { isTyping = true } }
                    .frame(minHeight: 50)
                if !text.isEmpty {
                    Button("Add", systemImage: "arrow.up.circle.fill") { _ = add() }
                        .labelStyle(.iconOnly).font(.title).foregroundStyle(Color.action)
                        .frame(width: 44, height: 44)
                }
            }
            .padding(.leading, 20).padding(.trailing, 6)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.horizontal, 21)
        .padding(.bottom, 8)
    }

    private func add() -> Bool {
        let items = Grocery.typed(text)
        guard !items.isEmpty else { return false }
        let isSaved = withAnimation { model.save { try model.library.addGroceries(items) } }
        if isSaved { text = "" }
        return isSaved
    }
}

private struct EditGrocerySheet: View {
    var line: GroceryLine

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var amount: String
    @State private var aisle: Aisle

    init(line: GroceryLine) {
        self.line = line
        _name = State(initialValue: line.name)
        _amount = State(initialValue: line.amount)
        _aisle = State(initialValue: line.aisle)
    }

    private var hasEdits: Bool { name != line.name || amount != line.amount || aisle != line.aisle }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormRow(title: "What") {
                        TextField("What", text: $name, prompt: .hint("Tomatoes"))
                            .multilineTextAlignment(.trailing).tint(Color.live)
                    }
                    FormRow(title: "How much") {
                        TextField("How much", text: $amount, prompt: .hint("2 lb"))
                            .multilineTextAlignment(.trailing).tint(Color.live)
                    }
                    FormRow(title: "Aisle") {
                        Menu {
                            Picker("Aisle", selection: $aisle) {
                                ForEach(Aisle.allCases, id: \.self) { Text($0.title) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(aisle.title)
                                Image(systemName: "chevron.up.chevron.down").font(.footnote)
                                    .foregroundStyle(Color.secondaryInk)
                            }
                            .foregroundStyle(Color.ink).frame(minHeight: 44)
                        }
                    }
                    if !line.recipes.isEmpty {
                        SectionTitle("For").padding(.top, 24).padding(.bottom, 4)
                        ForEach(line.items) { item in
                            if let title = item.recipeTitle {
                                AmountRow(
                                    amount: item.amount,
                                    name: title,
                                    // "1 egg yolk", when the line says eggs.
                                    note: item.name.lowercased() == line.name.lowercased() ? nil : item.name,
                                    hasColumn: !line.amount.isEmpty
                                )
                            }
                        }
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(Space.margin)
            }
            .background(Color.ground)
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { DiscardButton(hasEdits: hasEdits) }
                ToolbarItem(placement: .confirmationAction) {
                    SaveButton(action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .protectsEdits(hasEdits)
        }
        .presentationDetents([.medium, .large])
        .presentsMessages()
    }

    private func save() {
        let ids = line.items.map(\.id)
        let isSaved = model.save {
            if name != line.name || amount != line.amount {
                try model.library.rewriteGroceries(ids, as: Grocery(name: name, amount: amount))
            }
            if aisle != line.aisle { try model.library.moveGroceries(ids, to: aisle) }
        }
        if isSaved { dismiss() }
    }
}

extension Aisle {
    var title: LocalizedStringResource {
        switch self {
        case .produce: "Produce"
        case .bakery: "Bakery"
        case .meat: "Meat and fish"
        case .dairy: "Dairy and eggs"
        case .pantry: "Pantry"
        case .spices: "Spices"
        case .frozen: "Frozen"
        case .drinks: "Drinks"
        case .household: "Cleaning and paper"
        case .other: "Everything else"
        }
    }
}

extension [PlanRecord] {
    /// Those that need something bought. Leftovers don't.
    func shoppable(in library: Library) -> [PlanRecord] {
        filter { plan in
            guard !plan.hasGroceries, let recipe = plan.recipeID.flatMap({ library.recipe($0) }) else { return false }
            return recipe.deletedAt == nil && !recipe.content.ingredients.isEmpty
        }
    }
}
