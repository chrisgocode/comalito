import ComalitoKit
import SwiftData
import SwiftUI

/// One post opened: the dish, what can be done with it, and what people said.
struct PostView: View {
    var id: UUID
    /// Starts with the keyboard up, when nobody has said anything yet.
    var isReplying = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<RecipeRecord> { $0.deletedAt == nil }) private var recipes: [RecipeRecord]
    @State private var detail: PostDetail?
    @State private var problem: Problem?
    @State private var answering: Reply?
    /// The reply just sent, to scroll to once it is on the page.
    @State private var said: UUID?
    @State private var sheet: Sheet?
    @State private var asking: Question?
    @FocusState private var isWriting: Bool

    private enum Problem { case gone, offline }

    private enum Sheet: Identifiable {
        case plan(PublicRecipe?, RecipeRecord?)
        case edit(MealRecord)
        case report(person: UUID, name: String, ReportView.Subject)

        var id: String {
            switch self {
            case .plan: "plan"
            case .edit: "edit"
            case .report: "report"
            }
        }
    }

    private enum Question {
        case block(UUID, String)
        case deleteMeal
        case remove(Reply)
    }

    /// Where a reply is on the page.
    private struct Row: Hashable { var id: UUID }

    private var post: Post? { problem == .gone ? nil : model.feed?.post(id) ?? detail?.post }

    var body: some View { ScrollViewReader { page($0) } }

    private func page(_ scroll: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let post {
                    VStack(alignment: .leading, spacing: 0) {
                        summary(post)
                        actions(post).padding(.top, 18)
                        if let likes = likes(post) {
                            Text(likes).type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 12)
                        }
                        if let status = post.status { box(status).padding(.top, 14) }
                    }
                    .padding(.horizontal, Space.margin)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
                    Band()
                    replies(post)
                } else if problem == .gone {
                    Message(title: "It isn’t shown any more", text: "Whoever shared it took it back.") {}
                        .padding(Space.margin)
                } else if problem == .offline {
                    couldNotLoad.padding(Space.margin)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .foregroundStyle(Color.ink)
        }
        .scrollDismissesKeyboard(.interactively)
        // What somebody answers stays in sight above the keyboard.
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentInsets.bottom
        } action: { old, new in
            if new > old, isWriting, let answering { scroll.scrollTo(Row(id: answering.id), anchor: .bottom) }
        }
        .onChange(of: answering?.id) { _, id in
            if let id { withAnimation { scroll.scrollTo(Row(id: id), anchor: .bottom) } }
        }
        .onChange(of: detail?.replies.count) {
            guard let sent = said else { return }
            said = nil
            withAnimation { scroll.scrollTo(Row(id: sent), anchor: .bottom) }
        }
        .background(Color.ground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let post {
                ReplyBar(post: post, answering: $answering, isWriting: $isWriting) {
                    said = $0
                    await load()
                }
            }
        }
        .refreshable { await load() }
        .task {
            await load()
            if isReplying, detail?.replies.isEmpty == true { isWriting = true }
        }
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { sheet in
            switch sheet {
            case .plan(let theirs, let mine):
                PlanDaySheet(title: mine?.title ?? theirs?.content.title ?? "", servings: nil) {
                    try mine ?? theirs.flatMap { try model.copy($0) }
                }
            case .edit(let meal): MealEditor(meal: meal, recipe: nil)
            case .report(let person, let name, let subject): ReportView(person: person, name: name, about: subject)
            }
        }
        .confirmationDialog(
            questionTitle,
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible,
            presenting: asking
        ) { question in
            answer(question)
        } message: { question in
            switch question {
            case .block:
                Text("You won’t see each other’s meals, recipes or replies. Recipes you already made yours stay.")
            case .deleteMeal: Text("Its photo and the replies are deleted too. The recipe stays.")
            case .remove: Text("What people answered to it goes too.")
            }
        }
    }

    // MARK: - Loading

    private func load() async {
        do {
            let latest = try await model.session.api.post(id)
            detail = latest
            problem = nil
            model.feed?.learn(latest.post)
        } catch let error as ServerError where error.status == 404 {
            problem = .gone
            model.feed?.forget(id)
        } catch {
            if !Task.isCancelled, detail == nil { problem = .offline }
        }
    }

    // MARK: - The dish

    @ViewBuilder private func summary(_ post: Post) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout =
            isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        layout {
            PostPicture(post: post, diameter: isLarge ? 200 : 132)
            VStack(alignment: .leading, spacing: 6) {
                Text(dish: post.title).type(.draftName).accessibilityAddTraits(.isHeader)
                if let line = post.line {
                    Text(line).type(.body).foregroundStyle(Color.secondaryInk)
                }
                seeRecipe(post)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// This person's own, one from the cookbook at home, or the copy they made.
    private var mine: RecipeRecord? {
        guard let detail else { return nil }
        return recipes.first { $0.id == detail.recipeId || $0.id == detail.recipe?.recipeId }
            ?? recipes.first { $0.forkedRecipeID != nil && $0.forkedRecipeID == detail.recipe?.recipeId }
    }

    @ViewBuilder private func seeRecipe(_ post: Post) -> some View {
        if let theirs = detail?.recipe, mine == nil {
            NavigationLink(value: theirs) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("See the recipe").type(.button)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func actions(_ post: Post) -> some View {
        if mine == nil, detail?.recipe == nil {
            // With no recipe there is nothing else to do, and a heart alone looks lost.
            Button {
                model.like(post, !post.liked)
            } label: {
                HStack(spacing: 8) {
                    LikeIcon(isLiked: post.liked)
                    Text(post.liked ? "Liked" : "Like")
                }
            }
            .buttonStyle(.secondaryFill)
            .accessibilityAddTraits(post.liked ? .isSelected : [])
        } else {
            recipeActions(post)
        }
    }

    private func recipeActions(_ post: Post) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            // One above the other when the words are large.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { recipeButtons }
                VStack(alignment: .leading, spacing: 10) { recipeButtons }
            }
            Spacer(minLength: 0)
            Button {
                model.like(post, !post.liked)
            } label: {
                LikeIcon(isLiked: post.liked).font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 44, height: 44)
                    .background(Color.fill, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.liked ? "Liked" : "Like")
            .accessibilityAddTraits(post.liked ? .isSelected : [])
        }
    }

    @ViewBuilder private var recipeButtons: some View {
        if let mine {
            NavigationLink(value: mine) { Text("Open the recipe") }.buttonStyle(.secondaryFill)
            plan(nil, mine)
        } else if let theirs = detail?.recipe {
            Button("Make it mine") { model.makeItMine(theirs) }.buttonStyle(SmallActionStyle())
            plan(theirs, nil)
        }
    }

    private func plan(_ theirs: PublicRecipe?, _ mine: RecipeRecord?) -> some View {
        Button("Plan it") {
            if mine != nil {
                sheet = .plan(nil, mine)
            } else {
                model.signedIn(for: .makeItMine) { sheet = .plan(theirs, nil) }
            }
        }
        .buttonStyle(.secondaryFill)
    }

    /// "Beto, Luz and 2 others like this"
    private func likes(_ post: Post) -> String? {
        guard let detail else { return nil }
        var names = detail.likers
        let more = detail.otherLikes - names.count
        if post.liked { names.insert(String(localized: "You"), at: 0) }
        guard !names.isEmpty || more > 0 else { return nil }
        if more > 0 {
            names.append(
                names.isEmpty
                    ? (more == 1 ? String(localized: "1 person") : String(localized: "\(more) people"))
                    : (more == 1 ? String(localized: "1 other") : String(localized: "\(more) others"))
            )
        }
        let isOne = names.count == 1 && !post.liked && more <= 1
        let list = names.formatted(.list(type: .and))
        return isOne ? String(localized: "\(list) likes this") : String(localized: "\(list) like this")
    }

    private func box(_ status: Post.Status) -> some View {
        StatusBox(icon: status.icon, title: status.title, text: status.text) {
            if case .refused = model.library.meal(id)?.sharing { editButton }
        }
    }

    @ViewBuilder private var editButton: some View {
        if let meal = model.library.meal(id) {
            Button("Edit") { sheet = .edit(meal) }.buttonStyle(.box).padding(.top, 8)
        }
    }

    // MARK: - Replies

    @ViewBuilder private func replies(_ post: Post) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let detail {
                Text(detail.replies.isEmpty ? String(localized: "No replies yet") : detail.replies.count.replies)
                    .type(.section).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
                let first = detail.replies.filter { $0.answersId == nil }
                let answers = Dictionary(grouping: detail.replies, by: \.answersId)
                ForEach(first) { reply in
                    if reply.id != first.first?.id { Rectangle().fill(Color.line).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 18) {
                        row(reply, on: post)
                        ForEach(answers[reply.id] ?? []) { answer in
                            row(answer, on: post)
                                .padding(.leading, 18)
                                .overlay(alignment: .leading) { Rectangle().fill(Color.line).frame(width: 3) }
                        }
                    }
                    .padding(.vertical, 16)
                }
            } else if problem == .offline {
                couldNotLoad
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .environment(\.photos, model.feed?.photos(ofRepliesTo: id, detail?.replies ?? []) ?? PhotoLoader())
        .padding(.horizontal, Space.margin)
        .padding(.vertical, 22)
    }

    private var couldNotLoad: some View {
        StatusBox(icon: "wifi.slash", title: "Couldn’t load it", text: "Check your connection.") {
            Button("Try again") {
                problem = nil
                Task { await load() }
            }
            .buttonStyle(.box).padding(.top, 8)
        }
    }

    private func row(_ reply: Reply, on post: Post) -> some View {
        let name = reply.name(for: model.session.account?.userID)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).type(.button)
                    Text(reply.date.ago.capitalizedFirst).type(.supporting).foregroundStyle(Color.secondaryInk)
                }
                if !reply.text.isEmpty { Text(reply.text).type(.reading) }
                if let photo = reply.photoId {
                    Plate(photoID: photo, crop: reply.crop, rim: .steel, diameter: 200).padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
            .accessibilityHint(reply.photoId == nil ? "" : "With a photo")
            .contextMenu { menu(reply, name, on: post) }
            Button("Reply to \(name)", systemImage: "bubble.left") {
                answering = reply
                isWriting = true
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(Color.secondaryInk)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .padding(.top, -10).padding(.trailing, -12)
            .buttonStyle(.plain)
        }
        .id(Row(id: reply.id))
    }

    @ViewBuilder private func menu(_ reply: Reply, _ name: String, on post: Post) -> some View {
        if reply.canRemove {
            Button("Remove", systemImage: "trash", role: .destructive) { asking = .remove(reply) }
        }
        if reply.authorId != model.session.account?.userID {
            Button("Report", systemImage: "flag", role: .destructive) {
                sheet = .report(person: reply.authorId, name: name, .reply(reply.id, post: post.id))
            }
            Button("Block \(name)", systemImage: "nosign", role: .destructive) {
                asking = .block(reply.authorId, name)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let post {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(post.byline).type(.button)
                    Text(post.happened.capitalizedFirst).font(.footnote).foregroundStyle(Color.secondaryInk)
                }
                .lineLimit(1)
                .foregroundStyle(Color.ink)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarTrailing) { more(post) }
        }
    }

    @ViewBuilder private func more(_ post: Post) -> some View {
        let name = post.byline
        if post.author.id != model.session.account?.userID {
            Menu("More", systemImage: "ellipsis") {
                if post.author.handle != nil {
                    NavigationLink(value: Destination.person(post.author.id)) {
                        Label("\(name)’s recipes", systemImage: "person")
                    }
                }
                Divider()
                Button("Report", systemImage: "flag", role: .destructive) {
                    let subject: ReportView.Subject = post.kind == .meal ? .meal(post.id) : .recipe(post.id)
                    sheet = .report(person: post.author.id, name: name, subject)
                }
                Button("Block \(name)", systemImage: "nosign", role: .destructive) {
                    asking = .block(post.author.id, name)
                }
            }
        } else if let meal = model.library.meal(id) {
            Menu("More", systemImage: "ellipsis") {
                Button("Edit", systemImage: "pencil") { sheet = .edit(meal) }
                Button("Delete", systemImage: "trash", role: .destructive) { asking = .deleteMeal }
            }
        }
    }

    private var questionTitle: LocalizedStringKey {
        switch asking {
        case .block(_, let name): "Block \(name)?"
        case .deleteMeal: "Delete this meal?"
        case .remove: "Remove this reply?"
        case nil: ""
        }
    }

    @ViewBuilder private func answer(_ question: Question) -> some View {
        switch question {
        case .block(let person, _):
            Button("Block", role: .destructive) {
                Task {
                    guard await model.block(person) else { return }
                    if person == post?.author.id { dismiss() } else { await load() }
                }
            }
        case .deleteMeal:
            Button("Delete meal", role: .destructive) {
                guard model.save({ try model.library.deleteMeal(id) }) else { return }
                model.feed?.forget(id)
                dismiss()
            }
        case .remove(let reply):
            Button("Remove", role: .destructive) {
                Task {
                    do {
                        try await model.session.api.removeReply(reply.id, from: id)
                        await load()
                    } catch {
                        model.problem = "That didn’t work. Check your connection and try again."
                    }
                }
            }
        }
    }
}

