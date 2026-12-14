import Foundation

/// A separate in-memory provider. It never has a host, credentials, or network transport.
actor SampleCalendar: CalendarProvider {
    nonisolated let account = CalendarAccount(displayName: "Demo", serverURL: "", email: "")
    private var reservations: [CalendarEvent] = []
    private let russian: Bool
    init(russian: Bool) { self.russian = russian }
    func validateCredentials() async throws {}

    static func nextDay(after now: Date, calendar: Calendar) -> Date {
        var date = calendar.startOfDay(for: now)
        repeat { date = calendar.date(byAdding: .day, value: 1, to: date)! }
        while !(2...6).contains(calendar.component(.weekday, from: date))
        return date
    }

    static func nextDayOffset(after now: Date, calendar: Calendar) -> Int {
        let next = nextDay(after: now, calendar: calendar)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: next).day ?? 1
    }

    func fetchDetails(for event: CalendarEvent) async throws -> CalendarEventDetails {
        guard event.accountID == account.id else { throw CalendarProviderError.notSupported }
        if event.title == "Focus Time" { return CalendarEventDetails(attendees: []) }
        let names = russian ? ["Анна", "Михаил"] : ["Anna", "Michael"]
        return CalendarEventDetails(attendees: names.map {
            EventAttendee(name: $0, email: nil, kind: .required, response: .accepted)
        }, body: russian ? "Обсудим прогресс, вопросы команды и следующие шаги." :
                           "Review progress, team questions and next steps.")
    }

    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let calendar = AppTimeZone.calendar
        var rows = reservations.filter { $0.startDate < end && $0.endDate > start }
        var day = calendar.startOfDay(for: start)
        let example = Self.nextDay(after: Date(), calendar: calendar)
        while day < end {
            let weekday = calendar.component(.weekday, from: day)
            if (2...6).contains(weekday) {
                let key = Int(day.timeIntervalSince1970)
                let variant = calendar.component(.day, from: day) % 3
                func add(_ offset: Int, _ minutes: Int, _ ru: String, _ en: String, _ by: String) {
                    let date = calendar.date(byAdding: .minute, value: offset, to: day)!
                    let finish = date.addingTimeInterval(Double(minutes * 60))
                    guard date < end && finish > start else { return }
                    rows.append(CalendarEvent(id: "\(key).\(offset)", title: russian ? ru : en,
                        startDate: date, endDate: finish, location: nil, bodyPreview: nil, joinURL: nil,
                        platform: .ktalk, isAllDay: false, organizer: by, accountID: account.id,
                        isRecurring: offset == 540, responseRequested: offset == 900,
                        responseType: offset == 900 ? .notResponded : .accepted))
                }
                add(540, 30, "Планы команды", "Team standup", russian ? "Елена" : "Helen")
                add(600, 60, "Разбор прототипа", "Prototype review", russian ? "Алексей" : "Alex")
                if weekday == 3 || day == example { add(630, 60, "Планирование релиза", "Release planning", russian ? "Елена" : "Helen") }
                if day != example && [4, 6].contains(weekday) {
                    add(665, 25, "Оценка задач", "Estimation", russian ? "Елена" : "Helen")
                }
                if variant == 1 { add(780, 60, "Focus Time", "Focus Time", russian ? "Я" : "Me") }
                add(900, 30 + 30 * variant, "Встреча с дизайнерами", "Design review", russian ? "Никита" : "Nick")
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return rows
    }

    func createMeeting(title: String, agenda: String, location: String, start: Date, end: Date,
                       requiredAttendees: [ResolvedAttendee], optionalAttendees: [ResolvedAttendee]) async throws {
        guard title == "Focus Time", requiredAttendees.isEmpty, optionalAttendees.isEmpty else {
            throw CalendarProviderError.notSupported
        }
        reservations.append(CalendarEvent(id: UUID().uuidString, title: title, startDate: start,
            endDate: end, location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
            isAllDay: false, organizer: nil, accountID: account.id, isRecurring: false, isOrganizer: true, responseType: .organizer))
    }
}

struct MemoryCalendarCache: EventCacheStoring {
    func load() -> EventCacheSnapshot? { nil }
    func save(events: [CalendarEvent], rangeStart: Date, rangeEnd: Date) {}
    func clear() {}
}
