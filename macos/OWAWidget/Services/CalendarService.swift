import AppKit
import UserNotifications
import Foundation
import os.log

protocol NotificationServicing: Actor {
    func setup(localization: NotificationLocalization)
    func requestAuthorization() async
    func removeAllPendingMeetingNotifications() async
    func scheduleNotifications(
        for events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization
    ) async
}

@MainActor
protocol CustomMeetingReminderControlling: AnyObject {
    func cancelAll(closeActiveReminder: Bool)
    func reschedule(
        events: [CalendarEvent],
        leadMinutes: Int,
        localization: NotificationLocalization,
        sound: MeetingReminderSound
    )
}

@MainActor
final class CalendarService: ObservableObject {
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var syncStatus: SyncStatus = .idle
    @Published private(set) var accounts: [CalendarAccount] = []
    @Published private(set) var engagementSnapshot: MeetingEngagementSnapshot = .empty
    @Published private(set) var engagementPeriod: MeetingEngagementPeriod = .today

    /// Selected popover size preset. Published so the popover frame and the footer
    /// quick-switcher update live; persisted on every change. Storing the preset (not a
    /// raw size) guarantees the popover is always one of the offered sizes.
    @Published var popoverSizePreset: PopoverSize.Preset = PopoverSizePresetStore.load() {
        didSet { PopoverSizePresetStore.save(popoverSizePreset) }
    }

    /// Pixel size for the popover frame, derived from the selected preset.
    var popoverSize: PopoverSize { popoverSizePreset.size }

    private var providers: [any CalendarProvider] = []
    private let scheduler = SyncScheduler()
    private let notificationService: any NotificationServicing
    private let customMeetingReminders: any CustomMeetingReminderControlling
    private let eventCacheStore: any EventCacheStoring
    private let log = Logger(subsystem: "com.owawidget", category: "CalendarService")
    private let meetingEngagementStats = MeetingEngagementStatsService()
    private var notificationLocalization: NotificationLocalization
    private var nextSyncID = 0
    private var activeSyncIDs = Set<Int>()
    private var syncRequestGate = SyncRequestGate()

    // MARK: - Auth circuit breaker

    /// Number of consecutive sync cycles that failed with an auth error (401/440).
    /// A single session expiry should not prompt for new credentials.
    private var consecutiveAuthFailures = 0

    /// Time of the last failed session check while automatic sync is suspended.
    private var lastAuthProbeAt: Date?

    /// Suspend automatic sync on repeated failures to protect the account.
    private let authFailureThreshold = 2

    /// Minimum spacing between recovery attempts. Tests can override this interval.
    #if DEBUG
    private var authProbeInterval: TimeInterval {
        let override = UserDefaults.standard.double(forKey: "OWA_AUTH_PROBE_INTERVAL_SECONDS")
        return override > 0 ? override : 30 * 60
    }
    #else
    private let authProbeInterval: TimeInterval = 30 * 60
    #endif

    /// Source of "now" for the auth breaker's time math. Injectable so probe timing is
    /// deterministically testable; defaults to the system clock in production.
    private let clock: () -> Date

    private let accountsKey = "calendarAccounts"
    private let syncIntervalKey = "syncInterval"
    private let notificationLeadKey = "notificationLeadMinutes"
    private let meetingReminderStyleKey = "meetingReminderStyle"
    private let meetingReminderSoundKey = "meetingReminderSound"
    private let notificationScreenPolicyKey = NotificationScreenPolicy.defaultsKey
    private let notificationPositionKey = NotificationPosition.defaultsKey
    private let menuBarDisplayModeKey = "menuBarDisplayMode"
    private let dimPastMeetingsOnTimelineKey = "dimPastMeetingsOnTimeline"
    private let globalJoinHotkeyEnabledKey = "globalJoinHotkeyEnabled"
    private let displayTimeZoneKey = AppTimeZone.storageKey

    var syncInterval: TimeInterval {
        get { UserDefaults.standard.double(forKey: syncIntervalKey).nonZero ?? 300 }
        set { UserDefaults.standard.set(newValue, forKey: syncIntervalKey) }
    }

