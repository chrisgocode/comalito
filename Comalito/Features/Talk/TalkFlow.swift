import ComalitoKit
import SwiftUI
import UIKit

/// From talking to a checked recipe. Also continues a recording that was left halfway.
struct TalkFlow: View {
    @Environment(AppModel.self) private var model
    @State private var memoID: UUID?
    /// Goes up with "Talk again", to start with a fresh recorder.
    @State private var attempt = 0

    init(start: AppModel.Talk) {
        if case .memo(let id) = start { _memoID = State(initialValue: id) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let memoID {
                    MemoView(id: memoID) {
                        self.memoID = nil
                        attempt += 1
                    }
                } else {
                    TalkingView(library: model.library) { memoID = $0 }.id(attempt)
                }
            }
            .background(Color.ground)
        }
        .animation(.easeInOut(duration: 0.3), value: memoID)
        .presentsMessages()
        // Signing in from here opens another library, and then this recording again.
        .onChange(of: memoID, initial: true) { model.openMemo = memoID }
        .onDisappear { if model.talk == nil { model.openMemo = nil } }
    }
}

// MARK: - Talking

private struct TalkingView: View {
    var done: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recorder: Recorder
    @State private var isDeleting = false
    @State private var isTyping = false

    init(library: Library, done: @escaping (UUID) -> Void) {
        self.done = done
        _recorder = State(initialValue: Recorder(library: library))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .safeAreaInset(edge: .bottom, spacing: 0) { Stove(heat: heat) { controls } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { cancel } }
            .task { await recorder.start() }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .sheet(isPresented: $isTyping, onDismiss: { dismiss() }) { NavigationStack { RecipeEditor(recipe: nil) } }
    }

    private var cancel: some View {
        Button("Cancel") {
            if recorder.length > 3 { isDeleting = true } else { leave() }
        }
        .confirmationDialog("Delete this recording?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete recording", role: .destructive, action: leave)
        }
    }

    private func leave() {
        Task {
            await recorder.discard()
            dismiss()
        }
    }

    private func finish() {
        let id = recorder.id
        Task {
            // Shows Writing right away; the recording is compressed meanwhile.
            done(id)
            if await !recorder.finish(then: model.write) {
                model.problem = "That couldn’t be saved. Your iPhone may be out of space."
                dismiss()
            }
        }
    }

    private var heat: FlameRing.Heat { recorder.state == .listening ? .voice(recorder.level) : .off }

    @ViewBuilder private var content: some View {
        switch recorder.state {
        case .starting, .listening, .paused:
            LiveWords(transcript: recorder.transcript)
        case .interrupted:
            VStack(alignment: .leading, spacing: 24) {
                Message(
                    title: "Something stopped the recording",
                    text:
                        "The first \(recorder.length.clock) is saved. Keep talking from where you were, or write the recipe from what you have."
                ) {}
                if let transcript = recorder.transcript {
                    Text(
                        verbatim: (transcript.words.count > 18 ? "…" : "")
                            + transcript.words.suffix(18).map(\.text).joined(separator: " ")
                    )
                    .type(.transcript).foregroundStyle(Color.secondaryInk)
                }
            }
            .padding(Space.margin)
        case .microphoneOff:
            Message(
                title: "The microphone is off for Comal",
                text: "Comal can’t hear you until you turn it on. In Settings, tap Comal, then Microphone."
            ) { typeButton }
            .padding(Space.margin)
        case .failed:
            Message(
                title: "The microphone didn’t start",
                text: "Another app may be using it. Close it and try again, or type the recipe."
            ) { typeButton }
            .padding(Space.margin)
        }
    }

    private var typeButton: some View {
        Button("Type", systemImage: "keyboard") { isTyping = true }.buttonStyle(.secondaryFill).padding(.top, 8)
    }

    @ViewBuilder private var controls: some View {
        switch recorder.state {
        case .starting, .listening, .paused:
            VStack(spacing: 8) {
                Text(recorder.length.rounded(.down).clock)
                    .type(.recordingTime).monospacedDigit().foregroundStyle(Color.onIron)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                HStack(spacing: 10) {
                    if recorder.state == .paused {
                        Button("Go on", systemImage: "microphone") { recorder.resume() }.buttonStyle(.iron)
                    } else {
                        Button("Pause", systemImage: "pause.fill") { recorder.pause() }.buttonStyle(.iron)
                    }
                    Button("Done", action: finish).buttonStyle(.ironMain).disabled(recorder.length < 1)
                }
            }
        case .interrupted:
            HStack(spacing: 10) {
                Button("Write the recipe", action: finish).buttonStyle(.iron)
                Button("Keep talking") { recorder.resume() }.buttonStyle(.ironMain)
            }
            .padding(.bottom, 10)
        case .microphoneOff:
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.ironMain)
            .padding(.bottom, 10)
        case .failed:
            Button("Try again", systemImage: "microphone") { Task { await recorder.start() } }
                .buttonStyle(.ironMain)
                .padding(.bottom, 10)
        }
    }
}

