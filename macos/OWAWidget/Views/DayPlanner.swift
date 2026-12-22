import SwiftUI
import UserNotifications

extension LocalizationService {
    func copy(_ russian: String, _ english: String) -> String {
        effectiveLanguageCode == "ru" ? russian : english
    }
    func length(_ minutes: Int) -> String {
        if minutes < 60 { return minutesShort(minutes) }
        return hoursShort(minutes / 60) + (minutes % 60 > 0 ? " " + minutesShort(minutes % 60) : "")
    }
    func span(_ interval: DateInterval) -> String {
        shortTime(interval.start) + "–" + shortTime(interval.end)
    }
}

enum PlannerTint: String, CaseIterable {
    case blue, teal, purple, pink, green, orange, system
    var color: Color {
        switch self {
        case .blue: .blue
        case .teal: .teal
        case .purple: .purple
        case .pink: .pink
        case .green: .green
        case .orange: .orange
        case .system: .accentColor
        }
    }
    static var current: Color {
        (PlannerTint(rawValue: UserDefaults.standard.string(forKey: "planner.tint") ?? "") ?? .blue).color
    }
}

struct PlannerSettings: View {
    @EnvironmentObject private var l: LocalizationService
    @AppStorage("planner.tint") private var tint = PlannerTint.blue.rawValue
    @AppStorage("planner.alerts") private var alerts = false
    @AppStorage("planner.summary") private var summary = true
    @AppStorage("planner.showUnanswered") private var showUnanswered = false
    @AppStorage("planner.showConflicts") private var showConflicts = false
    @AppStorage("planner.gaps") private var gaps = true
    @AppStorage("planner.search") private var search = true
    @AppStorage("planner.sync") private var sync = true
    @AppStorage("planner.add") private var add = true
    @AppStorage("planner.attendeeCount") private var attendeeCount = false
    @AppStorage("planner.chart") private var chart = true
    @AppStorage("planner.focus") private var focus = true
    @State private var denied = false
    @State private var checking = false
    @State private var testMessage = ""
    @Environment(\.scenePhase) private var scenePhase

    private func checkPermission() async {
        guard alerts else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        denied = alerts && status == .denied
        if denied { testMessage = "" }
    }