extension Reply {
    func name(for me: UUID?) -> String {
        authorId == me ? String(localized: "You") : authorName ?? String(localized: "Someone")
    }
}

/// Where somebody answers, with words or with their own plate.
private struct ReplyBar: View {
    var post: Post
    @Binding var answering: Reply?
    var isWriting: FocusState<Bool>.Binding
    var sent: (UUID) async -> Void

    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var photo: PhotoFiles.Prepared?
    @State private var picture: UIImage?
    @State private var source: PhotoSource?
    /// The same until it was sent, so trying again never says it twice.
    @State private var id = UUID()
    @State private var photoID = UUID()
    @State private var isSending = false
    @State private var isReadingPhoto = false

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEmpty: Bool { words.isEmpty && photo == nil }

    private var placeholder: LocalizedStringKey {
        if let answering { return "Reply to \(answering.name(for: model.session.account?.userID))" }
        return post.author.id == model.session.account?.userID ? "Say something" : "Reply to \(post.byline)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let picture, let photo {
                CroppedPhoto(image: picture, crop: photo.crop, diameter: 84)
                    .overlay(alignment: .topTrailing) {
                        Button("Remove photo", systemImage: "xmark.circle.fill") { drop() }
                            .labelStyle(.iconOnly).font(.title2)
                            .foregroundStyle(Color.onAction, Color.action)
                            .frame(width: 44, height: 44).padding(-12)
                    }
                    .accessibilityElement(children: .contain)
            }
            HStack(alignment: .bottom, spacing: 10) {
                HStack(alignment: .bottom, spacing: 0) {
                    TextField(text: $text, prompt: .hint(placeholder), axis: .vertical) { Text(placeholder) }
                        .type(.body).tint(Color.live).lineLimit(1...5)
                        .focused(isWriting)
                        .padding(.vertical, 13).padding(.leading, 18)
                        .padding(.trailing, answering == nil ? 18 : 0)
                    if answering != nil {
                        Button("Reply to everyone", systemImage: "xmark") { answering = nil }
                            .labelStyle(.iconOnly).font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.secondaryInk)
                            .frame(width: 44, height: 48).contentShape(.rect)
                    }
                    if !words.isEmpty, photo == nil {
                        Menu {
                            PhotoChoices(source: $source)
                        } label: {
                            Image(systemName: "camera").frame(width: 44, height: 48).contentShape(.rect)
                        }
                        .accessibilityLabel("Add a photo")
                    }
                }
                .background(Color.fill, in: .rect(cornerRadius: 24))
                if isEmpty {
                    Menu {
                        PhotoChoices(source: $source)
                    } label: {
                        round { Image(systemName: "camera") }
                    }
                    .accessibilityLabel("Reply with your plate")
                } else {
                    Button {
                        send()
                    } label: {
                        round { Image(systemName: "arrow.up").fontWeight(.semibold) }
                    }
                    .accessibilityLabel("Send")
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.ink)
        .disabled(isSending || isReadingPhoto)
        .padding(.horizontal, Space.margin)
        .padding(.vertical, 10)
        .background(Color.ground)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 0.5) }
        .takesPhotos(from: $source, use: read)
    }

    private func round(@ViewBuilder icon: () -> some View) -> some View {
        Group { if isSending || isReadingPhoto { ProgressView().tint(Color.onAction) } else { icon() } }
            .font(.title3)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(Color.onAction)
            .frame(width: 48, height: 48)
            .background(Color.action, in: .circle)
            .contentShape(.circle)
    }

    private func drop() {
        photo = nil
        picture = nil
        photoID = UUID()
    }

    private func read(_ load: @escaping () async throws -> Data?) {
        isReadingPhoto = true
        Task {
            defer { isReadingPhoto = false }
            do {
                guard let data = try await load() else { throw PhotoFiles.Failure.unreadable }
                let prepared = try await PhotoFiles.prepare(data)
                photoID = UUID()
                photo = prepared
                picture = UIImage(data: prepared.small)
            } catch {
                model.problem = "That photo couldn’t be opened. Try another one."
            }
        }
    }

    private func send() {
        let reply = NewReply(
            id: id,
            text: words,
            answers: answering?.id,
            photoId: photo == nil ? nil : photoID,
            crop: photo?.crop
        )
        // Before the field is disabled, or the keyboard comes back with it.
        isWriting.wrappedValue = false
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await model.session.api.send(reply, to: post.id, photo: photo)
                text = ""
                drop()
                id = UUID()
                answering = nil
                await sent(reply.id)
            } catch let error as ServerError where error.code == "profile_needed" {
                // People outside their home see a name with it.
                model.signedIn(for: .reply, needsProfile: true) { send() }
            } catch {
                model.problem = Self.problem((error as? ServerError)?.code)
            }
        }
    }

    private static func problem(_ code: String?) -> LocalizedStringKey {
        switch code {
        case "contact_details": "It has a phone number, address or email in it, and people you don’t know can read it."
        case "unsafe_text": "Some of the words can’t be shown here. Change them and try again."
        case "unsafe_photo": "This photo can’t be shown here. Try another one."
        case "not_found": "It isn’t shown any more, or what you answered was removed."
        case "slow_down": "That’s a lot at once. Wait a minute and try again."
        case "too_many_replies": "There’s no room for more replies here."
        default: "It couldn’t be sent. Check your connection and try again."
        }
    }
}