/// The words so far, just above the flame. The newest are dark.
private struct LiveWords: View {
    var transcript: Transcript?

    var body: some View {
        ScrollView {
            Group {
                if let words = transcript?.words, !words.isEmpty {
                    let newest = newestCount(words)
                    let older = Text(
                        words.dropLast(newest).map(\.text).joined(separator: " ") + (newest < words.count ? " " : "")
                    )
                    .foregroundStyle(Color.secondaryInk)
                    let latest = Text(words.suffix(newest).map(\.text).joined(separator: " "))
                        .fontWeight(.medium).foregroundStyle(Color.ink)
                    let caret = Text(verbatim: "\u{2009}|").fontWeight(.light).foregroundStyle(Color.live)
                    Text("\(older)\(latest)\(caret)")
                } else {
                    Text("Start with the name of the dish, then what goes in.").foregroundStyle(Color.secondaryInk)
                }
            }
            .type(.transcript)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, 18)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.hidden)
        // Speaking over someone would end up in the recording.
        .accessibilityHidden(true)
    }

    /// The sentence being said, or the last few words of a long one.
    private func newestCount(_ words: [Transcript.Word]) -> Int {
        let ends = words.dropLast().lastIndex { $0.text.hasSuffix(".") || $0.text.hasSuffix("?") }
        return min(12, words.count - (ends.map { $0 + 1 } ?? 0))
    }
}

/// The comal at the bottom of the screen, with its flame.
struct Stove<Controls: View>: View {
    var heat: FlameRing.Heat
    @ViewBuilder var controls: Controls

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false

    var body: some View {
        controls
            .frame(maxWidth: .infinity)
            .frame(height: 232, alignment: .bottom)
            .padding(.bottom, 18)
            .background {
                GeometryReader { area in
                    ZStack {
                        FlameRing(heat: heat, radius: 252, spread: 52, jets: 28).frame(width: 640, height: 640)
                        Iron(diameter: 504)
                    }
                    .position(x: area.size.width / 2, y: area.size.height + 46)
                    .offset(y: isUp || reduceMotion ? 0 : 200)
                }
                .ignoresSafeArea(edges: .bottom)
            }
            .onAppear { withAnimation(.spring(duration: 0.5)) { isUp = true } }
    }
}

// MARK: - After talking

/// One recording, at whatever stage it is.
private struct MemoView: View {
    var id: UUID
    var talkAgain: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isTyping = false

    var body: some View {
        let memo = model.library.memo(id)
        Group {
            if let memo, memo.stage == .drafted || memo.stage == .reviewed {
                DraftView(memo: memo)
            } else if let memo, let problem = memo.problem {
                switch problem {
                case .nothingHeard: nothingHeard(memo)
                case .needsPictures: NeedsPicturesView(memo: memo)
                case .cannotWrite, .appleIntelligenceOff, .waitingForWriter, .writingFailed:
                    CannotWriteView(memo: memo, problem: problem)
                case .cannotOpen: cannotOpen(memo)
                case .waitingForSpeechModel: waiting
                }
            } else if model.session.memos.paused.contains(id) {
                paused(memo)
            } else {
                WritingView(id: id, memo: memo, work: model.session.memos.work[id], url: model.library.memoURL(id))
            }
        }
        .sheet(isPresented: $isTyping, onDismiss: { dismiss() }) { NavigationStack { RecipeEditor(recipe: nil) } }
    }