    var body: some View {
        Section(l.copy("Рабочий день", "Workday")) {
            HStack {
                Text(l.copy("Акцент встреч", "Meeting accent"))
                Spacer()
                ForEach(PlannerTint.allCases, id: \.self) { item in
                    Button { tint = item.rawValue } label: {
                        Circle().fill(item.color).frame(width: 21, height: 21)
                            .overlay {
                                if tint == item.rawValue { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) }
                            }
                    }.buttonStyle(.plain).help(item == .system ? l.copy("Системный", "System") : item.rawValue)
                }
            }
            Toggle(l.copy("Сводка дня", "Daily overview"), isOn: $summary)
            if summary {
                Toggle(l.copy("Приглашения без ответа", "Unanswered invitations"), isOn: $showUnanswered)
                Toggle(l.copy("Пересечения встреч", "Overlapping meetings"), isOn: $showConflicts)
                Text(l.copy("Включи «Приглашения без ответа», чтобы видеть раздел «Мой ответ» в аналитике. Пересечения также видны в календаре и аналитике. Проверка занятости работает всегда.",
                            "Invitations also show My response in analytics. Overlaps also appear in the calendar and analytics. Scheduling checks always run."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(l.copy("Число участников в карточке встречи", "Attendee count in meeting details"), isOn: $attendeeCount)
            Toggle(l.copy("Свободные окна от 30 минут", "Show gaps of 30 minutes or more"), isOn: $gaps)
            Toggle(l.copy("Новые приглашения, переносы и отмены", "Invitations, reschedules and cancellations"), isOn: $alerts)
                .onChange(of: alerts) { on in
                    testMessage = ""
                    guard on else { return }
                    denied = false
                    checking = true
                    Task {
                        defer { checking = false }
                        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
                        denied = !allowed
                        if !allowed {
                            alerts = false
                            DiagnosticLog.event("Calendar alert permission unavailable")
                        }
                    }
                }
                .disabled(checking)
                .task { await checkPermission() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { Task { await checkPermission() } }
                }
            if denied {
                Text(l.copy("Разрешите уведомления для OWA Planner в настройках macOS.", "Allow OWA Planner notifications in macOS settings.")).font(.caption)
            } else if alerts {
                Button(l.copy("Проверить уведомления", "Test notifications")) {
                    checking = true
                    testMessage = ""
                    Task {
                        defer { checking = false }
                        await checkPermission()
                        guard alerts, !denied else { return }
                        let ok = await CalendarAlert.sample(russian: l.effectiveLanguageCode == "ru").deliver()
                        testMessage = ok ? l.copy("Пример отправлен в Центр уведомлений. Режим фокусирования может скрыть баннер.", "Sent to Notification Center. Focus may hide the banner.") :
                            l.copy("Не удалось отправить уведомление.", "Could not send the notification.")
                    }
                }.disabled(checking)
                if !testMessage.isEmpty { Text(testMessage).font(.caption).foregroundStyle(.secondary) }
            }
        }
        Section(l.copy("Панель инструментов", "Toolbar")) {
            Toggle(l.tr("popover.search"), isOn: $search)
            Toggle(l.tr("popover.sync.now"), isOn: $sync)
            Toggle(l.tr("popover.new.meeting"), isOn: $add)
            Toggle("Focus Time", isOn: $focus)
            Toggle(l.copy("Аналитика", "Analytics"), isOn: $chart)
            Text(l.copy("Все команды доступны по ⌘K в виджете. Изменения применяются сразу.", "All commands are available via ⌘K in the widget. Changes apply immediately.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DayStrip: View {
    let day: Workday
    let ready: Bool
    let now: Date
    let focus: () -> Void
    let select: (CalendarEvent) -> Void
    @EnvironmentObject private var l: LocalizationService
    var counters = PlannerCounters()
    @State private var expanded = false
    private var hasUnanswered: Bool { counters.invitations && !day.unanswered.isEmpty }
    private var hasConflicts: Bool { counters.overlaps && !day.conflicts.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2)
                        Text(l.meetings(day.meetings.count)).bold()
                        Text(l.length(day.busy + day.outside)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if ready, let next = day.available(after: now.addingTimeInterval(60)).first {
                    Button(action: focus) {
                        Label(l.span(next), systemImage: "scope").foregroundStyle(.tint)
                    }.help("Focus Time")
                } else if day.hasDayBlock {
                    Text(l.copy("Весь день", "All day")).foregroundStyle(.secondary)
                } else if !ready && day.hours != nil {
                    Text(l.copy("Нет свежих данных", "No fresh data")).foregroundStyle(.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.85)
            if hasUnanswered || hasConflicts {
                HStack(spacing: 14) {
                    if hasUnanswered {
                        Button { expanded.toggle() } label: {
                            Label(l.copy("Без ответа · ", "Unanswered · ") + String(day.unanswered.count), systemImage: "envelope")
                        }.help(l.copy("Приглашения без ответа за этот день", "Unanswered invitations for this day"))
                    }
                    if hasConflicts {
                        Button { expanded.toggle() } label: {
                            Label(l.copy("Пересечения · ", "Overlaps · ") + String(day.conflicts.count),
                                  systemImage: "rectangle.on.rectangle")
                        }.help(l.copy("Встречи, которые начинаются до окончания предыдущих", "Meetings starting before earlier meetings end"))
                    }
                }.lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(.secondary)
            }
            if let hours = day.hours {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.14))
                        ForEach(day.occupied, id: \.start) { item in
                            if let intersection = item.intersection(with: hours), intersection.duration > 0 {
                                Capsule().fill(PlannerTint.current)
                                    .frame(width: geo.size.width * intersection.duration / hours.duration)
                                    .offset(x: geo.size.width * intersection.start.timeIntervalSince(hours.start) / hours.duration)
                            }
                        }
                    }
                }.frame(height: 4)
            }
            if expanded {
                if day.hours != nil {
                    Text(l.copy("09:00–18:00 · занято ", "09:00–18:00 · busy ") + l.length(day.busy)
                         + (day.hasDayBlock || !ready ? "" : l.copy(" · свободно ", " · free ") + l.length(day.free)))
                }
                if day.outside > 0 { Text(l.copy("Вне рабочих часов · ", "Outside working hours · ") + l.length(day.outside)) }
                if day.hasDayBlock { Text(l.copy("Есть событие на весь день. Бронирование приостановлено.", "All-day event. Focus booking paused.")) }
                if hasUnanswered {
                    Text(l.copy("Ждут ответа", "Awaiting response")).bold()
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(day.unanswered, id: \.calendarKey) { event in
                                Button { select(event) } label: {
                                    Label(l.shortTime(event.startDate) + "  " + event.title, systemImage: "envelope")
                                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }.frame(height: min(60, CGFloat(day.unanswered.count * 21)))
                }
                if hasConflicts {
                    Text(l.copy("Пересечения встреч", "Overlapping meetings")).bold()
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(day.conflicts, id: \.calendarKey) { event in
                                Button { select(event) } label: {
                                    Label(l.shortTime(event.startDate) + "  " + event.title, systemImage: "calendar")
                                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }.frame(height: min(72, CGFloat(day.conflicts.count * 21)))
                }
            }
        }
        .font(.system(size: 12)).monospacedDigit().buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(PlannerTint.current.opacity(0.045))
    }
}

struct FocusEditor: View {
    static let previewWidth: CGFloat = 355
    static let inset: CGFloat = 18
    let day: Workday
    let suggested: Date?
    let close: () -> Void
    @EnvironmentObject private var l: LocalizationService
    @EnvironmentObject private var service: CalendarService
    @AppStorage("planner.duration") private var savedMinutes = 60
    @State private var minutes = 60
    @State private var start: Date?
    @State private var account: UUID?
    @State private var result: CalendarService.FocusResult?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let now = tick.date
            let ready = service.ready(for: day, now: now)
            let options = ready ? day.options(after: now.addingTimeInterval(60), minutes: minutes, calendar: AppTimeZone.calendar) : []
            let chosen = options.first { $0.start == start }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Focus Time", systemImage: "scope").font(.title2.bold())
                    Spacer()
                    Button(l.copy("Закрыть", "Close"), action: close)
                }
                Text(l.daySectionLabel(for: day.date) + " · " + AppTimeZone.shortLabel).foregroundStyle(.secondary)
                if let result {
                    switch result {
                    case .reserved:
                        Label(service.isDemo ? l.copy("Добавлено только в демо", "Added to demo only") : l.copy("Время забронировано", "Time reserved"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        if let start { Text(l.span(DateInterval(start: start, duration: Double(minutes * 60)))).font(.title2.bold()).monospacedDigit() }
                    case .unavailable: Text(l.copy("Не удалось подтвердить свободное время. Обновите календарь и выберите окно заново.", "Could not verify availability. Refresh and choose again."))
                    case .pending: Text(l.copy("Это время уже забронировано — событие добавлено в календарь.", "This slot is already booked — the event is in your calendar."))
                    case .verificationFailed: Text(l.copy("Не удалось проверить занятость. Запрос на запись не отправлен.", "Could not check availability. No booking was submitted."))
                    case .endpointMissing, .denied:
                        Text(result == .endpointMissing
                            ? l.copy("Запись в календарь недоступна по этому адресу. Проверьте календарь в Outlook перед созданием события.", "Calendar writes are unavailable at this address. Check Outlook before creating the appointment.")
                            : l.copy("Exchange запретил запись. Проверьте права на календарь в Outlook.", "Exchange denied the write. Check calendar permissions in Outlook."))
                        if let start { Text("Focus Time · " + l.span(DateInterval(start: start, duration: Double(minutes * 60)))).bold() }
                        if let account, let url = service.outlookURL(for: account) {
                            Link(l.copy("Открыть Outlook", "Open Outlook"), destination: url)
                        }
                    case .unknown: Text(l.copy("Запись не подтвердилась. Обновите календарь, чтобы проверить, появилось ли событие.", "The booking was not confirmed. Refresh the calendar to see whether the event appeared."))
                    }
                } else if day.hours == nil || day.hasDayBlock {
                    Text(l.copy("Выберите будний день без событий на весь день.", "Choose a weekday without an all-day event."))
                } else if !ready && !service.bookingFocus {
                    Text(l.copy("Для бронирования нужны свежие данные всех календарей.", "All calendars must be up to date."))
                    Button(l.tr("popover.sync.now")) { service.syncNow() }.disabled(service.syncStatus.isSyncing)
                } else {
                    Picker(l.copy("Календарь", "Calendar"), selection: $account) {
                        ForEach(service.accounts) { row in
                            Text(row.displayName.isEmpty ? row.email : row.displayName).tag(Optional(row.id))
                        }
                    }
                    Picker(l.copy("Длительность", "Duration"), selection: $minutes) {
                        ForEach(MeetingDraft.durationPresets, id: \.self) { n in
                            // AppKit sizes every segment to the widest label.
                            Text(n.isMultiple(of: 60) ? l.hoursShort(n / 60) : l.minutesShort(n))
                                .accessibilityLabel(l.length(n))
                                .tag(n)
                        }
                    }.labelsHidden().pickerStyle(.segmented)
                    if options.isEmpty {
                        Text(l.copy("Нет подходящего окна. Попробуйте меньшую длительность.", "No matching gap. Try a shorter duration."))
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104))]) {
                                ForEach(options, id: \.start) { option in
                                    Button { start = option.start } label: {
                                        Text(l.span(option)).monospacedDigit().frame(maxWidth: .infinity).padding(.vertical, 7)
                                            .background(start == option.start ? PlannerTint.current.opacity(0.2) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(start == option.start ? PlannerTint.current : Color.clear))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    Text(l.copy("Личное событие без приглашений и ссылки на звонок. Перед записью проверим занятость ещё раз.", "Personal appointment without invitations or a call link. Availability will be checked again.")).font(.caption).foregroundStyle(.secondary)
                    Button {
                        guard let chosen, let account else { return }
                        Task { result = await service.reserve(chosen, accountID: account) }
                    } label: {
                        Text(service.bookingFocus ? l.copy("Проверяем…", "Checking…") :
                                (service.isDemo ? l.copy("Попробовать", "Try it") : l.copy("Забронировать", "Reserve")) + (chosen.map { "  " + l.span($0) } ?? ""))
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(.white)
                            .background(PlannerTint.current, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("planner.focus.reserve")
                    .disabled(chosen == nil || account == nil)
                    .opacity(chosen == nil || account == nil ? 0.5 : 1)
                }
                Spacer(minLength: 0)
            }
            .padding(Self.inset).disabled(service.bookingFocus)
            .onChange(of: minutes) { duration in
                if !service.isDemo { savedMinutes = duration }
                if let start, !day.options(after: Date(), minutes: duration, calendar: AppTimeZone.calendar).contains(where: { $0.start == start }) {
                    self.start = nil
                }
            }
            .onAppear {
                #if DEBUG
                DiagnosticLog.event("Focus editor opened demo=\(service.isDemo)")
                #endif
                result = nil
                minutes = service.isDemo ? 60 : savedMinutes
                account = service.accounts.first?.id
                if let suggested {
                    let available = day.available(after: now.addingTimeInterval(60)).first { $0.end > suggested && $0.start <= suggested.addingTimeInterval(120) }
                    if let available {
                        if available.duration < Double(minutes * 60) { minutes = 30 }
                        start = available.start
                    }
                }
            }
        }
    }
}

/// Presentation only. Never use these preferences to filter the actual schedule.
struct PlannerCounters: DynamicProperty {
    @AppStorage("planner.summary") private var summary = true
    @AppStorage("planner.showUnanswered") private var showUnanswered = false
    @AppStorage("planner.showConflicts") private var showConflicts = false

    var invitations: Bool { summary && showUnanswered }
    var overlaps: Bool { summary && showConflicts }
}
