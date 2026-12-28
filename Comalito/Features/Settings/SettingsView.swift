import ComalitoKit
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query(sort: \MemoRecord.createdAt, order: .reverse) private var memos: [MemoRecord]
    @State private var export: Export?
    @State private var isExporting = false
    @State private var isEditingProfile = false
    @State private var isSigningOut = false
    @State private var isDeleting = false
    @State private var isWorking = false

    private struct Export: Identifiable {
        var url: URL
        var id: URL { url }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let account = model.session.account {
                    SectionTitle("Account").padding(.top, 8)
                    row("Name and handle", value: account.handle.map { "@\($0)" } ?? "") { isEditingProfile = true }
                    NavigationLink {
                        BlockedView()
                    } label: {
                        LinkRow(title: "Blocked people")
                    }.buttonStyle(.plain)
                    Button {
                        isSigningOut = true
                    } label: {
                        LinkRow(title: "Sign out", icon: nil)
                    }.buttonStyle(.plain)
                        .confirmationDialog("Sign out?", isPresented: $isSigningOut, titleVisibility: .visible) {
                            Button("Sign out") { signOut() }
                        } message: {
                            Text("Your recipes are put away until you sign in again.")
                        }
                }
                SectionTitle("Your data").padding(.top, 28)
                Button(action: makeExport) {
                    LinkRow(title: "Export everything", value: isExporting ? String(localized: "Preparing") : "")
                }
                .buttonStyle(.plain).disabled(isExporting)
                NavigationLink {
                    RecordingsView()
                } label: {
                    LinkRow(title: "Recordings", value: recordingsSize)
                }.buttonStyle(.plain)
                Menu {
                    Button("Comal’s server") {
                        if !model.usesServer { model.signIn = .init(reason: .betterRecipes) }
                    }
                    Button("This iPhone") { model.sendsWords = false }
                } label: {
                    LinkRow(
                        title: "Who writes your recipes",
                        value: model.usesServer
                            ? String(localized: "Comal’s server") : String(localized: "This iPhone"),
                        icon: "chevron.up.chevron.down"
                    )
                }
                Text(
                    "The server follows long stories better. It gets only the words of a recording, photo, video or page, and doesn’t keep them. Without a connection your iPhone writes the recipe."
                )
                .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 8)
                Menu {
                    Button("Work it out from pictures") {
                        model.signedIn(for: .sendPictures) { model.sendsPictures = true }
                    }
                    Button("Ask first") { model.sendsPictures = false }
                } label: {
                    LinkRow(
                        title: "Videos without a recipe",
                        value: looksAtVideos ? String(localized: "Work it out") : String(localized: "Ask first"),
                        icon: "chevron.up.chevron.down"
                    )
                }
                .padding(.top, 12)
                Text(
                    "When nobody tells the recipe, up to 32 pictures from the video and its words go to Comal’s server, which works out a recipe. It doesn’t keep them."
                )
                .type(.supporting).foregroundStyle(Color.secondaryInk).padding(.top, 8)
                SectionTitle("Contact").padding(.top, 28)
                row("Write to us") { openURL(model.session.api.baseURL.appending(path: "support")) }
                row("Privacy") { openURL(model.session.api.baseURL.appending(path: "privacy")) }
                if model.session.account != nil { deleteAccount }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 32)
        }
        .background(Color.ground)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isWorking)
        .overlay { if isWorking { ProgressView() } }
        .sheet(item: $export) { export in ShareSheet(url: export.url) }
        .sheet(isPresented: $isEditingProfile) { NavigationStack { ProfileEditor { isEditingProfile = false } } }
    }

    private func row(_ title: LocalizedStringKey, value: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) { LinkRow(title: title, value: value) }.buttonStyle(.plain)
    }

    private var deleteAccount: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Delete account") { isDeleting = true }
                .confirmationDialog("Delete your account?", isPresented: $isDeleting, titleVisibility: .visible) {
                    Button("Delete account", role: .destructive) { delete() }
                } message: {
                    if let home = model.library.household {
                        Text(
                            "Your name, handle and public recipes are deleted for good, and so is what you showed and said to others. You leave \(home.name). Whoever is left keeps the recipes in our cookbook. Yours, your meals and recordings stay on this iPhone, but no longer on your other devices."
                        )
                    } else {
                        Text(
                            "Your name, handle and public recipes are deleted for good, and so is what you showed and said to others. Your recipes, meals and recordings stay on this iPhone, but no longer on your other devices."
                        )
                    }
                }
                .type(.body).foregroundStyle(Color.destructive).frame(minHeight: 48)
            Text(
                "Deletes your name, handle and public recipes, and what you showed and said to others. Your recipes, meals and recordings stay on this iPhone."
            )
            .type(.supporting).foregroundStyle(Color.secondaryInk)
        }
        .padding(.top, 28)
    }

    private var looksAtVideos: Bool { model.sendsPictures && model.isSignedIn }

    private var recordingsSize: String {
        let size = memos.reduce(0) { $0 + model.library.memoSize($1.id) }
        return size == 0 ? String(localized: "None") : size.formatted(.byteCount(style: .file))
    }

    private func makeExport() {
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                export = Export(url: try await model.library.export())
            } catch {
                model.problem = "The export couldn’t be made. Your iPhone may be out of space."
            }
        }
    }

    private func signOut() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.session.signOut()
                model.libraryChanged()
            } catch {
                model.problem = "Couldn’t sign out. Restart Comal and try again."
            }
        }
    }

    private func delete() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.session.deleteAccount()
                model.libraryChanged()
            } catch {
                model.problem = "Your account wasn’t deleted. Check your connection and try again."
            }
        }
    }
}

