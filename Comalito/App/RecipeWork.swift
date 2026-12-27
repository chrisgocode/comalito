import BackgroundTasks
import ComalitoKit
import UIKit

/// Keeps recipes being written after the person leaves the app.
///
/// The system shows its own progress for work that goes on in the background, and may still stop it.
/// Then the recording waits at its last saved stage until the app is open again.
final class RecipeWork {
    private let session: Session
    /// Recordings the system lets us finish in the background.
    private var covered: Set<UUID> = []
    /// Started while the app was still opening, as when a recording is shared to it.
    private var early: Set<UUID> = []
    private var lastSeconds = UIBackgroundTaskIdentifier.invalid

    init(session: Session) { self.session = session }

    /// Call right after someone starts a recording's recipe. The system only allows this from a tap, in the open app.
    func keepGoing(_ id: UUID) {
        guard UIApplication.shared.applicationState == .active else {
            early.insert(id)
            return
        }
        // Every name can be registered once, ever, so each attempt gets its own.
        let name = "\(Bundle.main.bundleIdentifier ?? "").write.\(UUID().uuidString)"
        let isKnown = BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                if let task = task as? BGContinuedProcessingTask { self.follow(task, for: id) }
            }
        }
        guard isKnown else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: name,
            title: String(localized: "Writing your recipe"),
            subtitle: String(localized: "Getting ready")
        )
        // Refused in the simulator, or if background work is off. The last seconds below still apply.
        try? BGTaskScheduler.shared.submit(request)
    }

    private func follow(_ task: BGContinuedProcessingTask, for id: UUID) {
        covered.insert(id)
        task.progress.totalUnitCount = 1000
        task.expirationHandler = Self.hop { [session] in session.memos.pause(id) }
        Task {
            while let work = session.memos.work[id] {
                // Never stands still, or the system takes it for stuck.
                let done = task.progress.completedUnitCount
                task.progress.completedUnitCount = min(999, max(done + 1, Int64(work.fraction * 1000)))
                task.updateTitle(task.title, subtitle: work.status)
                try? await Task.sleep(for: .milliseconds(500))
            }
            covered.remove(id)
            task.setTaskCompleted(success: !session.memos.paused.contains(id))
        }
    }

    /// The system calls this from any thread.
    private nonisolated static func hop(_ action: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
        { Task { @MainActor in action() } }
    }

    /// The app is open now, so the system takes on what started a moment too early.
    func becameActive() {
        let waiting = early.filter { session.memos.work[$0] != nil }
        early = []
        for id in waiting { keepGoing(id) }
    }

    /// Asks for the half minute every app can get, for work the system didn't take on.
    func enterBackground() {
        guard lastSeconds == .invalid, session.memos.work.keys.contains(where: { !covered.contains($0) }) else {
            return
        }
        lastSeconds = UIApplication.shared.beginBackgroundTask(withName: "Writing a recipe") {
            for id in self.session.memos.work.keys where !self.covered.contains(id) { self.session.memos.pause(id) }
            self.endLastSeconds()
        }
        Task {
            while !session.memos.work.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
            endLastSeconds()
        }
    }

    private func endLastSeconds() {
        UIApplication.shared.endBackgroundTask(lastSeconds)
        lastSeconds = .invalid
    }

    /// Runs something short to its end, even if the person leaves the app.
    func finishing<Result>(_ action: () async throws -> Result) async rethrows -> Result {
        let task = UIApplication.shared.beginBackgroundTask(withName: "Sending words")
        defer { UIApplication.shared.endBackgroundTask(task) }
        return try await action()
    }
}

extension MemoPipeline.Work {
    /// What is happening, in a few words.
    var status: String {
        switch step {
        case .starting: String(localized: "Getting ready")
        case .downloading(let part):
            String(localized: "Getting ready, \(part.formatted(.percent.precision(.fractionLength(0))))")
        case .listening: String(localized: "Listening, \(heardUpTo.clock) of \(length.clock)")
        case .reading: String(localized: "Reading")
        case .watching: String(localized: "Watching the video")
        case .looking: String(localized: "Working it out from the video")
        case .writing where lines == 0: String(localized: "Writing the recipe")
        case .writing where lines == 1: String(localized: "Writing, 1 line so far")
        case .writing: String(localized: "Writing, \(lines) lines so far")
        }
    }
}