    var notificationLeadMinutes: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: notificationLeadKey)
            return v > 0 ? v : 1
        }
        set { UserDefaults.standard.set(newValue, forKey: notificationLeadKey) }
    }

    var meetingReminderStyle: MeetingReminderStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: meetingReminderStyleKey) else {
                return .inApp
            }
            if let style = MeetingReminderStyle(rawValue: raw) {
                return style
            }
            // Silent migration for legacy values ("system", "both").
            UserDefaults.standard.set(MeetingReminderStyle.inApp.rawValue, forKey: meetingReminderStyleKey)
            return .inApp
        }
        set { UserDefaults.standard.set(MeetingReminderStyle.inApp.rawValue, forKey: meetingReminderStyleKey) }
    }

    var notificationScreenPolicy: NotificationScreenPolicy {
        get { NotificationScreenPolicy.current }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: notificationScreenPolicyKey) }
    }

    var notificationPosition: NotificationPosition {
        get { NotificationPosition.current }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: notificationPositionKey) }
    }

    var meetingReminderSound: MeetingReminderSound {
        get {
            guard let raw = UserDefaults.standard.string(forKey: meetingReminderSoundKey),
                  let sound = MeetingReminderSound(rawValue: raw)
            else { return .default }
            return sound
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: meetingReminderSoundKey) }
    }

    var menuBarDisplayMode: MenuBarDisplayMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: menuBarDisplayModeKey),
                  let mode = MenuBarDisplayMode(rawValue: raw)
            else { return .countdown }
            return mode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: menuBarDisplayModeKey) }
    }

    /// When `true` (default), ended meetings on today’s timeline render at reduced opacity.
    var dimPastMeetingsOnTimeline: Bool {
        get {
            if UserDefaults.standard.object(forKey: dimPastMeetingsOnTimelineKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: dimPastMeetingsOnTimelineKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: dimPastMeetingsOnTimelineKey) }
    }

    /// When `true` (default), Ctrl+Option+J joins current/next meeting globally.
    var globalJoinHotkeyEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: globalJoinHotkeyEnabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: globalJoinHotkeyEnabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: globalJoinHotkeyEnabledKey) }
    }

    /// Display timezone used for all UI rendering and day boundaries (see `AppTimeZone`).
    /// Defaults to Moscow when unset, preserving the app's original behavior.
    var displayTimeZoneOption: DisplayTimeZoneOption {
        get { DisplayTimeZoneOption(storageValue: UserDefaults.standard.string(forKey: displayTimeZoneKey)) }
        set { UserDefaults.standard.set(newValue.storageValue, forKey: displayTimeZoneKey) }
    }

    init(
        providers: [any CalendarProvider] = [],
        eventCacheStore: any EventCacheStoring = EventCacheStore(),
        notificationService: any NotificationServicing = NotificationService(),
        customMeetingReminders: any CustomMeetingReminderControlling = CustomMeetingReminderController(),
        initialNotificationLocalization: NotificationLocalization = .english,
        loadPersistedAccounts: Bool = true,
        startBackgroundTasks: Bool = true,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.providers = providers
        self.eventCacheStore = eventCacheStore
        self.notificationService = notificationService
        self.customMeetingReminders = customMeetingReminders
        self.clock = clock
        self.notificationLocalization = initialNotificationLocalization
        self.engagementPeriod = meetingEngagementStats.defaultPeriod
        if let reminderController = customMeetingReminders as? CustomMeetingReminderController {
            reminderController.onJoin = { [weak self] item in
                self?.openJoinURL(for: item, source: .inAppReminder)
                PostJoinDismissController.shared.dismissAfterJoin(context: .inAppReminder)
            }
        }
        if loadPersistedAccounts {
            loadAccounts()
        }
        loadCachedEvents()
        recalculateEngagementSnapshot()

        guard startBackgroundTasks else { return }

        DiagnosticLog.event(
            "CalendarService init accounts=\(accounts.count) cachedEvents=\(events.count)"
        )

        Task {
            await notificationService.setup(localization: notificationLocalization)
            await rebuildProviders()
            await startScheduler()
        }
    }

    // MARK: - Account management

    func addAccount(_ account: CalendarAccount, password: String) throws {
        try KeychainService.save(password: password, accountID: account.id)
        accounts.append(account)
        persistAccounts()
        Task { await rebuildProviders() }
    }

    func updateAccount(_ account: CalendarAccount, newPassword: String?) throws {
        if let pwd = newPassword {
            try KeychainService.save(password: pwd, accountID: account.id)
        }
        guard let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[idx] = account
        persistAccounts()
        Task { await rebuildProviders() }
    }

    func removeAccount(_ account: CalendarAccount) throws {
        try KeychainService.delete(accountID: account.id)
        // Drop any pinned (manually trusted) certificate for this server so a stale
        // fingerprint can't silently trust the host if the account is re-added later.
        if account.accountType == .owa,
           let base = try? OWAClient.parseBaseURL(account.serverURL),
           let host = base.host {
            TrustedCertificateStore.untrust(forKey: TrustedCertificateStore.key(host: host, port: base.port ?? 443))
        }
        UserDefaults.standard.removeObject(forKey: "groups." + account.id.uuidString)
        accounts.removeAll { $0.id == account.id }
        persistAccounts()
        Task { await rebuildProviders() }
    }

    // MARK: - Sync

    func syncNow() {
        let now = Date()
        switch syncRequestGate.manualSyncDecision(now: now, hasActiveSync: !activeSyncIDs.isEmpty) {
        case .allow:
            syncRequestGate.recordSyncStarted(at: now)
            log.info("Manual sync requested")
        case .reject(let reason):
            log.info("Manual sync ignored reason=\(String(describing: reason), privacy: .public)")
            return
        }

        Task { await performSync(trigger: "manual") }
    }

    /// Lifts an authentication block on explicit user request (the toolbar refresh action)
    /// and forces an immediate sync, without requiring the user to re-enter the password.
    /// This handles transient failures after connectivity has been restored.
    func retryAfterAuthBlock() {
        guard liftAuthBlockForRetry() else { return }
        Task { await performSync(trigger: "manualAuthRetry") }
    }

    /// Records one auth failure — from a sync cycle or an action request (create/RSVP) — and
    /// decides whether to latch the breaker. Latches (suspending sync until a probe, the
    /// retry action, or a credential update lifts it) when a probe has just failed again, or
    /// once `authFailureThreshold` failures accumulate. Returns `true` when now latched.
    /// Below the threshold the visible status is left to the caller, so a sync keeps showing
    /// cached events and an action surfaces its own error.
    /// `definitive` marks a confirmed credential rejection (we reached the OWA logon surface and
    /// it declined to grant a session). That is not a transient blip, so it latches on the first
    /// failure instead of riding out `authFailureThreshold`. Ambiguous 401/440s on data requests
    /// during a transient outage use the normal failure threshold.
    @discardableResult
    private func registerAuthFailure(isProbe: Bool, definitive: Bool) -> Bool {
        consecutiveAuthFailures += 1
        guard isProbe || definitive || consecutiveAuthFailures >= authFailureThreshold else {
            return false
        }
        syncStatus = .authenticationRequired
        lastAuthProbeAt = clock()
        return true
    }

    /// Resets the auth circuit breaker so the next `performSync` bypasses the guard.
    /// Returns `false` (and does nothing) when there is no auth block to lift.
    @discardableResult
    private func liftAuthBlockForRetry() -> Bool {
        guard syncStatus.isAuthenticationRequired else { return false }
        consecutiveAuthFailures = 0
        lastAuthProbeAt = nil
        syncStatus = .idle
        log.info("Manual auth-block retry requested")
        return true
    }

    func setNotificationLocalization(_ localization: NotificationLocalization) {
        guard notificationLocalization != localization else { return }
        notificationLocalization = localization
        Task { await rescheduleMeetingRemindersForCurrentEvents() }
    }

    /// Call after saving preferences from Settings (style, lead time, etc.).
    func applySavedPreferences() {
        objectWillChange.send()
        Task { await rescheduleMeetingRemindersForCurrentEvents() }
    }

    func performSyncForTests() async {
        await performSync(trigger: "tests")
    }

    /// Awaitable counterpart of `retryAfterAuthBlock()` for tests — lifts the auth block and
    /// runs the forced sync inline instead of on a detached Task.
    func retryAfterAuthBlockForTests() async {
        guard liftAuthBlockForRetry() else { return }
        await performSync(trigger: "manualAuthRetry")
    }

    func replaceEventsForTests(_ events: [CalendarEvent]) {
        self.events = events
        recalculateEngagementSnapshot()
    }

    var meetingEngagementScope: MeetingEngagementScope {
        meetingEngagementStats.scope
    }

    func setMeetingEngagementScope(_ scope: MeetingEngagementScope) {
        meetingEngagementStats.setScope(scope)
        recalculateEngagementSnapshot()
    }

    func setMeetingEngagementPeriod(_ period: MeetingEngagementPeriod) {
        engagementPeriod = period
        meetingEngagementStats.setDefaultPeriod(period)
        recalculateEngagementSnapshot()
    }

    // MARK: - Planning
    private(set) var isDemo = false
    static func demo(_ sample: SampleCalendar, notifications: any NotificationServicing = NotificationService()) -> CalendarService {
        let service = CalendarService(providers: [sample], eventCacheStore: MemoryCalendarCache(), notificationService: notifications,
                                      loadPersistedAccounts: false, startBackgroundTasks: false)
        service.accounts = [sample.account]
        service.isDemo = true
        return service
    }

    func reloadDemo() async {
        guard isDemo else { return }
        await performSync(trigger: "preview")
    }

    @Published private(set) var bookingFocus = false
    private var lastCoverage: DateInterval?
    private var priorSchedule: [CalendarEvent]?
    private var generation = 0
    private struct PendingFocus {
        let interval: DateInterval
        let account: UUID
        let created: Date
    }
    private var reservations: [PendingFocus] = []
    private func reconcileFocus(_ rows: [CalendarEvent], now: Date) {
        reservations.removeAll { item in
            item.interval.end <= now || now.timeIntervalSince(item.created) > 300 ||
                rows.contains { row in
                    row.accountID == item.account && Workday.active(row) &&
                        row.startDate == item.interval.start && row.endDate == item.interval.end &&
                        row.title == "Focus Time"
                }
        }
    }

    private var pendingWriteRefresh: Task<Void, Never>?
    private func refreshAfterWrite() {
        let version = generation
        pendingWriteRefresh?.cancel()
        pendingWriteRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.generation == version, !self.syncStatus.blocksSync else { return }
            await self.performSync(trigger: "calendarWrite")
        }
    }

    private var complete: Bool {
        !accounts.isEmpty && accounts.allSatisfy { $0.accountType == .owa }
            && Set(providers.map { $0.account.id }) == Set(accounts.map(\.id))
    }

    func covers(_ range: DateInterval) -> Bool {
        guard let lastCoverage else { return false }
        return lastCoverage.start <= range.start && lastCoverage.end >= range.end
    }

    func ready(for day: Workday, now: Date) -> Bool {
        if isDemo { return true }
        guard complete, let coverage = lastCoverage, let hours = day.hours,
              coverage.start <= hours.start, coverage.end >= hours.end,
              case .lastSynced(let stamp) = syncStatus else { return false }
        return now.timeIntervalSince(stamp) <= max(300, syncInterval * 2)
    }

    /// Read on demand without replacing the active calendar or scheduling old reminders.
    func schedule(in range: DateInterval) async throws -> [CalendarEvent] {
        guard complete, !syncStatus.blocksSync else { throw CalendarProviderError.notSupported }
        let version = generation
        var result: [CalendarEvent] = []
        do {
            for provider in providers {
                try Task.checkCancellation()
                let fetched = try await provider.fetchEvents(from: range.start, to: range.end)
                guard version == generation else { throw CancellationError() }
                result.append(contentsOf: fetched)
            }
        } catch {
            if version == generation { applyBlockingError(error, context: "schedule") }
            throw error
        }
        try Task.checkCancellation()
        return result
    }

    enum FocusResult { case reserved, unavailable, unknown, pending, verificationFailed, endpointMissing, denied }

    func outlookURL(for accountID: UUID) -> URL? {
        guard !isDemo, let owner = accounts.first(where: { $0.id == accountID && $0.accountType == .owa }),
              let base = try? OWAClient.parseBaseURL(owner.serverURL) else { return nil }
        return base.appendingPathComponent("owa", isDirectory: true)
    }

    func reserve(_ interval: DateInterval, accountID: UUID) async -> FocusResult {
        let calendar = AppTimeZone.calendar
        let now = Date()
        guard !reservations.contains(where: {
            $0.interval.start < interval.end && $0.interval.end > interval.start &&
                now.timeIntervalSince($0.created) <= 300
        }) else { return .pending }
        let today = Workday(interval.start, events: events, calendar: calendar)
        guard !bookingFocus, ready(for: today, now: now),
              accounts.contains(where: { $0.id == accountID }),
              [1800, 3600, 5400, 7200].contains(interval.duration),
              interval.start > now,
              let day = calendar.dateInterval(of: .day, for: interval.start) else { return .unavailable }
        let version = generation
        bookingFocus = true
        defer { bookingFocus = false }
        guard let fresh = try? await schedule(in: day), generation == version, !syncStatus.blocksSync,
              AppTimeZone.calendar.timeZone == calendar.timeZone else { return .verificationFailed }
        guard Workday(day.start, events: fresh, calendar: calendar).gaps.contains(where: {
                  $0.start <= interval.start && $0.end >= interval.end
              }), interval.start > Date(), !Task.isCancelled else {
            syncNow()
            return .unavailable
        }
        // Never retry an ambiguous Exchange write automatically.
        reservations.append(PendingFocus(interval: interval, account: accountID, created: Date()))
        do {
            try await createMeeting(title: "Focus Time", agenda: "", location: "",
                                    slot: FreeSlot(start: interval.start, end: interval.end),
                                    requiredAttendees: [], optionalAttendees: [], accountID: accountID, refresh: false)
            // The provider requires a receipt. A stale calendar view cannot invalidate it.
            refreshAfterWrite()
            return .reserved
        } catch OWAError.httpError(404, _) {
            DiagnosticLog.event("Focus calendar write HTTP 404")
            return .endpointMissing
        } catch OWAError.httpError(403, _), OWAError.ewsError("ErrorAccessDenied") {
            return .denied
        } catch {
            DiagnosticLog.event("Focus write uncertain, checking calendar")
        }
        // A timed-out POST may have committed. Verify by reading, never by writing again.
        guard version == generation, !syncStatus.blocksSync,
              let rows = try? await schedule(in: day), version == generation else { return .unknown }
        // An appointment the person just created is theirs, so the organizer flag may still be
        // missing from the first calendar read. Title and exact time identify it.
        let matches = rows.filter { $0.accountID == accountID && $0.title == "Focus Time" &&
            $0.startDate == interval.start && $0.endDate == interval.end && !$0.isEffectivelyCancelled }
        guard !matches.isEmpty else {
            // The provisional row must not outlive an unconfirmed write.
            events.removeAll { $0.id.hasPrefix("local:") && $0.title == "Focus Time" &&
                $0.startDate == interval.start && $0.endDate == interval.end }
            DiagnosticLog.event("Focus booking not found after write")
            return .unknown
        }
        refreshAfterWrite()
        return .reserved
    }

    private func reportChanges(_ coverage: DateInterval) {
        defer {
            priorSchedule = complete ? events : nil
            lastCoverage = complete ? coverage : nil
        }
        guard complete, let priorSchedule, let overlap = lastCoverage?.intersection(with: coverage),
              UserDefaults.standard.bool(forKey: "planner.alerts") else { return }
        let changes = ScheduleChange.compare(old: priorSchedule, new: events, overlap: overlap, now: Date())
        let ru = notificationLocalization.localeIdentifier.hasPrefix("ru")
        guard let alert = CalendarAlert.summary(changes, prior: priorSchedule, russian: ru, zone: AppTimeZone.zone) else { return }
        Task { _ = await alert.deliver() }
    }

    // MARK: - Meeting creation

    private struct FindPeopleTimeoutError: Error {}

    func findPeople(query: String, accountID: UUID) async throws -> [ResolvedAttendee] {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else { return [] }
        return try await withThrowingTaskGroup(of: [ResolvedAttendee].self) { group in
            group.addTask {
                try await provider.findPeople(query: query)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(40))
                throw FindPeopleTimeoutError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return [] }
            return first
        }
    }

    func findFreeSlots(
        requiredEmails: [String],
        optionalEmails: [String] = [],
        range: DateInterval,
        displayRange: DateInterval? = nil,
        durationMinutes: Int,
        accountID: UUID
    ) async throws -> (slots: [FreeSlot], attendeeAvailability: [AttendeeAvailability], optionalAvailability: [AttendeeAvailability], organizerAvailability: AttendeeAvailability?, organizerEvents: [CalendarEvent]) {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else { return ([], [], [], nil, []) }

        let cal = AppTimeZone.calendar
        let (requestStart, requestEnd) = UserAvailabilityRequestWindow.bounds(
            for: displayRange ?? range,
            referenceNow: Date(),
            calendar: cal
        )

        // Include organizer's own availability by resolving their SMTP email from the domain login.
        // Optional attendees are fetched in the same GetUserAvailability call (one round-trip),
        // but they only feed the hover-tooltip in the slot grid — never the slot search/ranking.
        let organizerSMTP = try? await provider.resolveOrganizerSMTPEmail()
        var allEmails = requiredEmails
        for email in optionalEmails where !allEmails.contains(email) {
            allEmails.append(email)
        }
        if let smtp = organizerSMTP, !allEmails.contains(smtp) {
            allEmails.insert(smtp, at: 0)
        }

        let availability: [AttendeeAvailability]
        if allEmails.isEmpty {
            availability = []
        } else {
            availability = try await provider.getUserAvailability(emails: allEmails, from: requestStart, to: requestEnd)
        }

        // Split returned rows into three buckets by email. Required participates in slot search,
        // optional is tooltip-only, organizer is its own variable used as a slot blocker.
        let requiredSet = Set(requiredEmails)
        let optionalSet = Set(optionalEmails)
        var attendeeAvailability: [AttendeeAvailability] = []
        var optionalAvailability: [AttendeeAvailability] = []
        var organizerAvailability: AttendeeAvailability? = nil
        for row in availability {
            if let smtp = organizerSMTP, row.email == smtp {
                organizerAvailability = row
            } else if requiredSet.contains(row.email) {
                attendeeAvailability.append(row)
            } else if optionalSet.contains(row.email) {
                optionalAvailability.append(row)
            }
        }

        // Treat as a real conflict on the organizer's calendar: anything that's on the calendar AND
        // the organizer hasn't declined / wasn't cancelled. Crucially, this keeps `.notResponded` —
        // those are invites pending the organizer's reply that the availability API often reports
        // as "free" (since the user hasn't accepted yet), but the organizer is realistically blocked.
        let organizerEvents = events.filter { ev in
            ev.accountID == accountID && Workday.active(ev)
        }
        let slots = MeetingFreeSlotCalculator.compute(
            from: attendeeAvailability,
            optionalAvailability: optionalAvailability,
            organizerAvailability: organizerAvailability,
            organizerEvents: organizerEvents,
            range: range,
            durationMinutes: durationMinutes,
            referenceNow: Date()
        )
        return (slots: slots, attendeeAvailability: attendeeAvailability, optionalAvailability: optionalAvailability, organizerAvailability: organizerAvailability, organizerEvents: organizerEvents)
    }

    func reviewMeeting(_ draft: MeetingDraft, slot: FreeSlot, accountID: UUID) async -> MeetingReview {
        let span = DateInterval(start: slot.start, end: slot.end)
        let cal = AppTimeZone.calendar
        let days = DateInterval(start: cal.startOfDay(for: span.start),
                                end: cal.dateInterval(of: .day, for: span.end.addingTimeInterval(-1))!.end)
        var review = MeetingReview(draft: draft, slot: slot, accounts: accounts.map(\.id))
        let version = generation
        do {
            let rows = try await schedule(in: days)
            review.conflicts = rows.filter {
                Workday.active($0) && $0.startDate < span.end && $0.endDate > span.start
            }.sorted { $0.startDate < $1.startDate }
        } catch {
            review.incomplete = true
        }
        let required = draft.requiredAttendees
        if !required.isEmpty {
            guard !Task.isCancelled, version == generation, !syncStatus.blocksSync,
                  let provider = providers.first(where: { $0.account.id == accountID }) else {
                review.incomplete = true
                return review
            }
            do {
                let bounds = UserAvailabilityRequestWindow.bounds(for: span, referenceNow: Date(), calendar: cal)
                let rows = try await provider.getUserAvailability(emails: required.map(\.email), from: bounds.start, to: bounds.exclusiveEnd)
                // Exchange returns positional rows. A partial set cannot be attributed safely.
                if rows.count != required.count {
                    review.incomplete = true
                } else {
                    for attendee in required {
                        let row = rows.first { $0.email.caseInsensitiveCompare(attendee.email) == .orderedSame }
                        switch row?.status(in: span) ?? .unknown {
                        case .busy: review.busy.append(attendee.displayName)
                        case .unknown: review.incomplete = true
                        case .free: break
                        }
                    }
                }
            } catch {
                if version == generation { applyBlockingError(error, context: "meetingReview") }
                review.incomplete = true
            }
        }
        DiagnosticLog.event("Meeting review confirmation=\(review.needsConfirmation) incomplete=\(review.incomplete)")
        return review
    }

    func createMeeting(
        title: String,
        agenda: String,
        location: String = "",
        slot: FreeSlot,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee] = [],
        accountID: UUID,
        refresh: Bool = true
    ) async throws {
        guard let provider = providers.first(where: { $0.account.id == accountID }) else {
            throw OWAError.authenticationFailed("Account not found")
        }
        // Respect authentication and certificate errors before sending a write.
        if syncStatus.blocksSync {
            throw OWAError.httpError(401, "Authentication or certificate trust required")
        }
        let version = generation
        do {
            try await provider.createMeeting(
                title: title,
                agenda: agenda,
                location: location,
                start: slot.start,
                end: slot.end,
                requiredAttendees: requiredAttendees,
                optionalAttendees: optionalAttendees
            )
        } catch {
            guard generation == version else { throw CancellationError() }
            applyBlockingError(error, context: "createMeeting")
            throw error
        }
        guard generation == version else { throw CancellationError() }
        // The created appointment is shown right away instead of waiting for the next calendar
        // read. Keep it across a short delay in the server view, in memory only.
        if !events.contains(where: { $0.accountID == accountID && $0.title == title &&
            $0.startDate == slot.start && $0.endDate == slot.end }) {
            let optimistic = CalendarEvent(
                id: "local:" + UUID().uuidString, title: title, startDate: slot.start, endDate: slot.end,
                location: location.isEmpty ? nil : location, bodyPreview: nil, joinURL: nil,
                platform: .generic, isAllDay: false, organizer: nil, attendees: [],
                accountID: accountID, isMarkedFree: false, isRecurring: false, responseRequested: false,
                isCancelled: false, isOrganizer: true, categories: [], responseType: .organizer
            )
            events.append(optimistic)
            recentCreations[optimistic.id] = Date()
        }
        if refresh { refreshAfterWrite() }
    }

    // MARK: - Meeting response

    enum ReplyProblem: Error { case changed, pending, unconfirmed, unavailable, offline }
    private var replying = Set<String>()
    private var recentReplies: [String: Date] = [:]
    private var recentCreations: [String: Date] = [:]
    private var acceptedReplies: [String: (response: MeetingResponseType, start: Date, date: Date)] = [:]

    func respondToMeeting(_ event: CalendarEvent, action: MeetingResponseAction,
                          proposal: DateInterval? = nil) async throws {
        guard !syncStatus.blocksSync, !event.isOrganizer, event.responseType != .organizer,
              !event.isEffectivelyCancelled,
              let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            throw ReplyProblem.unavailable
        }
        // A recurring occurrence can arrive without a `ChangeKey`: Exchange omits it for
        // instances in the calendar list. The item id identifies the single occurrence, and the
        // server resolves its current version, so the key is a staleness check when present
        // rather than a precondition for replying.
        let key = event.changeKey
        if let proposal {
            guard action == .tentative, event.isRecurring != true, !event.isAllDay,
                  proposal.start > Date(), proposal.duration > 0, proposal.duration <= 43200,
                  proposal.start != event.startDate || proposal.end != event.endDate else { throw ReplyProblem.unavailable }
        }
        let version = generation
        let expected: MeetingResponseType = switch action {
        case .accept: .accepted
        case .decline: .declined
        case .tentative: .tentative
        }
        let id = event.calendarKey
        let receipt = id + "|" + expected.rawValue + "|" + String(proposal?.start.timeIntervalSince1970 ?? 0)
        let now = Date()
        recentReplies = recentReplies.filter { now.timeIntervalSince($0.value) < 300 }
        guard recentReplies[receipt] == nil, replying.insert(id).inserted else { throw ReplyProblem.pending }
        defer { replying.remove(id) }
        guard let current = events.first(where: { $0.calendarKey == id }),
              // The key is a staleness check only when both copies carry one: an occurrence is
              // often listed without it, and that must not block the answer.
              key == nil || current.changeKey == nil || current.changeKey == key,
              current.startDate == event.startDate, current.endDate == event.endDate, !current.isEffectivelyCancelled,
              !current.isOrganizer, current.responseType != .organizer else {
            DiagnosticLog.event(
                "Calendar reply blocked: stale event action=\(expected.rawValue) present=\(events.contains { $0.calendarKey == id })"
            )
            throw ReplyProblem.changed
        }
        guard proposal != nil || current.responseType != expected else {
            DiagnosticLog.event("Calendar reply blocked: already \(expected.rawValue)")
            throw ReplyProblem.pending
        }
        recentReplies[receipt] = now
        do {
            if let proposal { try await provider.proposeTime(current, interval: proposal) }
            else { try await provider.respondToMeeting(current, action: action) }
        } catch {
            guard generation == version else { throw CancellationError() }
            if OWAServicePolicy.unreachable(error) {
                recentReplies[receipt] = nil
                DiagnosticLog.event("Calendar reply unreachable cause=\(OWAClient.describe(error))")
                throw ReplyProblem.offline
            }
            applyBlockingError(error, context: "respondToMeeting")
            refreshAfterWrite()
            if let e = error as? OWAError {
                switch e {
                case .ewsError, .httpError(404, _), .httpError(403, _):
                    recentReplies[receipt] = nil
                    throw e
                default: break
                }
            }
            throw ReplyProblem.unconfirmed
        }
        guard generation == version else { throw CancellationError() }
        defer { if generation == version { refreshAfterWrite() } }
        // The server answered `NoError`, so the reply is delivered to the organizer. The calendar
        // view is updated by Exchange with a delay, so the local state is applied from the answer
        // itself and a re-read only refines it. A slow or failed read-back must never be shown as
        // "unconfirmed" — the person would answer twice.
        if let index = events.firstIndex(where: { $0.calendarKey == id }) {
            events[index] = events[index].withResponseType(expected)
            acceptedReplies[id] = (expected, current.startDate, Date())
        }
        DiagnosticLog.event("Calendar reply applied action=\(expected.rawValue) proposal=\(proposal != nil)")
    }

    /// Lazily loads attendees and the full agenda for a meeting (one `GetCalendarEvent` request)
    /// and caches both back onto the event in `events`. Returns the cached payload immediately if
    /// already loaded, so re-opening the same meeting performs no network request until the next
    /// sync replaces the event.
    func loadDetails(for event: CalendarEvent) async throws -> CalendarEventDetails {
        if let cached = events.first(where: { $0.id == event.id && $0.accountID == event.accountID }), let attendees = cached.detailedAttendees {
            return CalendarEventDetails(attendees: attendees, body: cached.fullBody, bodyHTML: cached.fullBodyHTML)
        }
        guard let provider = providers.first(where: { $0.account.id == event.accountID }) else {
            throw CalendarProviderError.notSupported
        }
        let details = try await provider.fetchDetails(for: event)
        if let idx = events.firstIndex(where: { $0.id == event.id && $0.accountID == event.accountID }) {
            events[idx] = events[idx].withDetails(details)
        }
        return details
    }

    /// Maps a request error onto a blocking sync status so the circuit breaker engages and
    /// the user gets an actionable state (re-enter password / re-trust the server) instead
    /// of repeated network calls against a rejecting or untrusted server.
    private func applyBlockingError(_ error: Error, context: String) {
        if let cert = OWAError.untrustedCertificateInfo(from: error) {
            syncStatus = .certificateTrustRequired(host: cert.host, fingerprint: cert.fingerprint)
            log.error("\(context, privacy: .public) suspended sync: untrusted certificate for \(cert.host, privacy: .public)")
        } else if OWAError.isAuthError(error) {
            // Route through the shared breaker so a transient 401 on an action doesn't hard-latch
            // the whole app — an ambiguous 401/440 latches only at the threshold, while a confirmed
            // logon-page rejection latches immediately. Leaves `lastAuthProbeAt` correctly
            // initialised for the auto-probe.
            if registerAuthFailure(isProbe: false, definitive: OWAError.isDefinitiveAuthRejection(error)) {
                log.error("\(context, privacy: .public) suspended sync: auth error (failures=\(self.consecutiveAuthFailures, privacy: .public)) — \(error.localizedDescription, privacy: .public)")
            } else {
                log.warning("\(context, privacy: .public) transient auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public)")
            }
        }
    }

    func openJoinURL(for event: CalendarEvent, source: MeetingJoinSource) {
        guard let url = event.joinURLForActions else { return }
        // Only record the join if the URL was actually safe to open.
        guard MeetingURLOpener.open(url) else { return }
        meetingEngagementStats.trackJoin(for: event, source: source)
        recalculateEngagementSnapshot()
    }

    func openJoinURL(for reminderItem: MeetingReminderItem, source: MeetingJoinSource) {
        guard let url = reminderItem.joinURL else { return }
        guard MeetingURLOpener.open(url) else { return }
        meetingEngagementStats.trackJoin(eventID: reminderItem.eventID, startDate: reminderItem.startDate, source: source)
        recalculateEngagementSnapshot()
    }

    #if DEBUG
    /// Preview the sign-in prompt without making any network request.
    func debugForceAuthBlock() {
        consecutiveAuthFailures = authFailureThreshold
        syncStatus = .authenticationRequired
        lastAuthProbeAt = clock()
        log.info("DEBUG: forced auth block")
    }

    /// Feeds one simulated auth failure through the real breaker path, so you can watch it
    /// stay transient on the first failure and latch on the next (threshold behaviour).
    func debugSimulateAuthFailure() {
        if registerAuthFailure(isProbe: false, definitive: false) {
            log.info("DEBUG: simulated auth failure → latched")
        } else {
            syncStatus = events.isEmpty
                ? .error("debug auth failure")
                : .offlineCached("debug auth failure")
            log.info("DEBUG: simulated auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public) (transient)")
        }
    }

    func triggerTestReminderNow() {
        let now = Date()
        let start = now.addingTimeInterval(5 * 60)
        let end = start.addingTimeInterval(30 * 60)
        let accountID = accounts.first?.id ?? UUID()
        let event = CalendarEvent(
            id: "debug-reminder-\(UUID().uuidString)",
            title: "Debug reminder",
            startDate: start,
            endDate: end,
            location: "Online",
            bodyPreview: "Debug flow",
            joinURL: URL(string: "https://example.com/join"),
            platform: .teams,
            isAllDay: false,
            organizer: "OWA Widget",
            accountID: accountID
        )

        Task {
            let loc = notificationLocalization
            let lead = notificationLeadMinutes
            let sound = meetingReminderSound
            customMeetingReminders.reschedule(events: [event], leadMinutes: lead, localization: loc, sound: sound)
        }
    }
    #endif

    // MARK: - Internal

    func rebuildProviders() async {
        generation += 1
        lastCoverage = nil
        priorSchedule = nil
        reservations.removeAll()
        pendingWriteRefresh?.cancel()
        recentReplies.removeAll()
        acceptedReplies.removeAll()
        recentCreations.removeAll()
        var built: [any CalendarProvider] = []
        for account in accounts {
            guard let password = try? KeychainService.load(accountID: account.id) else {
                log.warning("No password in Keychain for account \(account.displayName) — skipping")
                continue
            }
            switch account.accountType {
            case .owa:
                if let provider = try? OWACalendarProvider(account: account, password: password) {
                    built.append(provider)
                } else {
                    log.error("Failed to initialise OWACalendarProvider for \(account.displayName)")
                }
            case .googleCalendar:
                built.append(GoogleCalendarProvider(account: account))
            }
        }
        providers = built
        DiagnosticLog.event(
            "CalendarService providers rebuilt count=\(built.count) accounts=\(accounts.count)"
        )
        // A provider rebuild means the user explicitly updated credentials or re-trusted
        // the server — lift any auth / certificate-trust block and reset the breaker.
        if syncStatus.blocksSync {
            syncStatus = .idle
        }
        consecutiveAuthFailures = 0
        lastAuthProbeAt = nil
        await performSync(trigger: "rebuildProviders")
    }

    private func startScheduler() async {
        let interval = syncInterval
        await scheduler.start(interval: interval) { [weak self] in
            await self?.performSync(trigger: "scheduler")
        }
    }

    private func performSync(trigger: String) async {
        nextSyncID += 1
        let syncID = nextSyncID
        let activeBefore = activeSyncIDs.count
        activeSyncIDs.insert(syncID)
        syncRequestGate.recordSyncStarted(at: Date())
        log.info(
            "Sync \(syncID, privacy: .public) started trigger=\(trigger, privacy: .public) providers=\(self.providers.count, privacy: .public) activeBefore=\(activeBefore, privacy: .public)"
        )
        defer {
            activeSyncIDs.remove(syncID)
            log.info(
                "Sync \(syncID, privacy: .public) finished activeRemaining=\(self.activeSyncIDs.count, privacy: .public)"
            )
        }

        guard !providers.isEmpty else {
            syncStatus = .idle
            log.info("Sync \(syncID, privacy: .public) skipped: no providers")
            customMeetingReminders.cancelAll(closeActiveReminder: true)
            await notificationService.removeAllPendingMeetingNotifications()
            return
        }

        // Circuit breaker. A certificate-trust problem can't self-heal — it needs explicit
        // user action — so stay fully suspended until rebuildProviders() lifts it.
        if syncStatus.isCertificateTrustRequired {
            log.info("Sync \(syncID, privacy: .public) skipped: certificate trust required")
            return
        }

        // Space recovery attempts to avoid repeated login requests.
        var isAuthBlockProbe = false
        if syncStatus.isAuthenticationRequired {
            let elapsed = clock().timeIntervalSince(lastAuthProbeAt ?? .distantPast)
            guard elapsed >= authProbeInterval else {
                log.info("Sync \(syncID, privacy: .public) skipped: auth block, next probe in \(Int((self.authProbeInterval - elapsed).rounded()), privacy: .public)s")
                return
            }
            lastAuthProbeAt = clock()
            isAuthBlockProbe = true
            log.info("Sync \(syncID, privacy: .public) auth-block probe attempt")
        }

        let syncGeneration = generation
        syncStatus = .syncing

        let now = Date()
        // Use the display calendar so the fetched window's day boundaries align with the
        // timezone the UI groups events by ("today/tomorrow"), not the macOS system clock.
        // The boundaries are absolute `Date` instants; the wire format still formats them in
        // `TimeZone.current` to match the OWA `TimeZoneContext`.
        let calendar = AppTimeZone.calendar
        let todayStart = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -7, to: todayStart) ?? todayStart
        let end = calendar.date(byAdding: .day, value: 31, to: todayStart) ?? now

        do {
            var fetched: [CalendarEvent] = []
            // KNOWN LIMITATION (multi-account): providers are fetched fail-fast — `for try await`
            // rethrows the first provider's error and cancels the rest, so a single account's
            // failure (e.g. a wrong password on one of two OWA accounts) aborts the whole cycle
            // before `events` is assigned, discarding a healthy account's freshly fetched events.
            // Combined with the app-wide `syncStatus`/breaker (one status for all accounts), one
            // bad account can suspend sync for a good one. This is acceptable today because the
            // dominant case is a single account (Google is a stub), so there is nothing to lose.
            // A proper fix is per-account fetch results + per-account breaker/status (see the
            // "#5" review note); intentionally deferred rather than half-built.
            try await SyncDiagnostics.$syncID.withValue(syncID) {
                try await withThrowingTaskGroup(of: [CalendarEvent].self) { group in
                    for provider in providers {
                        group.addTask { try await provider.fetchEvents(from: start, to: end) }
                    }
                    for try await batch in group {
                        fetched.append(contentsOf: batch)
                    }
                }
            }

            guard syncGeneration == generation, syncID == nextSyncID else { return }
            let now = Date()
            recentCreations = recentCreations.filter { now.timeIntervalSince($0.value) < 90 }
            acceptedReplies = acceptedReplies.filter { now.timeIntervalSince($0.value.date) < 60 }
            for index in fetched.indices {
                let row = fetched[index]
                guard let answer = acceptedReplies[row.calendarKey] else { continue }
                if row.startDate != answer.start || row.responseType == answer.response || row.isEffectivelyCancelled {
                    acceptedReplies[row.calendarKey] = nil
                } else {
                    fetched[index] = row.withResponseType(answer.response)
                }
            }
            for local in events where recentCreations[local.id] != nil {
                if fetched.contains(where: { $0.accountID == local.accountID && $0.title == local.title &&
                    $0.startDate == local.startDate && $0.endDate == local.endDate }) {
                    recentCreations[local.id] = nil
                } else {
                    fetched.append(local)
                }
            }
            var seen = Set<String>()
            events = fetched
                .filter { seen.insert($0.accountID.uuidString + "|" + $0.id).inserted }
                .sorted { $0.startDate < $1.startDate }

            let confirmedRows = events.filter { recentCreations[$0.id] == nil }
            reconcileFocus(confirmedRows, now: Date())
            if !isDemo { reportChanges(DateInterval(start: start, end: end)) }
            else {
                lastCoverage = DateInterval(start: start, end: end)
                syncStatus = .lastSynced(Date())
                return
            }
            eventCacheStore.save(events: confirmedRows, rangeStart: start, rangeEnd: end)
            syncStatus = .lastSynced(Date())
            consecutiveAuthFailures = 0
            lastAuthProbeAt = nil
            syncRequestGate.recordSyncSucceeded()
            DiagnosticLog.event("Calendar sync completed providers=\(providers.count) events=\(events.count)")
            log.info("Sync \(syncID, privacy: .public) complete events=\(self.events.count, privacy: .public)")
            recalculateEngagementSnapshot()

            await rescheduleMeetingRemindersForCurrentEvents()

        } catch {
            guard syncGeneration == generation, syncID == nextSyncID else { return }
            let failure = OWAError.untrustedCertificateInfo(from: error) != nil ? "trust" :
                OWAError.isAuthError(error) ? "authentication" :
                (error as? URLError).map { "network-\($0.errorCode)" } ?? "response"
            DiagnosticLog.event("Calendar sync failed category=\(failure)")
            if let certInfo = OWAError.untrustedCertificateInfo(from: error) {
                // Untrusted server certificate — suspend sync and surface an actionable
                // status so the user can re-trust the server (do NOT fail silently).
                syncStatus = .certificateTrustRequired(host: certInfo.host, fingerprint: certInfo.fingerprint)
                log.error("Sync \(syncID, privacy: .public) suspended: untrusted certificate for \(certInfo.host, privacy: .public)")
            } else if OWAError.isAuthError(error) {
                // Suspend automatic sync until recovery or an explicit retry.
                if registerAuthFailure(isProbe: isAuthBlockProbe, definitive: OWAError.isDefinitiveAuthRejection(error)) {
                    log.error("Sync \(syncID, privacy: .public) suspended: auth error (failures=\(self.consecutiveAuthFailures, privacy: .public)) — \(error.localizedDescription, privacy: .public)")
                } else {
                    // Not latched yet — treat as transient: keep showing cached events and
                    // let the next scheduled cycle retry.
                    if events.isEmpty, let snapshot = eventCacheStore.load(), !snapshot.events.isEmpty {
                        events = snapshot.events.sorted { $0.startDate < $1.startDate }
                    }
                    syncStatus = events.isEmpty
                        ? .error(error.localizedDescription)
                        : .offlineCached(error.localizedDescription)
                    log.warning("Sync \(syncID, privacy: .public) transient auth failure \(self.consecutiveAuthFailures, privacy: .public)/\(self.authFailureThreshold, privacy: .public)")
                }
            } else if isAuthBlockProbe {
                // The probe hit a non-auth error (network/server), so it could NOT confirm the
                // block has cleared. Stay latched and reschedule the next probe rather than
                // dropping to a non-blocking status (which would let the scheduler hammer the
                // rejected credentials on the very next tick).
                syncStatus = .authenticationRequired
                lastAuthProbeAt = clock()
                log.warning("Sync \(syncID, privacy: .public) auth-block probe failed with non-auth error — staying latched: \(error.localizedDescription, privacy: .public)")
            } else {
                if OWAError.isAbstractClassHTTPError(error) {
                    syncRequestGate.recordTransientFailure(at: Date())
                    log.warning("Sync \(syncID, privacy: .public) entered transient OWA cooldown")
                }
                if events.isEmpty, let snapshot = eventCacheStore.load(), !snapshot.events.isEmpty {
                    events = snapshot.events.sorted { $0.startDate < $1.startDate }
                }

                if events.isEmpty {
                    syncStatus = .error(error.localizedDescription)
                } else {
                    syncStatus = .offlineCached(error.localizedDescription)
                }
                log.error("Sync \(syncID, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
            await rescheduleMeetingRemindersForCurrentEvents()
        }
    }

    private func rescheduleMeetingRemindersForCurrentEvents() async {
        let currentEvents = events
        let lead = notificationLeadMinutes
        let loc = notificationLocalization
        let sound = meetingReminderSound

        await notificationService.removeAllPendingMeetingNotifications()
        customMeetingReminders.reschedule(events: currentEvents, leadMinutes: lead, localization: loc, sound: sound)
    }

    // MARK: - Persistence

    private func loadAccounts() {
        guard let data = UserDefaults.standard.data(forKey: accountsKey),
              let decoded = try? JSONDecoder().decode([CalendarAccount].self, from: data)
        else { return }

        // Migrate legacy cleartext http:// server URLs to https://. Before HTTPS was
        // enforced these could be persisted; without migration they'd now fail to build a
        // provider (parseBaseURL throws) and sync would silently stop with no UI signal.
        var migrated = false
        accounts = decoded.map { account in
            guard account.serverURL.lowercased().hasPrefix("http://") else { return account }
            migrated = true
            var updated = account
            updated.serverURL = "https://" + account.serverURL.dropFirst("http://".count)
            return updated
        }
        if migrated {
            persistAccounts()
            log.info("Migrated legacy http:// account URL(s) to https://")
        }
    }

    private func loadCachedEvents() {
        guard let snapshot = eventCacheStore.load() else { return }
        events = snapshot.events.sorted { $0.startDate < $1.startDate }
    }

    private func recalculateEngagementSnapshot(now: Date = Date()) {
        engagementSnapshot = meetingEngagementStats.snapshot(events: events, period: engagementPeriod, now: now)
    }

    private func persistAccounts() {
        if let data = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(data, forKey: accountsKey)
        }
    }
}

private extension Double {
    var nonZero: Double? { self > 0 ? self : nil }
}
