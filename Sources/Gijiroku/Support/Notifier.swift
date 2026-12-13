import AppKit
import UserNotifications

/// Local notifications, including the stop-timer warning with "extend" / "stop now" buttons.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Action: String {
        case extend10 = "EXTEND_10"
        case stopNow = "STOP_NOW"
    }

    private static let timerCategory = "TIMER_WARNING"
    var onAction: ((Action) -> Void)?

    /// UNUserNotificationCenter only works inside an app bundle (not with `swift run`).
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        let extend = UNNotificationAction(identifier: Action.extend10.rawValue, title: "10分延長")
        let stop = UNNotificationAction(identifier: Action.stopNow.rawValue, title: "今すぐ停止", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.timerCategory, actions: [extend, stop], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func timerWarning(stopAt: Date) {
        post(
            id: "timer-warning",
            title: "まもなく録音を停止します",
            body: "\(stopAt.formatted(date: .omitted, time: .shortened)) に停止タイマーで止まります。",
            category: Self.timerCategory
        )
    }

    func transcribed(_ item: RecordingItem) {
        post(id: "transcribed-\(item.id)", title: "文字起こしが終わりました", body: item.displayTitle)
    }

    func queuedForPower(_ item: RecordingItem) {
        post(
            id: "queued-\(item.id)",
            title: "電源待ちの列に入れました",
            body: "\(item.displayTitle) はローカルのモデルで要約します。電源につなぐと自動で始まります。"
        )
    }

    func summarized(_ item: RecordingItem) {
        post(
            id: "done-\(item.id)",
            title: "議事録ができました",
            body: item.displayTitle,
            userInfo: item.minutesPath.map { ["open": $0] } ?? [:]
        )
    }

    func failed(_ what: String, _ message: String) {
        post(id: "error-\(UUID().uuidString)", title: what, body: message)
    }

    private func post(id: String, title: String, body: String, category: String? = nil, userInfo: [String: String] = [:]) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        if let category { content.categoryIdentifier = category }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        let path = response.notification.request.content.userInfo["open"] as? String
        await MainActor.run {
            if let action = Action(rawValue: actionID) {
                onAction?(action)
            } else if actionID == UNNotificationDefaultActionIdentifier, let path {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
        }
    }
}
