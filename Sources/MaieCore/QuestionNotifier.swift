import Foundation

/// The notification-center surface the notifier needs. Offline checks use a
/// recorder so headless test runs never touch system Notification Center.
@MainActor public protocol QuestionNotificationCenter: AnyObject {
    func requestBannerAuthorization()
    func post(identifier: String, title: String, body: String)
    func remove(identifiers: [String])
}

/// Posts one macOS notification per new live question set and withdraws it when
/// the set stops being pending (sent, cancelled, expired, quit). Restored sets are
/// never pending, so they never notify. Bodies carry only the session label and a
/// count; question text is untrusted data and may be sensitive on a lock screen.
@MainActor public final class QuestionNotifier {
    public static let title = "Maie"
    private let center: QuestionNotificationCenter
    public private(set) var notified = Set<UUID>()

    public init(center: QuestionNotificationCenter) { self.center = center }

    public static func body(for notice: QuestionNotice) -> String {
        "\(notice.title): \(notice.count) question\(notice.count == 1 ? "" : "s") waiting"
    }

    public func requestAuthorization() { center.requestBannerAuthorization() }

    public func reconcile(_ pending: [QuestionNotice], windowVisible: Bool) {
        let current = Set(pending.map(\.id))
        let gone = notified.subtracting(current)
        if !gone.isEmpty {
            center.remove(identifiers: gone.map(\.uuidString).sorted())
            notified.subtract(gone)
        }
        for notice in pending where notified.insert(notice.id).inserted && !windowVisible {
            center.post(identifier: notice.id.uuidString, title: Self.title, body: Self.body(for: notice))
        }
    }
}
