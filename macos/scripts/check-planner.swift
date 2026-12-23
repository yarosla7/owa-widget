// Standalone checks for Command Line Tools machines without XCTest.
import Foundation
import SwiftUI
import UserNotifications
@testable import OWAWidget

final class TestCenter: UserNotificationCentering {
    let reject: Bool
    init(reject: Bool = false) { self.reject = reject }
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {}
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { false }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
    func add(_ request: UNNotificationRequest) async throws {
        precondition(request.trigger == nil && request.identifier.hasPrefix("calendar-change."))
        precondition(request.content.userInfo.isEmpty && !request.content.body.isEmpty)
        if reject { throw URLError(.noPermissionsToReadFile) }
    }
}

actor TestCalendar: CalendarProvider {
    nonisolated let account = CalendarAccount(displayName: "Example", serverURL: "https://example.invalid", email: "example@example.invalid")
    var rows: [CalendarEvent] = []
    var writes = 0
    enum Mode { case normal, failBeforeWrite, lostReply, lostWithoutSave, incomplete, missing, endpoint404, denied }
    var mode: Mode = .normal
    var replies = 0
    var reads = 0
    var proposed: DateInterval?
    func respondToMeeting(_ item: CalendarEvent, action: MeetingResponseAction) async throws {
        replies += 1
        if mode == .failBeforeWrite { throw URLError(.cannotConnectToHost) }
        if mode == .lostReply { throw URLError(.networkConnectionLost) }
        if mode == .denied { throw OWAError.ewsError("ErrorAccessDenied") }
        if mode == .endpoint404 { throw OWAError.httpError(404, "service.svc CreateItem") }
        if mode == .missing { throw OWAError.invalidResponse }
        rows = action == .decline ? [] : [item.withResponseType(action == .accept ? .accepted : .tentative)]
    }
    func proposeTime(_ item: CalendarEvent, interval: DateInterval) async throws {
        proposed = interval
        try await respondToMeeting(item, action: .tentative)
    }
    func configure(_ next: Mode) { mode = next }
    func setEvents(_ events: [CalendarEvent]) { rows = events }
    func validateCredentials() async throws {}
    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        reads += 1
        if mode == .incomplete {
            _ = try OWAServiceResponse.calendarItems(from: Data(#"{"Body":{"Items":[],"MoreAvailable":true}}"#.utf8))
        }
        if mode == .failBeforeWrite { throw URLError(.notConnectedToInternet) }
        return rows
    }
    func createMeeting(title: String, agenda: String, location: String, start: Date, end: Date,
                       requiredAttendees: [ResolvedAttendee], optionalAttendees: [ResolvedAttendee]) async throws {
        precondition(requiredAttendees.isEmpty && optionalAttendees.isEmpty && location.isEmpty && title == "Focus Time")
        writes += 1
        if mode == .endpoint404 { throw OWAError.httpError(404, "service.svc CreateItem") }
        if mode == .denied { throw OWAError.ewsError("ErrorAccessDenied") }
        if mode == .missing { throw OWAError.invalidResponse }
        if mode == .normal || mode == .lostReply {
            rows.append(CalendarEvent(id: "accepted", title: title, startDate: start, endDate: end,
                location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                isAllDay: false, organizer: nil, accountID: account.id, isOrganizer: true))
        }
        if mode != .normal { throw URLError(.networkConnectionLost) }
    }
}
actor TestNotifications: NotificationServicing {
    func setup(localization: NotificationLocalization) {}
    func requestAuthorization() async {}
    func removeAllPendingMeetingNotifications() async {}
    func scheduleNotifications(for events: [CalendarEvent], leadMinutes: Int, localization: NotificationLocalization) async {}
}
@MainActor final class TestReminder: CustomMeetingReminderControlling {
    func cancelAll(closeActiveReminder: Bool) {}
    func reschedule(events: [CalendarEvent], leadMinutes: Int, localization: NotificationLocalization, sound: MeetingReminderSound) {}
}

// Exercise the real segmented control at the former fixed window width, without a live profile.
@MainActor
private func checkSettingsNavigation(_ service: CalendarService, _ localization: LocalizationService,
                                     check: (Bool, String) -> Void) async throws {
    let host = NSHostingView(rootView: SettingsView(calendarService: service)
        .environmentObject(localization)
        .environmentObject(UpdateCheckService())
        .environmentObject(AppearanceService())
        .environment(\.locale, localization.locale))
    let rect = NSRect(x: 0, y: 0, width: 480, height: 420)
    let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.contentView = host
    window.setContentSize(rect.size)
    defer { window.contentView = nil }

    func navigation(in view: NSView) -> NSSegmentedControl? {
        if let bar = view as? NSSegmentedControl, bar.segmentCount == 4 { return bar }
        for child in view.subviews {
            if let bar = navigation(in: child) { return bar }
        }
        return nil
    }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(120))
    guard let bar = navigation(in: host) else { preconditionFailure("Missing inline settings navigation") }
    let titles = ["accounts", "preferences", "updates", "about"].map { localization.tr("settings.tab." + $0) }
    check((0..<4).map { bar.label(forSegment: $0) } == titles, "four named settings sections")
    let initial = bar.convert(bar.bounds, to: host)
    check(rect.contains(initial) && initial.width >= bar.intrinsicContentSize.width, "settings titles fit")
    for index in [1, 2, 3, 0] {
        bar.selectedSegment = index
        check(bar.sendAction(bar.action, to: bar.target), "one action selects a settings section")
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        check(bar.window === window && !bar.isHiddenOrHasHiddenAncestor && bar.selectedSegment == index &&
              bar.convert(bar.bounds, to: host) == initial, "settings navigation stays visible and stationary")
    }
}

