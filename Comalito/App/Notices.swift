import ComalitoKit
import UIKit
import UserNotifications

/// Tells people that a recipe is ready, or needs them, when they aren't looking at it.
enum Notices {
    nonisolated static let memoKey = "memo"

    static var isAllowed: Bool {
        get async {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return status != .denied
        }
    }

    /// Shows the system's question, once ever. Ask only while a recipe is being written, when it makes sense.
    static func ask() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    static func tell(about memo: MemoRecord, isPaused: Bool) {
        let content = UNMutableNotificationContent()
        if memo.stage == .drafted, let draft = memo.draft {
            content.title = draft.content.title.nonEmptyTitle ?? String(localized: "Your recipe")
            content.body =
                switch draft.checks {
                case 0: String(localized: "Your recipe is ready to check.")
                case 1: String(localized: "Your recipe is ready, with 1 line to check.")
                default: String(localized: "Your recipe is ready, with \(draft.checks) lines to check.")
                }
        } else if isPaused {
            content.title = String(localized: "Your recipe isn’t finished")
            content.body = String(localized: "Open Comal and it goes on from where it was. Nothing is lost.")
        } else {
            content.title = String(localized: "Your recipe needs you")
            switch memo.problem {
            case .nothingHeard:
                content.body =
                    memo.isRecording
                    ? String(localized: "Comal didn’t hear a recipe in that recording.")
                    : String(localized: "Comal didn’t find a recipe in what you saved.")
            case .needsPictures:
                content.body = String(
                    localized: "The video doesn’t say how to make it. Comal can work it out if you like."
                )
            case .cannotOpen:
                content.body = String(localized: "The page from \(memo.placeholder) didn’t open.")
            case .cannotWrite:
                content.body = String(localized: "This iPhone can’t write it by itself. Choose what to do.")
            case .appleIntelligenceOff:
                content.body = String(localized: "Turn on Apple Intelligence, so your iPhone can write it.")
            case .waitingForWriter:
                content.body = String(localized: "Your iPhone is still downloading Apple Intelligence.")
            case .writingFailed:
                content.body = String(localized: "Your iPhone couldn’t write this one. Choose what to do.")
            case .waitingForSpeechModel:
                content.body = String(localized: "Connect to Wi-Fi, so your iPhone can download the language it needs.")
            case nil: return
            }
        }
        content.sound = .default
        content.userInfo = [memoKey: memo.id.uuidString]
        // One per recording: a newer one replaces it.
        UNUserNotificationCenter.current().add(.init(identifier: memo.id.uuidString, content: content, trigger: nil))
    }

    static func clear(_ id: UUID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
}

/// Only here because a tapped notification reaches the app through its delegate.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Opens a recording. A tap that started the app waits until this is set.
    var open: ((UUID) -> Void)? {
        didSet {
            if let tapped, let open { open(tapped) }
            tapped = nil
        }
    }
    private var tapped: UUID?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Also shown inside the app. Nothing is sent about the recording on screen.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    /// Not the async one: that answers from another thread, and UIKit crashes if the tap also started the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let text = response.notification.request.content.userInfo[Notices.memoKey] as? String
        let id = text.flatMap(UUID.init(uuidString:))
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            if let id { if let open { open(id) } else { tapped = id } }
            done()
        }
    }
}