    private func nothingHeard(_ memo: MemoRecord) -> some View {
        ScrollView {
            nothingHeardWords(memo)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Stove(heat: .off) {
                Group {
                    if memo.isRecording {
                        Button("Talk", systemImage: "microphone") {
                            if model.save({ try model.session.memos.discard(id) }) { talkAgain() }
                        }
                    } else {
                        writeYourself
                    }
                }
                .buttonStyle(.ironMain).padding(.bottom, 10)
            }
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { DeleteMemoButton(id: id) } }
    }

    private func nothingHeardWords(_ memo: MemoRecord) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Message(title: memo.nothingFound, text: memo.nothingFoundAdvice) {}
            if memo.source?.kind == .link {
                HStack(spacing: 8) {
                    PageLink(source: memo.source)
                    Button("Try again") { model.write(id) }
                }
                .buttonStyle(.secondaryFill)
            }
            if let words = memo.transcript?.text, !words.isEmpty {
                // All of them, so it is clear what Comal had to go on.
                Text("“\(words.trimmingCharacters(in: .whitespacesAndNewlines))”")
                    .type(.body).foregroundStyle(Color.secondaryInk)
            }
            if memo.hasSound {
                HearButton(
                    text: String(localized: "Hear the recording,"),
                    time: memo.duration,
                    url: model.library.memoURL(id)
                )
            }
            if memo.isRecording {
                Button("Type", systemImage: "keyboard") { isTyping = true }.buttonStyle(.secondaryFill)
            }
        }
        .padding(Space.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var writeYourself: some View {
        Button("Write it yourself") { model.save { try model.session.memos.writeByHand(id) } }
    }

    /// Many pages only open for people who signed in there.
    private func cannotOpen(_ memo: MemoRecord) -> some View {
        Message(
            title: "That page didn’t open",
            text:
                "It may need an account, or be gone. Open it yourself and share a screenshot of the recipe with Comal, or write it beside the page."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                PageLink(source: memo.source).buttonStyle(.secondaryFill)
                Button("Try again") { model.write(id) }.buttonStyle(.secondaryFill)
            }
            .padding(.top, 8)
        }
        .padding(Space.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Stove(heat: .off) { writeYourself.buttonStyle(.ironMain).padding(.bottom, 10) }
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { DeleteMemoButton(id: id) } }
    }

    private func paused(_ memo: MemoRecord?) -> some View {
        Message(
            title: "The recipe isn’t finished",
            text: memo?.source?.kind == .link && memo?.stage == .recorded
                ? "Comal couldn’t get to the page. The link is saved. Comal tries again when you open it with a connection."
                : "Your iPhone stopped it halfway. Nothing is lost, and Comal goes on from where it was."
        ) {
            Button("Go on") { model.write(id) }.buttonStyle(.primary).padding(.top, 8)
        }
        .padding(Space.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .toolbar { ToolbarItem(placement: .cancellationAction) { DeleteMemoButton(id: id) } }
    }

    private var waiting: some View {
        Message(
            title: "Your recording is saved",
            text:
                "Your iPhone still has to download the language it needs to understand it. Connect to Wi-Fi and try again. Comal also tries by itself."
        ) {
            Button("Try again") { model.write(id) }.buttonStyle(.primary).padding(.top, 8)
        }
        .padding(Space.margin)
        .frame(maxHeight: .infinity, alignment: .top)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
    }
}

/// Closes and keeps the recording, or deletes it.
struct DeleteMemoButton: View {
    var id: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isAsking = false

    var body: some View {
        Button("Close", systemImage: "xmark") { isAsking = true }
            .confirmationDialog(
                isRecording ? "Keep this recording?" : "Keep this for later?",
                isPresented: $isAsking,
                titleVisibility: .visible
            ) {
                Button("Keep for later") { dismiss() }
                Button(isRecording ? "Delete recording" : "Delete", role: .destructive) {
                    if model.save({ try model.session.memos.discard(id) }) { dismiss() }
                }
            } message: {
                Text("It waits at the top of Recipes.")
            }
    }