@main
struct PlannerChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        var count = 0
        func check(_ test: Bool, _ why: String) {
            precondition(test, why)
            count += 1
        }
        check(KeychainService.namespace(for: "com.owawidget.MacOwaWidget") == "com.owawidget.OWAWidget", "in-place account compatibility")
        check(KeychainService.namespace(for: "local.owawidget.planner") == "local.owawidget.planner", "standalone account isolation")
        check(KeychainService.namespace(for: nil) == "local.owawidget.planner", "do not fall back to live credentials")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 14))!
        func at(_ h: Int, _ m: Int = 0) -> Date { monday.addingTimeInterval(Double(60 * h + m) * 60) }
        let account = UUID()
        func event(_ id: String, _ from: Int, _ to: Int, cancelled: Bool = false,
                   declined: Bool = false, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(id: id, title: id, startDate: at(from), endDate: at(to), location: nil, bodyPreview: nil,
                          joinURL: nil, platform: .ktalk, isAllDay: allDay, organizer: "Alex", accountID: account,
                          isCancelled: cancelled, responseType: declined ? .declined : .notResponded)
        }
        let one = event("one", 8, 11)
        let two = event("two", 10, 12)
        let three = event("Focus Time", 12, 13)
        let items = [two, three, one, event("four", 14, 17, cancelled: true), event("five", 17, 18, declined: true)]
        let d = Workday(monday, events: items, calendar: cal)
        check(d.busy == 240 && d.outside == 60, "clip + merge")
        check(d.free == 300 && d.focusMinutes == 60, "available + focus")
        check(d.meetings.count == 3 && d.conflicts.count == 1, "dropped and adjacent events")
        check(Workday.overlaps(two, with: items) == [one], "conflict details")
        check(d.options(after: at(14, 7), minutes: 90, calendar: cal).last?.start == at(16, 30), "end boundary")
        check(d.options(after: at(17, 31), minutes: 30, calendar: cal).isEmpty, "short window")
        check(d.options(after: at(13), minutes: 45, calendar: cal).isEmpty, "invalid duration")
        check(d.options(after: at(9), minutes: 120, calendar: cal).first?.start == at(13), "first focus")
        check(Workday(at(120), events: [], calendar: cal).hours == nil, "weekend")
        check(Workday(monday, events: [event("OOF", 0, 24, allDay: true)], calendar: cal).gaps.isEmpty, "all day")
        check(Workday(monday, events: [event("multi", -3, 10)], calendar: cal).busy == 60, "overnight")
        let week = DateInterval(start: monday, end: at(168))
        let report = LoadReport(week, events: items, calendar: cal)
        check(d.unanswered.count == 3 && d.shortTransitions == 1, "pending responses, immediate transition but not overlap")
        check(PlannerSection.week.range(containing: at(167), calendar: cal) == week, "Monday to end of Sunday")
        let leap = cal.date(from: DateComponents(year: 2028, month: 2, day: 20))!
        let leapRange = PlannerSection.month.range(containing: leap, calendar: cal)
        check(LoadReport(leapRange, events: [], calendar: cal).days.count == 29, "leap February")
        let january = PlannerSection.month.range(containing: at(24 * 18), calendar: cal)
        check(january.start == at(24 * 18) && january.end == at(24 * 49), "month boundary")
        func intervalEvent(_ minutes: Int, for length: Int = 30) -> CalendarEvent {
            CalendarEvent(id: "m\(minutes)", title: "Test", startDate: at(9, minutes), endDate: at(9, minutes + length),
                          location: nil, bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false,
                          organizer: "Example", accountID: account, responseRequested: false)
        }
        let transitions = Workday(monday, events: [intervalEvent(0), intervalEvent(39), intervalEvent(79)], calendar: cal)
        check(transitions.shortTransitions == 1 && transitions.unanswered.isEmpty, "nine minutes counts but ten does not")
        let packed = LoadReport(week, events: [intervalEvent(0, for: 481)], calendar: cal)
        let focused = LoadReport(week, events: [intervalEvent(0, for: 480)], calendar: cal)
        check(packed.daysWithoutWindow == 1 && packed.longGaps == 4, "59 minutes too short")
        check(focused.daysWithoutWindow == 0 && focused.longGaps == 5, "exactly one hour")
        let otherAccount = CalendarEvent(id: one.id, title: "Other", startDate: at(9), endDate: at(10),
                                         location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                                         isAllDay: false, organizer: nil, accountID: UUID())
        let lanes = TimelineMeetingLayout.makeHourSlots(events: [one, otherAccount], sectionDate: monday, calendar: cal).flatMap(\.items)
        check(CalendarOverview.intervalLabel(one, calendar: cal) == "08:00–11:00", "full interval on parallel cards")
        check(Set(lanes.map(\.laneIndex)) == [0, 1], "collision across accounts")
        func grid(_ events: [CalendarEvent], popup: Bool = true) -> DayGrid {
            let slots = TimelineMeetingLayout.makeHourSlots(events: events, sectionDate: monday, calendar: cal,
                                                             startHour: 9, endHour: 18)
            return DayGrid(items: slots.flatMap(\.items), start: at(9), end: at(18), popup: popup)
        }
        // A visible non-blocking meeting and Focus Time must remain independently clickable.
        let freeCard = CalendarEvent(id: "free", title: "Free", startDate: at(17), endDate: at(18),
            location: nil, bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false,
            organizer: nil, accountID: account, isMarkedFree: true)
        let cancelled = event("cancelled", 17, 18, cancelled: true)
        let declined = event("declined", 17, 18, declined: true)
        let prior = event("prior", 16, 17)
        let lastHour = DateInterval(start: at(17), end: at(18))
        for popup in [true, false] {
            for rows in [[cancelled], [declined], [freeCard], [cancelled, declined, freeCard],
                         [prior, cancelled], [prior], [cancelled, event("replacement", 17, 18)]] {
                let work = Workday(monday, events: rows, calendar: cal)
                let slots = TimelineMeetingLayout.makeHourSlots(events: rows, sectionDate: monday,
                    calendar: cal, startHour: 9, endHour: 18)
                for now in [at(16), at(17, 30)] {
                    let available = work.available(after: now)
                    let layout = DayGrid(items: slots.flatMap(\.items), start: at(9), end: at(18),
                                         popup: popup, openings: available)
                    check(layout.focusSlots.map(\.interval) == available, "keep every bookable interval intact")
                    check(layout.cards.count == rows.count, "keep every visible event")
                    if rows.count == 2 && !rows.contains(where: { $0.id == prior.id }) {
                        check(layout.focusSlots.allSatisfy { $0.interval.end <= lastHour.start }, "replacement occupies the hour")
                    }
                    if rows.first?.id == prior.id && now == at(16) {
                        check(available == [lastHour], "free 17:00 to 18:00")
                    }
                    for width in [layout.minimumWidth, max(layout.minimumWidth, 310), 900] {
                        for slot in layout.focusSlots {
                            let f = layout.frame(for: slot, in: width)
                            check(f.width >= 112 && f.height >= 26, "readable focus button")
                            for card in layout.cards {
                                let c = layout.frame(for: card, in: width)
                                let spans = c.yOffset < f.yOffset + f.height && f.yOffset < c.yOffset + c.height
                                check(!spans || c.xOffset + c.width <= f.xOffset, "focus never covers a meeting")
                                if card.item.event.id == prior.id {
                                    check(c.width == width - 5, "adjacent event keeps full width")
                                }
                            }
                            if rows.count == 1 && rows[0].id == prior.id {
                                check(f.width == width, "adjacent free slot keeps full width")
                            }
                        }
                    }
                }
            }
        }
        func fullDay(_ events: [CalendarEvent], _ popup: Bool = true) -> DayGrid {
            let slots = TimelineMeetingLayout.makeHourSlots(events: events, sectionDate: monday, calendar: cal)
            return DayGrid(items: slots.flatMap(\.items), start: monday, end: at(24), popup: popup)
        }
        let ignored = [event("all", 0, 24, allDay: true), event("no", 7, 9, declined: true),
                       event("cancel", 8, 10, cancelled: true)]
        let emptyOpening = fullDay(ignored).opening(now: at(7), calendar: cal)
        check(emptyOpening.meeting == nil && emptyOpening.offset == 540, "empty day waits at 09:00 for real events")
        for popup in [true, false] {
            let morning = fullDay(ignored + [intervalEvent(45), intervalEvent(180)], popup)
            let first = morning.opening(now: at(7), calendar: cal)
            check(first.meeting == at(9, 45) && first.offset == morning.y(at(8, 45)), "first daily with one hour of context")
            check(morning.opening(now: at(10), calendar: cal).meeting == at(9, 45), "prioritize ongoing")
            check(morning.opening(now: at(10, 15), calendar: cal).meeting == at(12), "finished boundary")
            check(morning.opening(now: at(22), calendar: cal).meeting == at(12), "last meeting after work")
            check(morning.opening(now: at(-3), calendar: cal).meeting == at(9, 45), "tomorrow first event")
            check(morning.opening(now: at(28), calendar: cal).meeting == at(9, 45), "past day opens at first event")
        }
        check(grid([intervalEvent(5)]).opening(now: at(8), calendar: cal).offset == 0, "work-hours clipped")
        check(fullDay([event("early", 0, 1)]).opening(now: at(0), calendar: cal).offset == 0, "midnight clipped")
        let dense = fullDay([intervalEvent(0, for: 5), intervalEvent(5, for: 5), intervalEvent(10, for: 5), intervalEvent(15)])
        check(dense.y(at(9, 15)) - dense.opening(now: at(9, 15), calendar: cal).offset <= 100, "stretched rows keep target visible")
        let dailies = [intervalEvent(45), intervalEvent(60, for: 15), intervalEvent(75, for: 15), intervalEvent(90)]
        for popup in [true, false] {
            let dayGrid = grid(dailies, popup: popup)
            let cards = dayGrid.cards
            check(cards.map(\.columns) == [2, 2, 1, 1], "both columns released at 10:15")
            check(cards[0].frame(in: 320).width < cards[1].frame(in: 320).xOffset, "daily columns separated")
            check(cards[1].height >= 63 && cards[1].top + cards[1].height < cards[2].top, "15 minute daily fits")
            check(cards[2].top == dayGrid.y(at(10, 15)) + 1, "meeting tracks stretched grid")
            check(dayGrid.y(at(12)) - dayGrid.y(at(11)) == 60, "unoccupied hour keeps base scale")
        }
        let cascade = [intervalEvent(45, for: 60), intervalEvent(60), intervalEvent(75, for: 15),
                       intervalEvent(90), intervalEvent(120, for: 15)]
        let stair = grid(cascade).cards
        check(stair.map(\.depth) == [0, 1, 2, 1, nil], "popup staircase resets after overlap")
        check(stair[3].stemStart == stair[1].top + 12, "continuous branch when returning to a shallower step")
        check(zip(stair, stair.dropFirst()).allSatisfy { $0.top + $0.height < $1.top }, "separate steps")
        check(grid(cascade, popup: false).cards.map(\.columns) == [3, 3, 3, 3, 1], "full window keeps columns")
        let simultaneous = (0..<4).map { _ in
            CalendarEvent(id: "same", title: "Test", startDate: at(10), endDate: at(10, 15),
                          location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                          isAllDay: false, organizer: nil, accountID: UUID())
        }
        let sameStart = grid(simultaneous + [intervalEvent(75, for: 5), intervalEvent(80, for: 5)])
        check(Set(sameStart.cards.map(\.id)).count == 6, "account-scoped card identities")
        check(sameStart.cards.map(\.depth) == [0, 1, 2, 2, nil, nil], "bounded indentation")
        check(zip(sameStart.cards, sameStart.cards.dropFirst()).allSatisfy { $0.top + $0.height < $1.top },
              "equal starts and consecutive five-minute meetings never collide")
        check(sameStart.y(at(10, 15)) - sameStart.y(at(10)) == 240, "equal starts share one interval")
        // A cancelled record can coexist with its successor in one calendar snapshot.
        let replacement = event("reused", 10, 11)
        let oldRecord = event("reused", 10, 11, cancelled: true)
        let reusedPair = [oldRecord, replacement]
        let replyStates: [(MeetingResponseType, MeetingResponseAction?, String)] = [
            (.notResponded, nil, "unconfirmed"), (.accepted, .accept, "accepted"),
            (.tentative, .tentative, "unconfirmed"), (.declined, .decline, "declined")
        ]
        for (response, selected, status) in replyStates {
            let snapshot = replacement.withResponseType(.tentative)
            let live = replacement.withResponseType(response)
            let displayed = snapshot.currentOccurrence(in: [oldRecord, otherAccount, live])
            check(displayed?.responseType == response, "refresh an open invitation from the current occurrence")
            check(response.selectedReply == selected, "highlight only the actual response")
            check(response.attendanceKey == "meeting.attendance." + status, "attendance text follows the same state")
        }
        check(replacement.currentOccurrence(in: [event("reused", 12, 13)]) == nil, "never borrow a reply from another instance")
        check(oldRecord.currentOccurrence(in: [replacement]) == nil, "cancelled selection cannot become a replacement")
        check(replacement.currentOccurrence(in: [oldRecord])?.isEffectivelyCancelled == true, "cancellation disables reply controls")
        let activeDay = Workday(monday, events: reusedPair, calendar: cal)
        check(activeDay.conflicts.isEmpty && activeDay.meetings.count == 1, "cancelled row is display-only for conflicts")
        check(Workday(monday, events: [oldRecord], calendar: cal).occupied.isEmpty, "cancelled slot remains bookable")
        func separate(_ cards: [DayGrid.Card], width: Double) -> Bool {
            let frames = cards.map { $0.frame(in: width) }
            for (i, a) in frames.enumerated() {
                for b in frames.dropFirst(i + 1) {
                    if a.xOffset < b.xOffset + b.width && b.xOffset < a.xOffset + a.width &&
                        a.yOffset < b.yOffset + b.height && b.yOffset < a.yOffset + a.height { return false }
                }
            }
            return true
        }
        for popup in [true, false] {
            for pair in [reusedPair, [replacement, oldRecord], [event("other", 10, 11, cancelled: true), replacement],
                         [event("Отменено: Дейли", 10, 11), replacement], [event("reused", 10, 12, declined: true), replacement]] {
                let cards = grid(pair, popup: popup).cards
                check(cards.count == 2 && Set(cards.map(\.id)).count == 2, "visible rows have independent identities")
                check(cards.first?.item.event == replacement && cards.map(\.columns) == [2, 2], "live card first, struck card alongside")
                check(separate(cards, width: 276) && separate(cards, width: 620), "replacement never covers struck card")
            }
            let chain = grid([event("reused", 9, 11, cancelled: true), replacement, intervalEvent(75),
                              event("reused", 11, 12)], popup: popup).cards
            check(chain.count == 4 && Set(chain.map(\.id)).count == 4, "repeated IDs in a cascade")
            check(separate(chain, width: popup ? 276 : 540) && chain.last?.columns == 1, "release columns after cancellation")
            let duplicate = grid([oldRecord, oldRecord, replacement], popup: popup).cards
            check(Set(duplicate.map(\.id)).count == 3 && separate(duplicate, width: 480), "identical stale rows cannot alias")
            let clipped = grid([event("old", 6, 8, cancelled: true), event("bridge", 7, 10), replacement], popup: popup)
            check(clipped.cards.map(\.columns) == [1, 1], "off-screen cancellation does not consume a column")
        }
        let busyRow = AttendeeAvailability(email: "", mergedFreeBusy: "00204", windowStart: at(9), intervalMinutes: 30)
        check(busyRow.status(in: DateInterval(start: at(9, 15), end: at(10))) == .free, "boundary at first busy slot")
        check(busyRow.status(in: DateInterval(start: at(9, 15), end: at(10, 1))) == .busy, "one minute overlap")
        check(busyRow.status(in: DateInterval(start: at(11), end: at(11, 30))) == .unknown, "unknown code")
        check(busyRow.status(in: DateInterval(start: at(11), end: at(12))) == .unknown, "truncated availability")
        check(report.load == 9 && report.capacity == 2700, "workload share")
        check(report.heat(weekday: 2, hour: 10) == 100 && report.heat(weekday: 2, hour: 17) == 0, "heatmap")
        check(report.breakdown { $0.organizer! }.first?.1 == 300, "organizer union")
        check(report.longest == 300 && report.longGaps == 5, "continuous blocks")
        func diff(_ old: [CalendarEvent], _ new: [CalendarEvent]) -> ScheduleChange? {
            ScheduleChange.compare(old: old, new: new, overlap: week, now: monday).first?.0
        }
        check(diff([], [one]) == .invitation, "new")
        check(diff([one], [event("one", 9, 11)]) == .moved, "moved")
        check(diff([one], [event("one", 8, 11, cancelled: true)]) == .cancelled, "cancel")
        check(diff([one], []) == nil && diff([one], [one]) == nil, "missing or unchanged")
        check(diff([], [event("far", 170, 172)]) == nil, "window rolls forward")
        let a = ResolvedAttendee(displayName: "A", email: "a@example.org", jobTitle: nil)
        let b = ResolvedAttendee(displayName: "B", email: "b@example.org", jobTitle: nil)
        let group = ParticipantGroup(name: "Team", required: [a], optional: [b])
        let draft = group.adding(to: group.adding(to: MeetingDraft()))
        check(draft.requiredAttendees == [a] && draft.optionalAttendees == [b], "roles and duplicates")
        let request = OWACreateCalendarEventPayload.createEventJSON(title: "Focus Time", agenda: "", location: "",
                    start: at(13), end: at(14), requiredAttendees: [], optionalAttendees: [],
                    folderIdentifier: nil, timezoneID: "Russian Standard Time")
        let requestText = String(data: try! JSONSerialization.data(withJSONObject: request), encoding: .utf8)!
        check(!requestText.contains("RequiredAttendees") && !requestText.contains("Location") && requestText.contains("DistinguishedFolderId"),
              "no invites or room")
        let moved = event("one", 9, 12)
        let moveAlert = CalendarAlert.summary([(.moved, moved)], prior: [one], russian: true, zone: cal.timeZone)
        check(moveAlert?.body.contains("14.12 08:00–11:00 → 14.12 09:00–12:00") == true, "old and new time")
        let updatedEnd = CalendarAlert.summary([(.moved, event("one", 8, 12))], prior: [one], russian: true, zone: cal.timeZone)
        check(updatedEnd?.body.contains("08:00–11:00 → 14.12 08:00–12:00") == true, "end only")
        let batch = CalendarAlert.summary([(.invitation, one), (.moved, two), (.cancelled, three)],
                                          prior: [], russian: true, zone: cal.timeZone)
        check(batch?.body == "Новых · 1   Переносов · 1   Отмен · 1", "group by type")
        check(CalendarAlert.summary([], prior: [], russian: true, zone: cal.timeZone) == nil, "no empty alert")
        check(await CalendarAlert.sample(russian: false).deliver(to: TestCenter()), "sample notification")
        check(await moveAlert?.deliver(to: TestCenter(reject: true)) == false, "delivery error")
        let empty = try OWAServiceResponse.calendarItems(from: Data(#"{"Body":{"Items":[]}}"#.utf8))
        check(empty.isEmpty, "explicitly empty")
        for payload in [
            #"{}"#, #"{"Body":{}}"#, #"{"Body":{"Items":null}}"#,
            #"{"Body":{"ResponseClass":"Error","Items":[]}}"#,
            #"{"Body":{"ResponseCode":"ErrorAccessDenied","Items":[]}}"#,
            #"{"Body":{"IncludesLastItemInRange":false,"Items":[]}}"#,
            #"{"Body":{"MoreAvailable":true,"Items":[]}}"#,
            #"{"Body":{"IsTruncated":true,"Items":[]}}"#
        ] {
            check((try? OWAServiceResponse.calendarItems(from: Data(payload.utf8))) == nil, "incomplete response")
        }
        let provider = TestCalendar()
        let mapper = try OWACalendarProvider(account: provider.account, password: "")
        let example = Data(#"""
        {"Body":{"ResponseCode":"NoError","Items":[
            {"ItemId":{"Id":"busy"},"SeriesId":"series","IsResponseRequested":true,"Start":"2026-12-14T06:00:00Z","End":"2026-12-14T07:00:00Z"},
            {"ItemId":{"Id":"free"},"CalendarItemType":"Exception","Start":"2026-12-14T06:30:00Z","End":"2026-12-14T09:00:00Z","LegacyFreeBusyStatus":"Free"},
            {"IsAllDayEvent":true,"Start":"2026-12-13T21:00:00Z","End":"2026-12-14T21:00:00Z","LegacyFreeBusyStatus":"Free"},
            {"Start":"invalid","End":"2026-12-14T09:00:00Z"},
            {"Start":"2026-12-14T09:00:00Z","End":"2026-12-14T08:00:00Z"},
            {"IsRecurring":false,"Start":"2026-12-14T07:00:00Z","End":"2026-12-14T08:00:00Z","LegacyFreeBusyStatus":"Tentative"}
        ]}}
        """#.utf8)
        let raw = try OWAServiceResponse.calendarItems(from: example)
        let untitled = try await mapper.mapItem(raw[0])
        let free = try await mapper.mapItem(raw[1])
        let dayInfo = try await mapper.mapItem(raw[2])
        let tentative = try await mapper.mapItem(raw[5])
        let split = LoadReport(week, events: [untitled, tentative, one, free], calendar: cal)
        check(split.totals(recurring: true).minutes == 60 && split.totals(recurring: false).count == 1, "recurrence from Exchange")
        check(split.totals(recurring: nil).count == 1 && free.isRecurring == true, "unknown and exception")
        let restored = try JSONDecoder().decode(CalendarEvent.self, from: JSONEncoder().encode(untitled))
        check(restored.isRecurring == true && restored.responseRequested == true && restored.withResponseType(.accepted).isRecurring == true, "cache and RSVP preserve recurrence")
        check(!untitled.title.isEmpty && untitled.startDate == at(9), "untitled meeting is busy")
        check((try? await mapper.mapItem(raw[3])) == nil, "invalid start")
        check((try? await mapper.mapItem(raw[4])) == nil, "negative duration")
        check(diff([], [tentative]) == nil, "no repeated alert for ephemeral ID")
        let schedule = Workday(monday, events: [untitled, free, dayInfo, tentative], calendar: cal)
        check(!schedule.hasDayBlock && schedule.busy == 120 && schedule.gaps.first?.start == at(11), "free, busy, tentative")
        check(Workday.overlaps(untitled, with: [free, dayInfo]).isEmpty, "free never conflicts")
        check(free.withDetails(CalendarEventDetails(attendees: [])).withResponseType(.accepted).isMarkedFree, "copies preserve availability")
        let decoded = try JSONDecoder().decode(CalendarEvent.self, from: JSONEncoder().encode(free))
        let legacy = try JSONDecoder().decode(CalendarEvent.self, from: JSONEncoder().encode(untitled))
        check(decoded.isMarkedFree && !legacy.isMarkedFree, "cache compatibility")
        let defaults = UserDefaults.standard
        let key = "calendarAccounts"
        let old = defaults.data(forKey: key)
        defer { defaults.set(old, forKey: key) }
        defaults.set(try JSONEncoder().encode([provider.account]), forKey: key)
        let service = CalendarService(providers: [provider], eventCacheStore: EventCacheStore(userDefaults: UserDefaults(suiteName: "PlannerChecks.cache")!),
                                      notificationService: TestNotifications(), customMeetingReminders: TestReminder(),
                                      startBackgroundTasks: false)
        let soundKey = "meetingReminderSound"
        let storedSound = defaults.object(forKey: soundKey)
        defer { defaults.set(storedSound, forKey: soundKey) }
        defaults.removeObject(forKey: soundKey)
        check(service.meetingReminderSound == .purr, "Purr on a fresh install")
        defaults.set("unknown", forKey: soundKey)
        check(service.meetingReminderSound == .purr, "invalid saved sound falls back to Purr")
        for sound in MeetingReminderSound.allCases {
            service.meetingReminderSound = sound
            check(service.meetingReminderSound == sound, "retain selected sound, including silent")
        }
        check(SyncStatus.offlineCached("test").needsManualRetry && SyncStatus.error("test").needsManualRetry,
              "toolbar recovery available with or without cache")
        check(SyncStatus.authenticationRequired.needsManualRetry, "auth retry available in toolbar")
        check(!SyncStatus.lastSynced(Date()).needsManualRetry && !SyncStatus.syncing.needsManualRetry &&
              !SyncStatus.certificateTrustRequired(host: "example.invalid", fingerprint: "test").needsManualRetry,
              "respect hidden toolbar action outside retry states")
        let id = provider.account.id
        var date = cal.date(byAdding: .day, value: 1, to: Date())!
        while cal.isDateInWeekend(date) { date = cal.date(byAdding: .day, value: 1, to: date)! }
        let block = DateInterval(start: cal.date(bySettingHour: 10, minute: 0, second: 0, of: date)!, duration: 3600)
        check(await service.reserve(block, accountID: id) == .unavailable, "no live data")
        await service.performSyncForTests()
        check(await service.reserve(block, accountID: UUID()) == .unavailable, "unknown account")
        await provider.setEvents([CalendarEvent(id: "late", title: "Taken", startDate: block.start, endDate: block.end,
            location: nil, bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false, organizer: nil, accountID: id)])
        check(await service.reserve(block, accountID: id) == .unavailable, "conflict arriving after sync")
        check(await provider.writes == 0, "conflict prevented write")
        await provider.setEvents([])
        let readsBeforeBooking = await provider.reads
        check(await service.reserve(block, accountID: id) == .reserved, "successful reservation")
        check(await provider.reads == readsBeforeBooking + 1, "availability preflight only after a confirmed write")
        check(await service.reserve(block, accountID: id) == .pending, "double booking")
        check(await provider.writes == 1, "one write")
        let another = DateInterval(start: block.end, duration: 1800)
        let third = DateInterval(start: another.end, duration: 3600)
        let test = CalendarService(providers: [provider], eventCacheStore: MemoryCalendarCache(),
                                   notificationService: TestNotifications(), customMeetingReminders: TestReminder(),
                                   startBackgroundTasks: false)
        await test.performSyncForTests()
        await provider.configure(.failBeforeWrite)
        check(await test.reserve(another, accountID: id) == .verificationFailed, "read failed before write")
        check(await provider.writes == 1, "no write on failure")
        await provider.configure(.lostWithoutSave)
        check(await test.reserve(another, accountID: id) == .unknown, "ambiguous result")
        check(await test.reserve(another, accountID: id) == .pending, "ambiguous write held")
        check(await provider.writes == 2, "no automatic second submission")
        await provider.configure(.lostReply)
        check(await test.reserve(third, accountID: id) == .reserved, "recover stored event without retry")
        check(await provider.writes == 3, "single write after lost reply")
        let serialization = OWAServicePolicy.classify(status: 500, data: Data("OwaSerializationException".utf8), retryAfter: nil)
        check(serialization?.kind == "schema" && serialization?.retryable == false, "never retry schema errors")
        let busy = OWAServicePolicy.classify(status: 200, data: Data(#"{"Body":{"ResponseCode":"ErrorServerBusy","BackOffMilliseconds":"3200"}}"#.utf8), retryAfter: "2")
        check(busy?.kind == "throttled" && busy?.wait == 3.2, "server hold overrides shorter Retry-After")
        check(OWAServicePolicy.classify(status: 503, data: Data(), retryAfter: "25")?.wait == 25, "honor retry-after")
        check(OWAServicePolicy.classify(status: 500, data: Data(), retryAfter: nil)?.retryable == true, "infra read eligible")
        check(!OWAServicePolicy.reads.contains("CreateItem") && !OWAServicePolicy.reads.contains("CreateCalendarEvent"), "no automatic write retry on overload")
        let created = OWAServiceWriteResult.inspect(Data(#"{"Body":{"ResponseMessages":{"Items":[{"Items":[{"ItemId":{"Id":"new"}}]}]}}}"#.utf8))
        check(created.sawReceipt && created.created?.id == "new", "item receipt")
        for value in [#"{"Body":{"ResponseClass":"Error","ResponseCode":"NoError"}}"#,
                      #"{"Body":{"ResponseCode":"Unexpected"}}"#, #"{"Body":{"unrelated":{"ResponseCode":"NoError"}}}"#] {
            check(!OWAServiceWriteResult.inspect(Data(value.utf8)).sawReceipt, "reject false positive receipt")
        }
        let okOutcome = OWAServiceWriteResult.inspect(Data(#"{"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"NoError","ResponseClass":"Success"}]}}}"#.utf8))
        check(okOutcome.sawReceipt && okOutcome.failureCode == nil, "accept server receipt")
        for bad in [#"{}"#, #"<html>login</html>"#, #"{"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"ErrorAccessDenied"}]}}}"#,
                    #"{"Body":{"ResponseMessages":{"Items":[{"ResponseCode":"ErrorStaleObject"}]}}}"#] {
            let outcome = OWAServiceWriteResult.inspect(Data(bad.utf8))
            check(!(outcome.sawReceipt && outcome.failureCode == nil), "reject unconfirmed write response")
        }
        let appointment = OWACreateCalendarEventPayload.createEventJSON(title: "Focus Time", agenda: "", location: "",
            start: block.start, end: block.end, requiredAttendees: [], optionalAttendees: [],
            folderIdentifier: nil, timezoneID: "Russian Standard Time")
        let encoded = OWAClient.serializeJSONTypeFirst(appointment)
        check(encoded.hasPrefix(#"{"__type":"CreateItemJsonRequest:#Exchange""#) && encoded.contains(#""BaseFolderId":{"__type":"DistinguishedFolderId:#Exchange""#), "type-first serialization")
        check(encoded.contains(".000") && encoded.contains("SendMeetingInvitations") && !encoded.contains("Reminder"), "minimal write schema with milliseconds")
        let appointmentBody = ((appointment["Body"] as? [String: Any])?["Items"] as? [[String: Any]])?.first ?? [:]
        check(appointmentBody["Subject"] as? String == "Focus Time" && appointmentBody["RequiredAttendees"] == nil
              && appointmentBody["FreeBusyType"] as? String == "Busy", "personal appointment schema")
        for code in [URLError.Code.cannotConnectToHost, .notConnectedToInternet, .dnsLookupFailed, .cannotFindHost] {
            check(OWAServicePolicy.unreachable(URLError(code)), "connection never established")
        }
        for code in [URLError.Code.timedOut, .networkConnectionLost, .cancelled, .secureConnectionFailed] {
            check(!OWAServicePolicy.unreachable(URLError(code)), "never authorize a blind resend")
        }
        for action in [MeetingResponseAction.accept, .tentative, .decline] {
            for mode in [TestCalendar.Mode.failBeforeWrite, .lostReply, .missing] {
                let backend = TestCalendar()
                let invitation = CalendarEvent(id: "recurring", title: "Test", startDate: block.start, endDate: block.end,
                    location: nil, bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false,
                    organizer: "Example", accountID: backend.account.id, isRecurring: true)
                await backend.setEvents([invitation])
                defaults.set(try JSONEncoder().encode([backend.account]), forKey: key)
                let client = CalendarService(providers: [backend], eventCacheStore: MemoryCalendarCache(),
                    notificationService: TestNotifications(), customMeetingReminders: TestReminder(), startBackgroundTasks: false)
                await client.performSyncForTests()
                await backend.configure(mode)
                do {
                    try await client.respondToMeeting(invitation, action: action)
                    check(false, "failed reply must never show success")
                } catch CalendarService.ReplyProblem.offline {
                    check(mode == .failBeforeWrite, "connection failure is distinct")
                } catch CalendarService.ReplyProblem.unconfirmed {
                    check(mode != .failBeforeWrite, "delivery uncertain")
                }
                check(client.events.first?.responseType == invitation.responseType, "unchanged after failure")
                await backend.configure(.normal)
                await client.performSyncForTests()
                check(await backend.replies == 1, "reconnection never sends a reply on its own")
                do {
                    try await client.respondToMeeting(invitation, action: action)
                    check(mode == .failBeforeWrite, "explicit retry only after unreachable host")
                    check(await backend.replies == 2, "one manual retry")
                } catch CalendarService.ReplyProblem.pending {
                    check(mode != .failBeforeWrite, "unknown delivery stays locked")
                    check(await backend.replies == 1, "no duplicate after uncertain delivery")
                }
            }
        }
        for (action, name) in [(MeetingResponseAction.accept, "AcceptItem"), (.decline, "DeclineItem"), (.tentative, "TentativelyAcceptItem")] {
            let when = action == .tentative ? third : nil
            let replyJSON = OWACreateCalendarEventPayload.replyJSON(itemId: "item&", changeKey: "ck", action: action,
                proposal: when, timezoneID: "Russian Standard Time")
            let replyText = String(data: try! JSONSerialization.data(withJSONObject: replyJSON), encoding: .utf8)!
            let replyItem = ((replyJSON["Body"] as? [String: Any])?["Items"] as? [[String: Any]])?.first ?? [:]
            let reference = replyItem["ReferenceItemId"] as? [String: Any]
            // Only the item id is sent: Exchange rotates the ChangeKey after an answer, so a
            // cached key would make the next reply fail as stale.
            check(replyItem["__type"] as? String == "\(name):#Exchange" && reference?["Id"] as? String == "item&"
                  && reference?["ChangeKey"] == nil, "reply schema \(name)")
            check((replyItem["ProposedStart"] != nil) == (when != nil) && (replyItem["ProposedEnd"] != nil) == (when != nil), "proposal fields")
            check(!replyText.contains("Attendees"), "reply touches one occurrence only")
            let backend = TestCalendar()
            let invitation = CalendarEvent(id: "test", title: "Test", startDate: block.start, endDate: block.end, location: nil, bodyPreview: nil,
                joinURL: nil, platform: .generic, isAllDay: false, organizer: "Example", accountID: backend.account.id, changeKey: "v1")
            await backend.setEvents([invitation])
            defaults.set(try JSONEncoder().encode([backend.account]), forKey: key)
            let client = CalendarService(providers: [backend], eventCacheStore: MemoryCalendarCache(), notificationService: TestNotifications(),
                                         customMeetingReminders: TestReminder(), startBackgroundTasks: false)
            await client.performSyncForTests()
            let readsBeforeReply = await backend.reads
            try await client.respondToMeeting(invitation, action: action, proposal: when)
            check(await backend.reads == readsBeforeReply, "reply consumes no synchronous read")
            check(invitation.currentOccurrence(in: client.events)?.responseType.selectedReply == action,
                  "open card follows acknowledged reply")
            check(await backend.proposed == when, "proposal interval")
            let verified = await backend.rows
            check(client.events.first?.responseType == (action == .accept ? .accepted : action == .decline ? .declined : .tentative),
                  "answer applied from the server receipt \(name)")
            check(action == .decline ? verified.isEmpty : verified.first?.responseType == client.events.first?.responseType,
                  "declined rows drop from the schedule \(name)")
            do {
                try await client.respondToMeeting(invitation, action: action, proposal: when)
                check(false, "no duplicate reply")
            } catch { check(await backend.replies == 1, "one reply \(name)") }
            // A provider that reports success without a server answer is no longer possible:
            // the receipt is now checked in the client, so only real rejections remain here.
            for failure in [TestCalendar.Mode.endpoint404, .denied] {
                let failed = TestCalendar()
                let original = CalendarEvent(id: "test", title: "Test", startDate: block.start, endDate: block.end,
                    location: nil, bodyPreview: nil, joinURL: nil, platform: .generic, isAllDay: false,
                    organizer: "Example", accountID: failed.account.id, changeKey: "v1")
                await failed.setEvents([original])
                defaults.set(try JSONEncoder().encode([failed.account]), forKey: key)
                let calendar = CalendarService(providers: [failed], eventCacheStore: MemoryCalendarCache(),
                    notificationService: TestNotifications(), customMeetingReminders: TestReminder(), startBackgroundTasks: false)
                await calendar.performSyncForTests()
                await failed.configure(failure)
                do {
                    try await calendar.respondToMeeting(original, action: action, proposal: when)
                    check(false, "unverified response \(name) \(failure)")
                } catch {
                    check(await failed.replies == 1, "single failed reply \(name) \(failure)")
                    check(calendar.events.first?.responseType == original.responseType, "no optimistic mutation on failure ")
                }
            }
        }
        for mode in [TestCalendar.Mode.endpoint404, .missing, .denied] {
            let backend = TestCalendar()
            defaults.set(try JSONEncoder().encode([backend.account]), forKey: key)
            let client = CalendarService(providers: [backend], eventCacheStore: MemoryCalendarCache(), notificationService: TestNotifications(),
                                         customMeetingReminders: TestReminder(), startBackgroundTasks: false)
            await backend.configure(mode)
            await client.performSyncForTests()
            let result = await client.reserve(block, accountID: backend.account.id)
            check(result == (mode == .endpoint404 ? .endpointMissing : mode == .denied ? .denied : .unknown), "failed appointment: \(mode)")
            check(await client.reserve(block, accountID: backend.account.id) == .pending, "repeat held")
            check(await backend.writes == 1, "one POST only")
        }
        defaults.set(try JSONEncoder().encode([provider.account]), forKey: key)
        let sample = SampleCalendar(russian: true)
        let preview = CalendarService.demo(sample, notifications: TestNotifications())
        await preview.reloadDemo()
        let next = SampleCalendar.nextDay(after: Date(), calendar: cal)
        let previewDay = Workday(next, events: preview.events, calendar: cal)
        check(preview.isDemo && preview.accounts.first?.serverURL == "", "no server in preview")
        check(previewDay.conflicts.count == 1 && previewDay.outside == 0, "demo layout")
        check(SampleCalendar.nextDayOffset(after: at(24 * 4 + 16), calendar: cal) == 3, "demo skips weekend")
        check(SampleCalendar.nextDayOffset(after: monday, calendar: cal) == 1, "demo weekday")
        let detail = try await preview.loadDetails(for: previewDay.meetings[0])
        check(detail.body != nil && detail.attendees.count == 2, "offline sample details")
        check(detail.attendees.allSatisfy { $0.email == nil }, "no sample mailing addresses")
        // A wide native segmented picker can move the entire VStack over the divider.
        for language in [AppLanguage.russian, .english] {
            let localization = LocalizationService(selectedLanguage: language)
            check(localization.tr("popover.sync.now") == (language == .russian ? "Синхронизировать календарь" : "Sync calendar"), "calendar sync command")
            check(localization.tr("updates.check") == (language == .russian ? "Проверить обновление приложения" : "Check for app updates"), "app check command")
            try await checkSettingsNavigation(preview, localization, check: check)
            let demoKey = "PlannerChecks.popup." + UUID().uuidString
            let demoPrefs = UserDefaults(suiteName: demoKey)!
            defer { demoPrefs.removePersistentDomain(forName: demoKey) }
            var requestedWindow = false
            let panel = PopoverView(demoMode: true, setWindowRequest: { _ in requestedWindow = true })
                .environmentObject(preview)
                .environmentObject(localization)
                .environmentObject(UpdateCheckService())
                .defaultAppStorage(demoPrefs)
                .environmentObject(AppearanceService())
                .environment(\.locale, localization.locale)
            let panelHost = NSHostingController(rootView: panel)
            let compact = PopoverSize.Preset.compact.size
            let proposal = CGSize(width: compact.width, height: compact.height)
            check(panelHost.sizeThatFits(in: proposal) == proposal, "compact demo size \(language)")
            panelHost.view.frame = NSRect(origin: .zero, size: proposal)
            panelHost.view.layoutSubtreeIfNeeded()
            func footerButtons(_ view: NSView) -> [CGRect] {
                if view is NSButton {
                    let rect = view.convert(view.bounds, to: panelHost.view)
                    return rect.minY > proposal.height - 40 ? [rect] : []
                }
                return view.subviews.flatMap { footerButtons($0) }
            }
            let buttons = footerButtons(panelHost.view).sorted { $0.minX < $1.minX }
            check(buttons.count >= 2 && buttons[0].width > 90 && buttons[0].minX >= 10 &&
                  buttons[0].maxX < buttons[1].minX && buttons[1].maxX <= proposal.width,
                  "window and setup buttons fit in compact footer \(language)")
            // Drive the real chart and Back buttons in an offscreen demo, with no Exchange account.
            let demoWindow = NSWindow(contentRect: panelHost.view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            demoWindow.isReleasedWhenClosed = false
            demoWindow.contentViewController = panelHost
            func toolbar(_ view: NSView) -> [NSButton] {
                if let button = view as? NSButton {
                    return button.convert(button.bounds, to: panelHost.view).minY < 34 ? [button] : []
                }
                return view.subviews.flatMap { toolbar($0) }
            }
            func layout() async throws {
                try await Task.sleep(for: .milliseconds(120))
                panelHost.view.layoutSubtreeIfNeeded()
            }
            try await layout()
            // The default demo toolbar starts with Focus Time, then analytics.
            let initial = toolbar(panelHost.view).sorted {
                $0.convert($0.bounds, to: panelHost.view).minX < $1.convert($1.bounds, to: panelHost.view).minX
            }
            check(initial.count == 6, "demo toolbar buttons available \(language)")
            initial[1].performClick(nil)
            try await layout()
            let active = toolbar(panelHost.view)
            check(active.count == initial.count + 1 && !requestedWindow, "chart stays in popover \(language)")
            let back = active.first { $0.convert($0.bounds, to: panelHost.view).minX < 20 }
            check(back != nil, "inline Back button \(language)")
            back?.performClick(nil)
            try await layout()
            check(toolbar(panelHost.view).count == initial.count && !requestedWindow, "Back restores calendar \(language)")
            withExtendedLifetime(demoWindow) {}
            let request = PlannerWindowRequest(demo: true, date: next, selected: previewDay.meetings.first)
            let window = PlannerWindow(service: preview, request: request)
                .environmentObject(localization).environment(\.locale, localization.locale)
            let windowHost = NSHostingController(rootView: window)
            let minimum = CGSize(width: 760, height: 610)
            let size = windowHost.sizeThatFits(in: minimum)
            check(size.width <= minimum.width && size.height <= minimum.height, "day and details fit \(language)")
            for section in [PlannerSection.week, .month] {
                let overview = CalendarOverview(section: section, date: .constant(next), openDay: { _, _ in })
                    .environmentObject(preview).environmentObject(localization)
                let host = NSHostingController(rootView: overview)
                let available = CGSize(width: 760, height: 500)
                let fitting = host.sizeThatFits(in: available)
                check(fitting.width <= available.width && fitting.height <= available.height, "overview fits \(section) \(language)")
            }
            let analytics = AnalyticsView(compact: true).environmentObject(preview).environmentObject(localization)
            let chartHost = NSHostingController(rootView: analytics)
            let chartSize = chartHost.sizeThatFits(in: CGSize(width: compact.width, height: 480))
            check(chartSize.width <= compact.width && chartSize.height <= 480, "inline demo analytics \(language)")
            // Check live-mode layout against an in-memory provider, without Exchange or user defaults.
            let liveChart = AnalyticsView(compact: true, initialPeriod: 3)
                .environmentObject(service).environmentObject(localization)
            let liveHost = NSHostingController(rootView: liveChart)
            let liveSize = liveHost.sizeThatFits(in: CGSize(width: compact.width, height: 480))
            check(!service.isDemo && liveSize.width <= compact.width && liveSize.height <= 480,
                  "inline live analytics \(language)")
            func stripSize(pending: Bool?, conflicts: Bool?, summary: Bool = true) -> CGSize {
                let key = "PlannerChecks.strip." + UUID().uuidString
                let prefs = UserDefaults(suiteName: key)!
                defer { prefs.removePersistentDomain(forName: key) }
                prefs.set(summary, forKey: "planner.summary")
                if let pending { prefs.set(pending, forKey: "planner.showUnanswered") }
                if let conflicts { prefs.set(conflicts, forKey: "planner.showConflicts") }
                let strip = DayStrip(day: previewDay, ready: true, now: Date(), focus: {}, select: { _ in })
                    .environmentObject(localization).defaultAppStorage(prefs)
                let controller = NSHostingController(rootView: strip)
                return controller.sizeThatFits(in: CGSize(width: 350, height: 200))
            }
            let base = stripSize(pending: nil, conflicts: nil)
            let hidden = stripSize(pending: false, conflicts: false)
            let pending = stripSize(pending: true, conflicts: false)
            let conflicts = stripSize(pending: false, conflicts: true)
            let both = stripSize(pending: true, conflicts: true)
            check(stripSize(pending: true, conflicts: true, summary: false) == hidden, "hidden summary suppresses counters \(language)")
            check(base == hidden, "daily counts are opt-in \(language)")
            check(pending.height > hidden.height && conflicts.height > hidden.height, "independent daily counts \(language)")
            check(both.width <= 350 && both.height == pending.height, "labeled counts fit on one row \(language)")
            let editor = FocusEditor(day: previewDay, suggested: previewDay.gaps.first?.start) {}
                .environmentObject(preview)
                .environmentObject(localization)
                .environment(\.locale, localization.locale)
            let host = NSHostingController(rootView: editor)
            func controls(in view: NSView) -> [NSView] {
                if view is NSSegmentedControl || view is NSScrollView { return [view] }
                return view.subviews.flatMap { controls(in: $0) }
            }
            for width in [FocusEditor.previewWidth] + PopoverSize.Preset.allCases.map({ CGFloat($0.size.width) }) {
                host.view.frame = NSRect(x: 0, y: 0, width: width, height: 460)
                host.view.layoutSubtreeIfNeeded()
                let views = controls(in: host.view)
                let fits = views.allSatisfy { view in
                    let rect = view.convert(view.bounds, to: host.view)
                    return rect.minX >= FocusEditor.inset - 1 && rect.maxX <= width - FocusEditor.inset + 1
                }
                check(fits && views.contains { $0 is NSScrollView }, "Focus Time insets \(language) \(width)")
            }
        }
        let slot = previewDay.options(after: Date(), minutes: 60, calendar: cal)[0]
        check(await preview.reserve(slot, accountID: sample.account.id) == .reserved, "demo booking")
        let checkRows = try await sample.fetchEvents(from: slot.start, to: slot.end)
        check(checkRows.count == 1 && checkRows[0].title == "Focus Time", "demo reservation exists")
        await preview.reloadDemo()
        check(preview.events.contains { $0.id == checkRows[0].id }, "demo persists across panel reopen")
        check(await provider.writes == 3, "demo never writes to other provider")
        let before = try await sample.fetchEvents(from: next, to: cal.date(byAdding: .day, value: 7, to: next)!)
        let range = DateInterval(start: next, end: cal.date(byAdding: .day, value: 7, to: next)!)
        let demoReport = LoadReport(range, events: before, calendar: cal)
        check(demoReport.load > 0 && demoReport.load <= 100 && demoReport.focus >= 60, "demo report")
        check(Workday(next, events: checkRows, calendar: cal).options(after: Date(), minutes: 60, calendar: cal).allSatisfy {
            $0.start >= slot.end || $0.end <= slot.start
        }, "taken slots no longer offered")
        let first = TestCalendar()
        let second = TestCalendar()
        defaults.set(try JSONEncoder().encode([first.account, second.account]), forKey: key)
        let combined = CalendarService(providers: [first, second], eventCacheStore: MemoryCalendarCache(),
                                       notificationService: TestNotifications(), customMeetingReminders: TestReminder(),
                                       startBackgroundTasks: false)
        await combined.performSyncForTests()
        await second.configure(.incomplete)
        check(await combined.reserve(block, accountID: first.account.id) == .verificationFailed, "partial second calendar")
        check(await first.writes == 0, "no write on truncation")
        await second.configure(.normal)
        let taken = CalendarEvent(id: "conflict", title: "Taken", startDate: block.start, endDate: block.end,
                                  location: nil, bodyPreview: nil, joinURL: nil, platform: .generic,
                                  isAllDay: false, organizer: nil, accountID: second.account.id)
        await second.setEvents([taken])
        check(await combined.reserve(block, accountID: first.account.id) == .unavailable, "cross-calendar conflict")
        check(await first.writes == 0, "second calendar prevents first write")
        await combined.performSyncForTests()
        await second.configure(.incomplete)
        await combined.performSyncForTests()
        check(combined.events == [taken], "preserve old schedule on partial result")
        check(!combined.ready(for: Workday(date, events: combined.events, calendar: cal), now: Date()), "stale schedule cannot prove availability")
        let missing = CalendarService(providers: [first], eventCacheStore: MemoryCalendarCache(),
                                      notificationService: TestNotifications(), customMeetingReminders: TestReminder(),
                                      startBackgroundTasks: false)
        await missing.performSyncForTests()
        check(await missing.reserve(another, accountID: first.account.id) == .unavailable, "missing provider")
        check(await first.writes == 0, "no unverified appointments")
        defaults.set(try JSONEncoder().encode([first.account]), forKey: key)
        let reviewing = CalendarService(providers: [first], eventCacheStore: MemoryCalendarCache(),
                                       notificationService: TestNotifications(), customMeetingReminders: TestReminder(),
                                       startBackgroundTasks: false)
        let vm = CreateMeetingViewModel(calendarService: reviewing, accountID: first.account.id)
        vm.draft.title = "Focus Time"
        let target = FreeSlot(start: block.start.addingTimeInterval(-1800), end: block.end)
        vm.selectedSlot = target
        vm.slotsSearched = true
        vm.freeSlots = [FreeSlot(start: target.start, end: block.start)]
        vm.isLoadingSlots = false
        check(vm.selectedSlotHasConflict, "extended meeting beyond free suggestion")
        await vm.findSlots()
        check(vm.selectedSlot?.id == target.id, "slot survives refreshed availability")
        await first.configure(.normal)
        await first.setEvents([taken])
        await vm.createMeeting()
        let warnedWrites = await first.writes
        check(warnedWrites == 0 && vm.review?.conflicts.count == 1, "late conflict requires approval")
        let previousReview = vm.review!
        vm.review = nil
        vm.selectedSlot = FreeSlot(start: target.start, end: block.start)
        await vm.createMeeting(confirming: previousReview)
        check(await first.writes == 0, "approval does not transfer to changed times")
        let clean = await reviewing.reviewMeeting(vm.draft, slot: vm.selectedSlot!, accountID: first.account.id)
        check(!clean.needsConfirmation, "adjacent meeting is free")
        let person = ResolvedAttendee(displayName: "Example", email: "example@example.invalid", jobTitle: nil)
        var optional = vm.draft
        optional.optionalAttendees = [person]
        let optionalReview = await reviewing.reviewMeeting(optional, slot: vm.selectedSlot!, accountID: first.account.id)
        check(!optionalReview.needsConfirmation, "optional attendees do not block")
        var required = vm.draft
        required.requiredAttendees = [person]
        let requiredReview = await reviewing.reviewMeeting(required, slot: vm.selectedSlot!, accountID: first.account.id)
        check(requiredReview.incomplete, "missing required participant availability")
        await first.configure(.failBeforeWrite)
        await vm.createMeeting()
        check(vm.review?.incomplete == true, "unverified time requires confirmation")
        check(await first.writes == 0, "no unconfirmed write")
        await first.configure(.normal)
        vm.review = nil
        vm.selectedSlot = target
        await vm.createMeeting()
        let approved = vm.review!
        vm.review = nil
        await vm.createMeeting(confirming: approved)
        await vm.createMeeting(confirming: approved)
        check(await first.writes == 1, "one confirmed invitation")
        print("\(count) planner checks passed")
    }
}