extension Library {
    func memoSize(_ id: UUID) -> Int { (try? memoURL(id).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
}

/// The system share sheet, for a file that has to be made first.
private struct ShareSheet: UIViewControllerRepresentable {
    var url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct BlockedView: View {
    @Environment(AppModel.self) private var model
    @State private var people: [Post.Author]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let people {
                    if people.isEmpty {
                        Message(title: "Nobody", text: "People you block can’t see your meals, recipes or profile.") {}
                    }
                    ForEach(people) { person in
                        FormRow(title: "\(person.name ?? String(localized: "Someone without a name"))") {
                            Button("Unblock") { unblock(person) }.fontWeight(.semibold)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, Space.margin)
        }
        .background(Color.ground)
        .navigationTitle("Blocked people")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                people = try await model.session.api.blocked()
            } catch {
                if !Task.isCancelled { model.problem = "Couldn’t load this. Check your connection." }
            }
        }
    }

    private func unblock(_ person: Post.Author) {
        Task {
            do {
                try await model.session.api.setBlocked(person.id, false)
                people?.removeAll { $0.id == person.id }
            } catch {
                model.problem = "That didn’t work. Check your connection and try again."
            }
        }
    }
}

private struct RecordingsView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \MemoRecord.createdAt, order: .reverse) private var memos: [MemoRecord]
    @State private var deleting: MemoRecord?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("Recordings are only on this iPhone and in its backups.")
                    .type(.supporting).foregroundStyle(Color.secondaryInk)
                ForEach(memos) { memo in
                    HStack {
                        HearButton(text: title(memo) + ",", time: memo.duration, url: model.library.memoURL(memo.id))
                        Spacer(minLength: 8)
                        Button("Delete", systemImage: "trash") { deleting = memo }
                            .labelStyle(.iconOnly).foregroundStyle(Color.destructive).frame(width: 44, height: 44)
                            .confirmationDialog(
                                "Delete this recording?",
                                isPresented: Binding(get: { deleting == memo }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible
                            ) {
                                Button("Delete recording", role: .destructive) {
                                    model.save { try model.session.memos.discard(memo.id) }
                                }
                            } message: {
                                Text("The recipe stays. The recording can’t be brought back.")
                            }
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Space.margin)
        }
        .background(Color.ground)
        .navigationTitle("Recordings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func title(_ memo: MemoRecord) -> String {
        memo.recipeID.flatMap { model.library.recipe($0)?.title } ?? memo.draft?.content.title.nonEmptyTitle
            ?? memo.createdAt.formatted(date: .abbreviated, time: .omitted)
    }
}
