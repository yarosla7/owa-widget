import Foundation
import UserNotifications
import os.log

protocol UserNotificationCentering: Sendable {
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func pendingNotificationRequests() async -> [UNNotificationRequest]
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func add(_ request: UNNotificationRequest) async throws
}

extension UNUserNotificationCenter: UserNotificationCentering {}

struct NotificationLocalization: Sendable, Equatable {
    let localeIdentifier: String
    let joinActionTitle: String
    let dismissActionTitle: String
    let bodyWithJoinFormat: String
    let bodyWithoutJoinFormat: String
    let clusterTitleFormat: String

    static let english = NotificationLocalization(
        localeIdentifier: "en",
        joinActionTitle: "Join",
        dismissActionTitle: "Dismiss",
        bodyWithJoinFormat: "Starts in %@ at %@. Tap Join to connect",
        bodyWithoutJoinFormat: "Starts in %@ at %@",
        clusterTitleFormat: "Starting soon: %@"
    )
}

struct CalendarAlert: Sendable {
    let title: String
    let body: String

    static func sample(russian: Bool) -> Self {
        Self(title: russian ? "Проверка уведомлений" : "Notification check",
             body: russian ? "OWA Planner · Пример переноса встречи с 10:00 на 11:00." :
                 "OWA Planner · Sample meeting moved from 10:00 to 11:00.")
    }

    static func summary(_ changes: [(ScheduleChange, CalendarEvent)], prior: [CalendarEvent],
                        russian: Bool, zone: TimeZone) -> Self? {
        guard let (kind, event) = changes.first else { return nil }
        if changes.count > 1 {
            let labels = russian ? ["Новых", "Переносов", "Отмен"] : ["New", "Rescheduled", "Cancelled"]
            let kinds: [ScheduleChange] = [.invitation, .moved, .cancelled]
            let counts = zip(kinds, labels).compactMap { key, label -> String? in
                let count = changes.filter { $0.0 == key }.count
                return count > 0 ? "\(label) · \(count)" : nil
            }
            return Self(title: russian ? "Изменения в календаре" : "Calendar changes",
                        body: counts.joined(separator: "   "))
        }
        let title: String
        switch kind {
        case .invitation: title = russian ? "Новое приглашение" : "New invitation"
        case .cancelled: title = russian ? "Встреча отменена" : "Meeting cancelled"
        case .moved: title = russian ? "Встречу перенесли" : "Meeting rescheduled"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        func interval(_ item: CalendarEvent) -> String {
            formatter.dateFormat = item.isAllDay ? "dd.MM" : "dd.MM HH:mm"
            let start = formatter.string(from: item.startDate)
            if item.isAllDay { return start }
            if calendar.isDate(item.startDate, inSameDayAs: item.endDate) { formatter.dateFormat = "HH:mm" }
            return start + "–" + formatter.string(from: item.endDate)
        }
        var time = interval(event)
        if kind == .moved, let old = prior.first(where: { $0.id == event.id && $0.accountID == event.accountID }) {
            time = interval(old) + " → " + time
        }
        return Self(title: title, body: time + "\n" + event.title)
    }

    func deliver(to center: any UserNotificationCentering = UNUserNotificationCenter.current()) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        do {
            try await center.add(UNNotificationRequest(identifier: "calendar-change." + UUID().uuidString,
                                                       content: content, trigger: nil))
            return true
        } catch {
            DiagnosticLog.event("Calendar change alert unavailable")
            return false
        }
    }
}

actor NotificationService {
    static let categoryID = "MEETING_JOIN"
    static let actionID = "JOIN_MEETING"
    private let idPrefix = "owawidget."
    static let itemsUserInfoKey = "meetingItems"

    private let center: any UserNotificationCentering
    private let log = Logger(subsystem: "com.owawidget", category: "NotificationService")

    init(center: any UserNotificationCentering = UNUserNotificationCenter.current()) {
        self.center = center
    }

    func setup(localization: NotificationLocalization = .english) {
        let joinAction = UNNotificationAction(
            identifier: NotificationService.actionID,
            title: localization.joinActionTitle,
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: NotificationService.categoryID,
            actions: [joinAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func requestAuthorization() async {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            log.info("Notification authorization granted: \(granted)")
        } catch {
            log.error("Notification authorization error: \(error)")
        }
    }

    func removeAllPendingMeetingNotifications() async {
        let pending = await center.pendingNotificationRequests()
        let toRemove = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: toRemove)
    }

    func scheduleNotifications(
        for events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization = .english
    ) async {
        await removeAllPendingMeetingNotifications()
        let now = Date()
        let clusters = MeetingReminderClusterBuilder.clusters(from: events, now: now)

        for cluster in clusters {
            guard let timeInterval = MeetingReminderSchedule.deliveryDelay(
                event: cluster.anchorEvent,
                leadMinutes: leadMinutes,
                from: now
            ) else { continue }

            let content = UNMutableNotificationContent()
            content.title = MeetingReminderText.title(cluster: cluster, localization: localization)
            content.body = MeetingReminderText.reminderBody(cluster: cluster, leadMinutes: leadMinutes, localization: localization)
            content.sound = .default
            content.categoryIdentifier = NotificationService.categoryID

            if let itemsData = try? JSONEncoder().encode(cluster.items),
               let itemsString = String(data: itemsData, encoding: .utf8) {
                content.userInfo = [
                    NotificationService.itemsUserInfoKey: itemsString
                ]
            }

            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: timeInterval,
                repeats: false
            )
            let request = UNNotificationRequest(
                identifier: idPrefix + cluster.id,
                content: content,
                trigger: trigger
            )

            do {
                try await center.add(request)
            } catch {
                log.error("Failed to schedule notification for '\(cluster.anchorEvent.title)': \(error)")
            }
        }
    }
}

extension NotificationService: NotificationServicing {}
