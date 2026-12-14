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

    /// `askPermission` is false during the first-run guide: asking at launch would use up
    /// the one prompt before the user reaches the guide's "allow" button.
    func setUp(askPermission: Bool) {
        guard let center else { return }
        center.delegate = self
        let extend = UNNotificationAction(identifier: Action.extend10.rawValue, title: L("10分延長"))
        let stop = UNNotificationAction(identifier: Action.stopNow.rawValue, title: L("今すぐ停止"), options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.timerCategory, actions: [extend, stop], intentIdentifiers: []),
        ])
        if askPermission { center.requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    func timerWarning(stopAt: Date) {
        post(
            id: "timer-warning",
            title: L("まもなく録音を停止します"),
            body: L("\(stopAt.formatted(date: .omitted, time: .shortened)) に停止タイマーで止まります。"),
            category: Self.timerCategory
        )
    }

    func transcribed(_ item: RecordingItem) {
        post(id: "transcribed-\(item.id)", title: L("文字起こしが終わりました"), body: item.displayTitle)
    }

    func queuedForPower(_ item: RecordingItem) {
        post(
            id: "queued-\(item.id)",
            title: L("電源待ちの列に入れました"),
            body: L("\(item.displayTitle) はローカルのモデルで要約します。電源につなぐと自動で始まります。")
        )
    }

    func summarized(_ item: RecordingItem) {
        post(
            id: "done-\(item.id)",
            title: L("議事録ができました"),
            body: item.displayTitle,
            userInfo: item.minutesPath.map { ["open": $0] } ?? [:]
        )
    }

    func microphoneChanged(continues: Bool) {
        if continues {
            post(id: "mic-changed", title: L("マイクが切り替わりました"), body: L("新しい入力で録音を続けています。"))
        } else {
            post(id: "mic-lost", title: L("マイクが切断されました"), body: L("使えるマイクがありません。マイクの音は録音されていません。"))
        }
    }

    func lidClosed() {
        post(
            id: "lid-closed",
            title: L("蓋が閉じられました"),
            body: L("内蔵マイクは蓋を閉じると使えません。外部マイクかシステム音声だけが録音されます。")
        )
    }

    func batteryLow(percent: Int, stopAt: Int) {
        post(
            id: "battery-low",
            title: L("バッテリー残量が少なくなっています（\(percent)%）"),
            body: L("\(stopAt)% になると録音を停止して保存します。電源につないでください。")
        )
    }

    func batteryStopped(percent: Int) {
        post(
            id: "battery-stop",
            title: L("バッテリー残量が \(percent)% のため録音を停止しました"),
            body: L("ここまでの録音は保存しました。")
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