    private var isRecording: Bool { model.library.memo(id)?.isRecording ?? true }
}

/// Opens the page a recipe came from.
struct PageLink: View {
    var source: RecipeSource?

    var body: some View {
        if let url = source?.url { Link(destination: url) { Label("Open the page", systemImage: "safari") } }
    }
}

/// For whoever wants to watch. First the words as they are heard, then the lines as they are written.
/// The work goes on without this screen, and it says so.
private struct WritingView: View {
    var id: UUID
    var memo: MemoRecord?
    /// Nothing for a moment after talking, while the recording is saved.
    var work: MemoPipeline.Work?
    var url: URL

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// People can say no to notifications. Then don't promise one.
    @State private var canNotify = true

    var body: some View {
        let hasLines = (work?.lines ?? 0) > 0
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if hasLines, let draft = work?.draft {
                    lines(draft)
                } else {
                    Message(title: title, text: explanation) {}.padding(.bottom, 16)
                    if let words = work?.heard?.text {
                        Text(words).type(.transcript).foregroundStyle(Color.secondaryInk)
                            .transition(.opacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.margin)
            .padding(.top, hasLines ? 0 : 12)
            .padding(.bottom, 24)
            .animation(.easeOut(duration: 0.3), value: work?.draft)
            .animation(.easeOut(duration: 0.3), value: work?.heard)
        }
        .defaultScrollAnchor(hasLines ? .bottom : .top, for: .sizeChanges)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Stove(heat: .low) {
                VStack(spacing: 14) {
                    Text(work?.status ?? String(localized: "Getting ready"))
                        .type(.primaryButton).monospacedDigit().contentTransition(.numericText())
                        .foregroundStyle(Color.onIron)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button("Do something else") { dismiss() }.buttonStyle(.ironMain)
                }
                .padding(.bottom, 6)
            }
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        .task {
            // Lets the screen be read before the system's question covers it. Someone who leaves sooner is asked at once.
            try? await Task.sleep(for: .seconds(1.5))
            // A page can be ready before that. Then there is nothing to tell.
            guard model.session.memos.work[id] != nil else { return }
            await Notices.ask()
            canNotify = await Notices.isAllowed
        }
    }

    private var title: LocalizedStringKey {
        switch work?.step {
        case .downloading: "Getting your iPhone ready to listen"
        case .watching: "Watching the video"
        case .looking: "Working it out from the video"
        case .writing: memo?.isRecording == false ? "Writing the recipe" : "Writing down what you said"
        // Still being saved.
        default: memo?.opening ?? "Getting it ready"
        }
    }

    private var explanation: LocalizedStringKey {
        if case .downloading = work?.step {
            return canNotify
                ? "It’s downloading English and Spanish. This happens only once. You don’t have to wait: Comal tells you when the recipe is ready."
                : "It’s downloading English and Spanish. This happens only once. You don’t have to wait: the recipe will be at the top of Recipes."
        }
        return canNotify
            ? "You don’t have to wait. Do something else, even in another app, and Comal tells you when the recipe is ready."
            : "You don’t have to wait. Do something else, and the recipe will be at the top of Recipes."
    }

    @ViewBuilder private func lines(_ draft: RecipeDraft) -> some View {
        if !draft.content.title.isEmpty {
            Text(dish: draft.content.title).type(.draftName).padding(.bottom, 4)
        }
        ForEach(draft.content.ingredients) { line in
            if let flag = draft.flags.first(where: { $0.id == line.id }), case .corrected(let old) = flag.reason {
                VStack(alignment: .leading, spacing: 8) {
                    FlaggedLine(line: line, old: old, size: typeSize.isAccessibilitySize ? 48 : 72, animates: true)
                    if let moment = flag.moment {
                        Moment(moment, url: memo?.hasSound == false ? nil : url)
                    }
                }
                .padding(.vertical, 8)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                    Text(Amount.display(line.amount)).type(.writingAmount).frame(
                        minWidth: Space.amountColumn,
                        alignment: .leading
                    )
                    Text(line.name).type(.writing)
                }
            }
        }
        ForEach(Array(draft.content.steps.enumerated()), id: \.element.id) { index, step in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(index + 1)").type(.writingAmount).frame(minWidth: 22, alignment: .leading)
                Text(step.text).type(.writing)
            }
            .padding(.top, index == 0 ? 8 : 0)
        }
    }
}

