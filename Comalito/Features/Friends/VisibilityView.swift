import ComalitoKit
import SwiftUI

/// Who can see this. Says exactly what others get before anything is published.
struct VisibilityView: View {
    var recipe: RecipeRecord
    var meals: [MealRecord]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var audience: Audience
    @State private var photo: UUID?
    @State private var isWorking = false

    private enum Audience { case onlyMe, home, anyone }

    init(recipe: RecipeRecord, meals: [MealRecord]) {
        self.recipe = recipe
        self.meals = meals
        _audience = State(
            initialValue: recipe.publication != .onlyMe ? .anyone : recipe.isAtHome ? .home : .onlyMe
        )
        _photo = State(initialValue: Self.livePhoto(recipe, meals))
    }

    /// The meal whose photo is public now.
    private static func livePhoto(_ recipe: RecipeRecord, _ meals: [MealRecord]) -> UUID? {
        recipe.livePhotoID.flatMap { live in meals.first { $0.photoID == live }?.id }
    }

    /// It belongs to whoever wrote the page. The server refuses it too.
    private var page: URL? { recipe.content.link.flatMap(URL.init(string:)) }
    private var isForAnyone: Bool { audience == .anyone }
    private var home: String? { model.library.household?.name }
    /// "Mamá and Beto", also when nobody came yet.
    private var others: String { model.library.othersNames ?? String(localized: "Whoever you invite") }
    private var photos: [MealRecord] { meals.filter { $0.photoID != nil } }
    private var isShared: Bool { recipe.publication != .onlyMe }
    private var isPublic: Bool { recipe.publication == .isPublic || recipe.publication == .hidden }
    /// Whether publishing would change what others see.
    private var hasChanges: Bool {
        !isPublic || recipe.hasUnpublishedChanges || photo != Self.livePhoto(recipe, meals)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(dish: recipe.title).type(.draftName).padding(.bottom, 14)
                    ChoiceRow(
                        title: "Only me",
                        detail: home == nil ? nil : "Not even at home",
                        isChosen: audience == .onlyMe
                    ) { audience = .onlyMe }
                    if home != nil {
                        ChoiceRow(
                            title: "Our cookbook",
                            detail: "\(others) can cook it and change it",
                            isChosen: audience == .home
                        ) { audience = .home }
                    }
                    if page == nil {
                        ChoiceRow(
                            title: "Anyone",
                            detail: home.map { "Also people outside \($0)" } ?? "Including people you don’t know",
                            isChosen: isForAnyone
                        ) { audience = .anyone }
                    }
                    lists.padding(.top, 24)
                    if isForAnyone, !photos.isEmpty { photoPicker }
                    Text(note).type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 22)
                }
                .foregroundStyle(Color.ink)
                .padding(Space.margin)
                .animation(.easeInOut(duration: 0.25), value: audience)
            }
            .background(Color.ground)
            .safeAreaBar(edge: .bottom) { action.padding(.horizontal, Space.margin) }
            .navigationTitle("Who can see this")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentsMessages()
    }

    @ViewBuilder private var lists: some View {
        VStack(alignment: .leading, spacing: 24) {
            switch audience {
            case .anyone:
                list("Anyone can see") {
                    FactRow("eye", "The name, ingredients, steps and notes")
                    if let from = recipe.from { FactRow("eye", "“from \(from)”") }
                    FactRow("eye", "What changed, and why")
                    if photo != nil { FactRow("eye", "The photo you chose") }
                    FactRow("eye", "Your name and @handle")
                }
                list(home == nil ? "Only you can see" : "They can’t see") {
                    FactRow(
                        "lock",
                        photo == nil
                            ? "Your meals: photos, dates, stars and notes"
                            : "Your meals: other photos, dates, stars and notes"
                    )
                    if recipe.memoID != nil { FactRow("lock", "The recording") }
                }
            case .home:
                list("At home they see") {
                    FactRow("book", "The recipe, and every change from now on")
                    FactRow("circle.circle", "The plates you show, with day and name")
                }
                list("Only you see") {
                    FactRow(
                        "lock",
                        recipe.memoID == nil ? "Your stars and your notes" : "The recording, your stars and your notes"
                    )
                    if !recipe.isAtHome { FactRow("lock", "Changes from before you shared it") }
                }
            case .onlyMe:
                list("Only you can see") { FactRow("lock", "Everything about this recipe") }
            }
        }
    }

    private func list(_ title: LocalizedStringKey, @ViewBuilder lines: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            lines()
        }
    }

    private var photoPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("One photo, if you like").padding(.top, 24)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(photos) { meal in
                        let isChosen = photo == meal.id
                        Button {
                            photo = isChosen ? nil : meal.id
                        } label: {
                            Plate(meal, diameter: 84)
                                .padding(4)
                                .overlay { Circle().stroke(isChosen ? Color.action : .clear, lineWidth: 3) }
                                .overlay(alignment: .bottomTrailing) {
                                    if isChosen {
                                        Image(systemName: "checkmark.circle.fill").font(.title2)
                                            .foregroundStyle(Color.onAction, Color.action)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo from \(meal.cookedAt.formatted(date: .long, time: .omitted))")
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
                .padding(2)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private var note: LocalizedStringKey {
        if isForAnyone {
            return
                "Comal checks the recipe first. You can stop at any time, but people who already made it theirs keep their copy."
        }
        if isShared {
            return
                "Nobody new can open it, and its link stops working. People who already made it theirs keep their copy."
        }
        if audience == .onlyMe, recipe.isAtHome {
            return "It leaves our cookbook. \(others) can keep a copy for 30 days."
        }
        if let page {
            return
                "This recipe is from \(RecipeSource.site(of: page) ?? page.absoluteString), so it can’t be published here. Send people the page instead."
        }
        return audience == .home ? "Only you can take it out or delete it." : "This is how every recipe starts."
    }

    @ViewBuilder private var action: some View {
        if isForAnyone {
            if hasChanges {
                Button(action: publish) {
                    if isWorking {
                        ProgressView().tint(Color.onAction)
                    } else {
                        Text(isPublic ? "Publish changes" : "Publish")
                    }
                }
                .buttonStyle(.primary).disabled(isWorking || recipe.isReadOnly)
            }
        } else if isShared {
            Button(action: unpublish) {
                if isWorking {
                    ProgressView().tint(Color.onAction)
                } else {
                    Text(audience == .home ? "Go back to our cookbook" : "Go back to Only me")
                }
            }
            .buttonStyle(.primary).disabled(isWorking)
        } else if recipe.isAtHome != (audience == .home) {
            Button(audience == .home ? "Put in our cookbook" : "Take it out") { if saveAtHome() { dismiss() } }
                .buttonStyle(.primary)
        } else if let page {
            ShareLink(item: page) { Text("Share the page") }.buttonStyle(.primary)
        }
    }

    /// Anyone includes the people at home.
    private func saveAtHome() -> Bool {
        guard home != nil else { return true }
        return model.save { try model.library.setAtHome([recipe.id], audience != .onlyMe) }
    }

    private func publish() {
        // Only ids: signing in opens another library, with its own records.
        let id = recipe.id
        let photo = photo
        let isPublic = isPublic
        model.signedIn(for: .publish, needsProfile: true) {
            isWorking = true
            defer { isWorking = false }
            guard let recipe = model.library.recipe(id), let sync = model.session.sync else { return }
            _ = saveAtHome()
            do {
                try await sync.publish(recipe, meal: photo.flatMap { model.library.meal($0) })
                if model.recipePath.isEmpty { model.recipePath.append(recipe) }
                dismiss()
            } catch {
                model.problem =
                    isPublic
                    ? "Your changes couldn’t be published. Check your connection and try again. People still see it as it was."
                    : "That couldn’t be published. Check your connection and try again. Nobody can see it yet."
            }
        }
    }

    private func unpublish() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.session.sync?.unpublish(recipe)
                if saveAtHome() { dismiss() }
            } catch {
                model.problem = "That didn’t work, so people can still see it. Check your connection and try again."
            }
        }
    }
}

