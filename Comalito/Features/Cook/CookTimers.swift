import ActivityKit
import AlarmKit
import AudioToolbox
import ComalitoKit
import Observation
import SwiftUI

/// One running, paused or finished cooking timer.
struct CookTimer: Codable, Identifiable, Hashable {
    var id = UUID()
    var recipeID: UUID
    var title: String
    var step: Int
    /// Amounts were shown for this many people.
    var servings: Int?
    var length: TimeInterval
    /// Nothing while paused.
    var endsAt: Date?
    var leftWhenPaused: TimeInterval = 0

    var isPaused: Bool { endsAt == nil }

    /// Below zero once it has finished.
    func left(at date: Date) -> TimeInterval { endsAt?.timeIntervalSince(date) ?? leftWhenPaused }

    func hasFinished(at date: Date) -> Bool { !isPaused && left(at: date) <= 0 }
}

/// Keeps timers across steps, recipes and launches. The system rings them, so they work on a locked, silent phone.
@Observable final class CookTimers {
    private(set) var timers: [CookTimer] = [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(timers), forKey: Self.key) }
    }
    /// The person turned alarms off for Comalito, so timers only ring while the app is open.
    private(set) var canOnlyRingHere = false

    private static let key = "cookTimers"
    @ObservationIgnored private var ringing: Task<Void, Never>?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            timers = (try? JSONDecoder().decode([CookTimer].self, from: data)) ?? []
            // Long finished and forgotten.
            timers.removeAll { $0.left(at: .now) < -3600 }
        }
        Task { await followAlarms() }
        ringHereIfNeeded()
    }

    /// The timer that rings first, or has been ringing longest.
    var next: CookTimer? { timers.filter { !$0.isPaused }.min { $0.left(at: .now) < $1.left(at: .now) } }

    var nextPaused: CookTimer? { timers.filter(\.isPaused).min { $0.leftWhenPaused < $1.leftWhenPaused } }

    func timer(recipe: UUID, step: Int) -> CookTimer? { timers.first { $0.recipeID == recipe && $0.step == step } }

    func start(_ recipe: RecipeRecord, step: Int, servings: Int?, length: TimeInterval) {
        let timer = CookTimer(
            recipeID: recipe.id,
            title: recipe.title,
            step: step,
            servings: servings,
            length: length,
            endsAt: .now + length
        )
        timers.append(timer)
        schedule(timer)
    }

    func pause(_ timer: CookTimer) {
        cancelAlarm(timer)
        update(timer) {
            $0.leftWhenPaused = max(0, $0.left(at: .now))
            $0.endsAt = nil
        }
    }

    func resume(_ timer: CookTimer) { restart(timer, for: timer.leftWhenPaused) }

    func addMinute(_ timer: CookTimer) { restart(timer, for: 60) }

    func stop(_ timer: CookTimer) {
        cancelAlarm(timer)
        timers.removeAll { $0.id == timer.id }
    }

    /// For a recipe that was deleted, or that belongs to an account that signed out.
    func stopAll(where isGone: (UUID) -> Bool) {
        for timer in timers where isGone(timer.recipeID) { stop(timer) }
    }

    /// A system alarm can't be moved, so the timer gets a new one.
    private func restart(_ timer: CookTimer, for length: TimeInterval) {
        cancelAlarm(timer)
        guard let index = timers.firstIndex(where: { $0.id == timer.id }) else { return }
        timers[index].id = UUID()
        timers[index].endsAt = .now + length
        timers[index].length = max(timer.length, length)
        schedule(timers[index])
    }

    private func update(_ timer: CookTimer, _ change: (inout CookTimer) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == timer.id }) else { return }
        change(&timers[index])
    }

    // MARK: - System alarms

    private struct NoMetadata: AlarmMetadata {}

    private func schedule(_ timer: CookTimer) {
        ringHereIfNeeded()
        Task {
            do {
                guard try await AlarmManager.shared.requestAuthorization() == .authorized else {
                    canOnlyRingHere = true
                    return
                }
                canOnlyRingHere = false
                // It may have been stopped or paused while the permission question was open.
                guard let endsAt = timers.first(where: { $0.id == timer.id })?.endsAt, endsAt > .now else { return }
                let alert = AlarmPresentation.Alert(
                    title: "\(timer.title), step \(timer.step + 1)",
                    stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
                )
                let attributes = AlarmAttributes<NoMetadata>(presentation: .init(alert: alert), tintColor: .flame)
                _ = try await AlarmManager.shared.schedule(
                    id: timer.id,
                    configuration: .alarm(schedule: .fixed(endsAt), attributes: attributes)
                )
            } catch {
                canOnlyRingHere = true
            }
        }
    }

    private func cancelAlarm(_ timer: CookTimer) {
        // Throws when there is no such alarm, which is what we want anyway.
        try? AlarmManager.shared.cancel(id: timer.id)
        try? AlarmManager.shared.stop(id: timer.id)
    }

    /// Stop on the lock screen also stops the timer here.
    private func followAlarms() async {
        var known: Set<UUID> = []
        for await alarms in AlarmManager.shared.alarmUpdates {
            let current = Set(alarms.map(\.id))
            let gone = known.subtracting(current)
            timers.removeAll { gone.contains($0.id) && $0.left(at: .now) <= 0 }
            known = current
        }
    }

    /// Rings from the app itself when the system won't.
    private func ringHereIfNeeded() {
        ringing?.cancel()
        ringing = Task {
            while !Task.isCancelled, !timers.isEmpty {
                if canOnlyRingHere, timers.contains(where: { $0.hasFinished(at: .now) }) {
                    AudioServicesPlayAlertSound(SystemSoundID(1005))
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// Time left, once a second. Finished timers say so.
struct TimerText: View {
    var timer: CookTimer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let left = timer.left(at: timeline.date)
            Text(left <= 0 ? String(localized: "Done") : left.rounded(.up).clock).monospacedDigit()
        }
    }
}