/// An amount that was corrected while talking, and what it is of.
struct FlaggedLine: View {
    var line: Ingredient
    var old: String
    var size: CGFloat
    var animates = false

    var body: some View {
        let amount = Amount(line.amount)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.gap) {
                mark(amount); name(amount)
            }
            VStack(alignment: .leading, spacing: 4) {
                mark(amount); name(amount)
            }
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(line.name), \(line.amount), first \(old)")
    }

    private func mark(_ amount: Amount?) -> some View {
        CorrectionMark(old: old, new: amount?.number ?? line.amount, size: size, animates: animates)
    }

    private func name(_ amount: Amount?) -> some View {
        Text([amount?.unit ?? "", line.name].filter { !$0.isEmpty }.joined(separator: " ")).type(.dishName)
    }
}

/// This iPhone didn't write it, and why. Shows exactly what would be sent, and sends it only if the person agrees.
private struct CannotWriteView: View {
    var memo: MemoRecord
    var problem: MemoRecord.Problem

    @Environment(AppModel.self) private var model
    @State private var isSending = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Message(title: title, text: explanation) {
                    if problem != .cannotWrite || model.usesServer {
                        Button("Try again") { model.write(memo.id) }.buttonStyle(.secondaryFill).padding(.top, 8)
                    }
                }
                if !model.usesServer {
                    Text(
                        memo.hasSound
                            ? "Or let Comal’s server write it from the words. The sound stays on this iPhone."
                            : "Or let Comal’s server write it from these words."
                    )
                    .type(.body).foregroundStyle(Color.secondaryInk)
                    SectionTitle("What is sent")
                    Text(memo.transcript.map(RecipeWriter.wordsToSend) ?? "")
                        .type(.body)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.fill, in: .rect(cornerRadius: 14))
                }
            }
            .foregroundStyle(Color.ink)
            .padding(Space.margin)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) {
                if !model.usesServer {
                    Button(action: send) {
                        if isSending { ProgressView().tint(Color.onAction) } else { Text("Send the words") }
                    }
                    .buttonStyle(.primary).disabled(isSending)
                }
                Button("Write it yourself") { model.save { try model.session.memos.writeByHand(memo.id) } }
                    .type(.button).foregroundStyle(Color.ink).frame(minHeight: 48)
            }
            .padding(.horizontal, Space.margin)
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { DeleteMemoButton(id: memo.id) } }
    }

    private var title: LocalizedStringKey {
        if model.usesServer { return "The recipe isn’t written yet" }
        return switch problem {
        case .appleIntelligenceOff: "Apple Intelligence is off"
        case .waitingForWriter: "Your iPhone is still getting ready"
        case .writingFailed: "Your iPhone couldn’t write this one"
        default: "This iPhone can’t write the recipe by itself"
        }
    }

    private var explanation: LocalizedStringKey {
        if model.usesServer {
            return
                "Comal’s server didn’t answer. What you saved is safe on this iPhone. Comal tries again when you open it, or now if you like."
        }
        return switch problem {
        case .appleIntelligenceOff:
            "Your iPhone needs it to write recipes. Turn it on in Settings, under Apple Intelligence & Siri. Comal goes on when you come back."
        case .waitingForWriter:
            "It’s downloading Apple Intelligence, which can take a while. Keep it on Wi-Fi and charging. Comal goes on when you open it again."
        case .writingFailed: "Nothing is lost."
        default: "It needs an iPhone that has Apple Intelligence. Nothing is lost."
        }
    }

    private func send() {
        let id = memo.id
        model.signedIn(for: .sendWords) {
            isSending = true
            defer { isSending = false }
            do {
                try await model.work.finishing {
                    try await model.session.memos.sendWords(of: id, using: model.session.api)
                }
            } catch let error as ServerError where error.code == "draft_limit" {
                model.problem = "That’s a lot of recipes for one day. Try again tomorrow, or write this one yourself."
            } catch {
                model.problem = "The words couldn’t be sent. Check your connection and try again."
            }
        }
    }
}
