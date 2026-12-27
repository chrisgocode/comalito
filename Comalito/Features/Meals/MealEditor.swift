import ComalitoKit
import SwiftData
import SwiftUI

/// Adds or edits a meal. "Change for next time" also edits the recipe, with the same Save.
struct MealEditor: View {
    var meal: MealRecord?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }, sort: \RecipeRecord.title) private var recipes:
        [RecipeRecord]
    @State private var entry: Library.MealEntry
    @State private var original: Library.MealEntry
    @State private var photo: PhotoFiles.Prepared?
    @State private var photoImage: UIImage?
    @State private var source: PhotoSource?
    @State private var isAdjusting = false
    @State private var isReadingPhoto = false
    @State private var nextTime: NextTime?

    struct NextTime: Hashable {
        var lineID: UUID
        var amount: String
        var why = ""
    }

    /// `title` and `day` come from a planned meal.
    init(meal: MealRecord?, recipe: RecipeRecord?, title: String = "", day: Day? = nil) {
        self.meal = meal
        var entry = meal.map(Library.MealEntry.init) ?? Library.MealEntry()
        if !title.isEmpty { entry.title = title }
        if let day { entry.cookedAt = day.date }
        if let recipe {
            entry.recipeID = recipe.id
            entry.title = recipe.title
            entry.rim = recipe.content.rim
        }
        _entry = State(initialValue: entry)
        _original = State(initialValue: entry)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    photoSection.padding(.bottom, 18)
                    recipeRow
                    FormRow(title: "Date") {
                        DatePicker("Date", selection: $entry.cookedAt, in: ...Date.now, displayedComponents: .date)
                            .labelsHidden()
                    }
                    audienceSection
                    if hasAudience { SectionTitle("Only for you").padding(.top, 28) }
                    FormRow(title: "Stars") { StarPicker(stars: $entry.stars) }
                    noteField
                    if let recipe, !recipe.isReadOnly, meal == nil { nextTimeSection(recipe) }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Space.margin)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.ground)
            .navigationTitle(meal == nil ? "Add a meal" : "Edit meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { DiscardButton(hasEdits: hasEdits) }
                ToolbarItem(placement: .confirmationAction) {
                    SaveButton(action: save).disabled(isReadingPhoto)
                }
            }
            .protectsEdits(hasEdits)
        }
        .presentsMessages()
        .onAppear(perform: chooseAudience)
        .task { if let id = entry.photoID { photoImage = await model.session.photo(id, .large).flatMap(UIImage.init) } }
        .takesPhotos(from: $source, use: read)
        .sheet(isPresented: $isAdjusting) {
            if let photoImage { CropView(image: photoImage, crop: $entry.crop) }
        }
    }

    private var recipe: RecipeRecord? { entry.recipeID.flatMap { id in recipes.first { $0.id == id } } }

    private var hasEdits: Bool { entry != original || photo != nil || isReadingPhoto || nextTime != nil }

    /// What a meal without a name is called, so a photo alone can be saved.
    private var plainName: String {
        switch Calendar.current.component(.hour, from: entry.cookedAt) {
        case 4..<11: String(localized: "Breakfast")
        case 11..<16: String(localized: "Lunch")
        default: String(localized: "Dinner")
        }
    }

    // MARK: - Photo

    private var photoSection: some View {
        VStack(spacing: 14) {
            Group {
                if let photoImage {
                    CroppedPhoto(image: photoImage, crop: entry.crop ?? .centred, diameter: 250)
                } else {
                    Menu {
                        photoChoices
                    } label: {
                        Plate(rim: entry.rim, diameter: 200).overlay { if isReadingPhoto { ProgressView() } }
                    }
                    .buttonStyle(.plain)
                    // The button below does the same.
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 6)
            HStack(spacing: 10) {
                if photoImage != nil { Button("Adjust") { isAdjusting = true } }
                Menu(photoImage == nil ? "Add a photo" : "Change photo") { photoChoices }
            }
            .buttonStyle(.secondaryFill)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var photoChoices: some View {
        PhotoChoices(source: $source)
        if photoImage != nil {
            Button("Remove photo", systemImage: "trash", role: .destructive) {
                photo = nil
                photoImage = nil
                entry.photoID = nil
                entry.crop = nil
            }
        }
    }

    private func read(_ load: @escaping () async throws -> Data?) {
        isReadingPhoto = true
        Task {
            defer { isReadingPhoto = false }
            do {
                guard let data = try await load() else { throw PhotoFiles.Failure.unreadable }
                let prepared = try await PhotoFiles.prepare(data)
                photo = prepared
                entry.crop = prepared.crop
                photoImage = UIImage(data: prepared.large)
            } catch {
                model.problem = "That photo couldn’t be opened. Try another one."
            }
        }
    }

    // MARK: - Fields

    @ViewBuilder private var recipeRow: some View {
        FormRow(title: "Recipe") {
            Menu {
                Button("None") { entry.recipeID = nil }
                ForEach(recipes) { recipe in
                    Button(recipe.title) {
                        entry.recipeID = recipe.id
                        entry.title = recipe.title
                        entry.rim = recipe.content.rim
                        nextTime = nil
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(recipe?.title ?? String(localized: "None")).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.secondaryInk)
                }
                .foregroundStyle(Color.ink)
                .frame(minHeight: 44)
            }
        }
        if recipe == nil {
            FormRow(title: "What was it?") {
                TextField("What was it?", text: $entry.title, prompt: .hint("\(plainName)"))
                    .multilineTextAlignment(.trailing).tint(Color.live)
            }
        }
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Note").type(.supporting).foregroundStyle(Color.secondaryInk)
            TextField("How did it turn out?", text: $entry.note, prompt: .hint("How did it turn out?"), axis: .vertical)
                .type(.body).tint(Color.live)
            Rectangle().fill(Color.line).frame(height: 0.5).padding(.top, 8)
        }
        .padding(.top, 12)
    }

    // MARK: - Who sees it

    /// Without an account nobody else can.
    private var hasAudience: Bool { model.session.account != nil }

    /// A new meal is for the people at home, or for nobody else.
    private func chooseAudience() {
        guard meal == nil, hasAudience, entry.audience == nil else { return }
        entry.audience = model.library.household != nil && showsPlates ? .home : .onlyMe
        original.audience = entry.audience
    }

    /// For a meal from before this could be chosen, what it amounts to now. It stays that way until something is chosen.
    private var audience: MealAudience {
        if let chosen = entry.audience { return chosen }
        guard let meal, !meal.isHiddenAtHome, recipe?.isAtHome == true, showsPlates else { return .onlyMe }
        return .home
    }

    private var showsPlates: Bool { model.library.me.flatMap(model.library.person)?.showsPlates ?? false }

    @ViewBuilder private var audienceSection: some View {
        if hasAudience {
            SectionTitle("Who sees this plate").padding(.top, 28).padding(.bottom, 6)
            VStack(spacing: 0) {
                ChoiceRow(title: "Only me", isChosen: audience == .onlyMe) { entry.audience = .onlyMe }
                if let home = model.library.household {
                    ChoiceRow(
                        title: "\(home.name)",
                        detail: "\(model.library.othersNames ?? String(localized: "Whoever you invite"))",
                        isChosen: audience == .home
                    ) { entry.audience = .home }
                }
                ChoiceRow(
                    title: "People who follow me",
                    detail: model.library.household == nil
                        ? "Anyone can follow you. Comal checks it first."
                        : "And everyone at home. Anyone can follow you. Comal checks it first.",
                    isChosen: audience == .followers,
                    choose: showFollowers
                )
            }
            // The boxes reach past the text, which lines up with the fields.
            .padding(.horizontal, -14)
            if audience != .onlyMe {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Say something about it").type(.supporting).foregroundStyle(Color.secondaryInk)
                    TextField(
                        "Say something about it",
                        text: $entry.caption,
                        prompt: .hint("We made enough for everyone"),
                        axis: .vertical
                    )
                    .type(.body).tint(Color.live)
                    .onChange(of: entry.caption) { _, new in
                        // As much as the server keeps.
                        if new.count > 300 { entry.caption = String(new.prefix(300)) }
                        // An older meal is shown to somebody only once that was chosen.
                        if entry.audience == nil { entry.audience = audience }
                    }
                    Rectangle().fill(Color.line).frame(height: 0.5).padding(.top, 8)
                }
                .padding(.top, 14)
            }
        }
    }

    /// They see a name with it, so there has to be one.
    private func showFollowers() {
        if model.session.account?.hasProfile == true { return entry.audience = .followers }
        guard model.isSignedIn else {
            // Signing in opens the library again, which would close this and lose what was entered.
            return model.problem = "You’re signed out. Save this first, then sign in and edit it."
        }
        model.signedIn(for: .showMeal, needsProfile: true) { entry.audience = .followers }
    }

    // MARK: - Next time

    @ViewBuilder private func nextTimeSection(_ recipe: RecipeRecord) -> some View {
        let lines = recipe.content.ingredients
        if let next = nextTime, let line = lines.first(where: { $0.id == next.lineID }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Change for next time").type(.body)
                    Spacer()
                    Button("Remove") { nextTime = nil }.type(.button)
                }
                .frame(minHeight: 48)
                if let change = change(line, to: next.amount) {
                    ChangeRow(name: change.name, old: change.old, new: change.new, size: 60).padding(.vertical, 8)
                }
                FormRow(title: "Ingredient") {
                    Menu(line.name) {
                        ForEach(lines) { other in
                            Button(other.name) {
                                nextTime = NextTime(lineID: other.id, amount: other.amount, why: next.why)
                            }
                        }
                    }
                }
                FormRow(title: "Amount") {
                    HStack(spacing: 10) {
                        TextField(
                            "Amount",
                            text: Binding(get: { next.amount }, set: { nextTime?.amount = $0 }),
                            prompt: .hint("Amount")
                        )
                        .multilineTextAlignment(.trailing).tint(Color.live)
                        if let amount = Amount(next.amount) {
                            HStack(spacing: 0) {
                                Button("Less", systemImage: "minus") {
                                    nextTime?.amount = amount.stepped(up: false).text
                                }
                                .frame(width: 46, height: 38)
                                Button("More", systemImage: "plus") { nextTime?.amount = amount.stepped(up: true).text }
                                    .frame(width: 46, height: 38)
                            }
                            .labelStyle(.iconOnly)
                            .background(Color.fill, in: .capsule)
                        }
                    }
                }
                FormRow(title: "Why") {
                    TextField(
                        "Too heavy",
                        text: Binding(get: { next.why }, set: { nextTime?.why = $0 }),
                        prompt: .hint("Too heavy")
                    )
                    .multilineTextAlignment(.trailing).tint(Color.live)
                }
                Text("Save adds the meal and changes the recipe.")
                    .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 10)
            }
        } else if let first = lines.first {
            Button {
                nextTime = NextTime(lineID: first.id, amount: first.amount)
            } label: {
                HStack {
                    Text("Change for next time").type(.body)
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                }
                .frame(minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private func change(_ line: Ingredient, to amount: String) -> RecipeChange? {
        var new = line
        new.amount = amount
        return RecipeChange.between(RecipeContent(ingredients: [line]), RecipeContent(ingredients: [new])).first
    }

    // MARK: - Save

    private func save() {
        var changed: (content: RecipeContent, reason: String?)?
        if let next = nextTime, var content = recipe?.content,
            let index = content.ingredients.firstIndex(where: { $0.id == next.lineID })
        {
            content.ingredients[index].amount = next.amount
            changed = (content, next.why)
        }
        if recipe == nil, entry.title.trimmingCharacters(in: .whitespaces).isEmpty { entry.title = plainName }
        let isSaved = model.save {
            if let photo { entry.photoID = try model.library.addPhoto(large: photo.large, small: photo.small) }
            try model.library.saveMeal(meal?.id ?? UUID(), entry, nextTime: changed)
        }
        if isSaved { dismiss() }
    }
}

private struct StarPicker: View {
    @Binding var stars: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    stars = stars == star ? nil : star
                } label: {
                    Star(isGiven: star <= (stars ?? 0))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        // The targets are wider than the stars, which line up with the fields above.
        .padding(.trailing, typeSize.isAccessibilitySize ? 0 : -12)
        .sensoryFeedback(.selection, trigger: stars)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stars")
        .accessibilityValue(stars.map { "\($0)" } ?? String(localized: "None"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: stars = min(5, (stars ?? 0) + 1)
            case .decrement: stars = (stars ?? 0) <= 1 ? nil : (stars ?? 0) - 1
            @unknown default: break
            }
        }
    }
}

/// Moves and zooms the photo behind the round plate.
private struct CropView: View {
    var image: UIImage
    @Binding var crop: PhotoCrop?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PhotoCrop
    @State private var start: PhotoCrop?

    private let diameter: CGFloat = 320

    init(image: UIImage, crop: Binding<PhotoCrop?>) {
        self.image = image
        _crop = crop
        _draft = State(initialValue: crop.wrappedValue ?? .centred)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                CroppedPhoto(image: image, crop: draft, diameter: diameter)
                    .contentShape(.circle)
                    .gesture(drag.simultaneously(with: zoom))
                    .accessibilityLabel("Photo on the plate")
                    .accessibilityZoomAction { action in
                        draft = fitted(draft.x, draft.y, draft.radius * (action.direction == .zoomIn ? 0.85 : 1.18))
                    }
                Text("Drag to move. Pinch to zoom.").type(.supporting).foregroundStyle(Color.secondaryInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveButton(title: "Done") {
                        crop = draft
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var shorter: CGFloat { min(image.size.width, image.size.height) }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                let from = start ?? draft
                start = from
                let points = diameter / (from.radius * 2 * shorter)
                draft = fitted(
                    from.x - value.translation.width / points / image.size.width,
                    from.y - value.translation.height / points / image.size.height,
                    from.radius
                )
            }
            .onEnded { _ in start = nil }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let from = start ?? draft
                start = from
                draft = fitted(from.x, from.y, from.radius / value.magnification)
            }
            .onEnded { _ in start = nil }
    }

    /// Keeps the circle inside the photo.
    private func fitted(_ x: Double, _ y: Double, _ radius: Double) -> PhotoCrop {
        let radius = min(0.5, max(0.12, radius))
        let marginX = radius * shorter / image.size.width
        let marginY = radius * shorter / image.size.height
        return PhotoCrop(x: min(max(x, marginX), 1 - marginX), y: min(max(y, marginY), 1 - marginY), radius: radius)
    }
}
