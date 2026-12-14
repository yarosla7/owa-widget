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
    enum Mode { case normal, failBeforeWrite, lostReply, lostWithoutSave, incomplete }
    var mode: Mode = .normal
    func configure(_ next: Mode) { mode = next }
    func setEvents(_ events: [CalendarEvent]) { rows = events }
    func validateCredentials() async throws {}
    func fetchEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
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
        if mode == .lostReply {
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

@main
struct PlannerChecks {
    @MainActor static func main() async throws {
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
        let request = OWACreateCalendarEventPayload.createItemSOAP(title: "Focus Time", agenda: "", location: "",
                    start: at(13), end: at(14), requiredAttendees: [])
        check(request.contains("SendToNone") && !request.contains("<t:Attendee>") && !request.contains("<t:Location>"), "no invites or room")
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
        check(await service.reserve(block, accountID: id) == .reserved, "successful reservation")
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
            let panel = PopoverView(demoMode: true)
                .environmentObject(preview)
                .environmentObject(localization)
                .environmentObject(UpdateCheckService(createUpdater: false))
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
            func stripSize(pending: Bool?, conflicts: Bool?) -> CGSize {
                let key = "PlannerChecks.strip." + UUID().uuidString
                let prefs = UserDefaults(suiteName: key)!
                defer { prefs.removePersistentDomain(forName: key) }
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