/// The recipe's publishing state, when there is something to say.
struct PublicationBox: View {
    var recipe: RecipeRecord
    var edit: () -> Void
    var publish: () -> Void

    var body: some View {
        switch recipe.publication {
        case .onlyMe: EmptyView()
        case .checking:
            StatusBox(icon: "clock", title: "Being checked", text: "Only you can see it until that’s done.")
        case .isPublic:
            StatusBox(icon: "globe", title: "Public", text: publicText) {
                if recipe.hasUnpublishedChanges {
                    Button("Publish changes", action: publish).buttonStyle(.box).padding(.top, 8)
                }
            }
        case .hidden:
            StatusBox(
                icon: "eye.slash",
                title: "Hidden for now",
                text: "Several people reported it. Only you can see it until someone has looked."
            )
        case .refused(let code):
            StatusBox(icon: "exclamationmark.circle", title: "Not published", text: Self.reason(code)) {
                HStack(spacing: 8) {
                    Button("Edit", action: edit)
                    Button("Publish", action: publish)
                }
                .buttonStyle(.box)
                .padding(.top, 8)
            }
        }
    }

    private var publicText: LocalizedStringKey {
        recipe.hasUnpublishedChanges
            ? "Anyone can see it as it was. Your latest changes are only yours."
            : "Anyone can see this recipe."
    }

    private static func reason(_ code: String) -> LocalizedStringKey {
        switch code {
        case "contact_details": "It has a phone number, address or email in it. Take it out, then publish again."
        case "unsafe_photo": "The photo can’t be public. Choose another one, or none."
        case "unsafe_text": "Some of the words can’t be public. Change them, then publish again."
        default: "Something in it can’t be public. Change it, then publish again."
        }
    }
}
