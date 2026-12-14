import SwiftUI

struct PlannerWindowRequest {
    let id = UUID()
    var demo = true
    var date = SampleCalendar.nextDay(after: Date(), calendar: AppTimeZone.calendar)
    var analytics = false
    var analyticsPeriod = 0
    var section: PlannerSection = .day
    var selected: CalendarEvent?
    var focus = false
    var suggested: Date?
}

struct PlannerWindow: View {
    @EnvironmentObject private var l: LocalizationService
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var service: CalendarService
    @State private var section: PlannerSection
    @State private var analyticsPeriod: Int
    @AppStorage("planner.summary") private var summary = true
    @AppStorage(AppTimeZone.storageKey) private var zone = ""
    @State private var selected: CalendarEvent?
    @State private var date: Date
    @State private var suggested: Date?
    @State private var editing: Bool
    @AppStorage("planner.tint") private var tint = PlannerTint.blue.rawValue

    init(service: CalendarService, request: PlannerWindowRequest) {
        self.service = service
        _analyticsPeriod = State(initialValue: request.analyticsPeriod)
        _section = State(initialValue: request.analytics ? .analytics : request.section)
        _selected = State(initialValue: request.selected)
        _date = State(initialValue: AppTimeZone.calendar.startOfDay(for: request.date))
        _suggested = State(initialValue: request.suggested)
        _editing = State(initialValue: request.focus)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Label("OWA Planner", systemImage: "calendar").font(.title2.bold())
                Spacer()
                Picker("", selection: $section) {
                    Text(l.copy("День", "Day")).tag(PlannerSection.day)
                    Text(l.copy("Неделя", "Week")).tag(PlannerSection.week)
                    Text(l.copy("Месяц", "Month")).tag(PlannerSection.month)
                    Text(l.copy("Аналитика", "Analytics")).tag(PlannerSection.analytics)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 360).disabled(service.bookingFocus)
                Button(service.isDemo ? l.copy("Настроить Exchange", "Connect Exchange") : l.tr("popover.settings")) {
                    openWindow(id: "settings")
                }.buttonStyle(.borderedProminent)
            }.padding()
            Divider()
            if service.isDemo {
                Label(l.copy("Демо · Пробные записи видны и в виджете до выхода из приложения.",
                             "Demo · Sample bookings also appear in the widget until you quit."), systemImage: "info.circle")
                    .font(.callout).padding(10).frame(maxWidth: .infinity)
                    .background(PlannerTint.current.opacity(0.10))
            }
            if service.accounts.isEmpty {
                Spacer()
                Button(l.copy("Настроить Exchange", "Connect Exchange")) { openWindow(id: "settings") }
                Spacer()
            } else {
                Group {
                    switch section {
                    case .analytics:
                        AnalyticsView(initialPeriod: analyticsPeriod) { analyticsPeriod = $0 }
                    case .week, .month:
                        CalendarOverview(section: section, date: $date) { day, event in
                            date = day
                            selected = event
                            editing = false
                            section = .day
                        }
                    case .day:
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let range = section.range(containing: date, calendar: AppTimeZone.calendar)
                            if service.covers(range) {
                                schedule(now: context.date, rows: service.events)
                            } else {
                                ScheduleReader(range: range) { rows in
                                    schedule(now: context.date, rows: rows)
                                }.id(range)
                            }
                        }
                    }
                }.id(service.accounts.map(\.id))
            }
        }
        .environmentObject(service)
        .frame(minWidth: 760, minHeight: 610)
        .task {
            if service.isDemo { await service.reloadDemo() }
            DiagnosticLog.event("Planner window ready demo=\(service.isDemo)")
        }
        .onChange(of: zone) { _ in
            date = AppTimeZone.calendar.startOfDay(for: Date())
            selected = nil
            editing = false
        }
        .onChange(of: section) { next in
            if next != .day { selected = nil; editing = false }
            DiagnosticLog.event("Planner section \(next.rawValue)")
        }
        .onChange(of: service.accounts.map(\.id)) { _ in
            selected = nil
            editing = false
        }
    }

    private func schedule(now: Date, rows: [CalendarEvent]) -> some View {
        let calendar = AppTimeZone.calendar
        let day = Workday(date, events: rows, calendar: calendar)
        let ready = service.ready(for: day, now: now)
        let gaps = ready ? day.available(after: now.addingTimeInterval(60)) : []
        let section = MeetingDaySection.partition(events: rows,
            label: service.isDemo ? "09:00 – 18:00" : l.daySectionLabel(for: day.date),
            dayStart: day.date, dayEnd: calendar.date(byAdding: .day, value: 1, to: day.date)!)
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel(l.tr("a11y.nav.previous.day"))
                    Text(l.daySectionLabel(for: day.date)).font(.headline).lineLimit(1)
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel(l.tr("a11y.nav.next.day"))
                    Spacer()
                    if !calendar.isDateInToday(day.date) {
                        Button { date = calendar.startOfDay(for: now); selected = nil; editing = false } label: {
                            Image(systemName: "calendar.circle")
                        }.help(l.copy("Сегодня", "Today"))
                    }
                    Button { startFocus(nil) } label: { Label("Focus Time", systemImage: "scope") }.disabled(!ready)
                }.padding(12)
                if !service.isDemo && !service.covers(PlannerSection.day.range(containing: day.date, calendar: calendar)) {
                    Text(l.copy("Просмотр за пределами синхронизации. Focus Time недоступен.", "Outside the sync range. Focus Time unavailable."))
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                } else if !service.isDemo {
                    Text(l.syncStatusText(service.syncStatus, relativeTo: now))
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                }
                if summary {
                    DayStrip(day: day, ready: ready, now: now, focus: { startFocus(gaps.first?.start) }, select: show)
                        .id(day.date)
                }
                MeetingListView(sections: [section], openings: gaps, reserve: { startFocus($0) },
                                selectedEventID: selected?.id, onSelect: show, workHoursOnly: service.isDemo && day.outside == 0)
            }.frame(minWidth: 350).id(tint).disabled(service.bookingFocus)
            Divider()
            Group {
                if editing {
                    FocusEditor(day: day, suggested: suggested) { editing = false }
                        .id(suggested)
                } else if let selected, let event = rows.first(where: {
                    $0.id == selected.id && $0.accountID == selected.accountID
                }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(event.title).font(.title2.bold())
                            Text(l.shortTime(event.startDate) + "–" + l.shortTime(event.endDate)).monospacedDigit()
                            MeetingDetailContentView(event: event, conflictEvents: rows)
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    }.id(event.id)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(l.copy("Расписание дня", "Daily schedule")).font(.title2.bold())
                        Label(l.copy("Нажмите на встречу, чтобы увидеть участников и пересечения.", "Select a meeting to see attendees and conflicts."), systemImage: "calendar")
                        Label(l.copy("Выберите пунктирное окно для Focus Time.", "Select a dashed gap for Focus Time."), systemImage: "scope")
                        Spacer()
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(width: FocusEditor.previewWidth)
        }
    }

    private func move(_ step: Int) {
        guard let next = AppTimeZone.calendar.date(byAdding: .day, value: step, to: date) else { return }
        date = next
        selected = nil
        editing = false
    }

    private func startFocus(_ time: Date?) {
        suggested = time
        editing = true
    }

    private func show(_ event: CalendarEvent) {
        selected = event
        editing = false
    }
}
