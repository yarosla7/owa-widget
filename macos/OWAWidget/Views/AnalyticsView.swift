import SwiftUI

struct AnalyticsView: View {
    var compact = false
    private var counters = PlannerCounters()
    @EnvironmentObject private var service: CalendarService
    @EnvironmentObject private var l: LocalizationService
    @AppStorage("planner.tint") private var tint = PlannerTint.blue.rawValue
    @AppStorage("planner.teams") private var teams = ""
    @AppStorage(AppTimeZone.storageKey) private var zone = ""
    @State private var period: Int
    private let periodChanged: (Int) -> Void

    init(compact: Bool = false, initialPeriod: Int = 0, periodChanged: @escaping (Int) -> Void = { _ in }) {
        self.compact = compact
        _period = State(initialValue: initialPeriod)
        self.periodChanged = periodChanged
    }

    @State private var revision = 0
    @State private var report: LoadReport?
    @State private var previous: LoadReport?
    @State private var failed = false
    @State private var comparisonFailed = false
    private var color: Color { PlannerTint(rawValue: tint)?.color ?? .blue }
    private var periods: [String] {
        [l.copy("Эта неделя", "This week"), l.copy("Прошлая неделя", "Last week"),
         l.copy("Последние 4 недели", "Last 4 weeks"), l.copy("Этот месяц", "This month"),
         l.copy("Прошлый месяц", "Last month")]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if compact {
                    Text(l.copy("Аналитика", "Analytics")).font(.headline)
                } else {
                    Label(l.copy("Рабочее время", "Workload"), systemImage: "chart.bar.fill").font(.title2.bold())
                }
                Spacer()
                Picker("", selection: $period) {
                    ForEach(periods.indices, id: \.self) { i in Text(periods[i]).tag(i) }
                }.labelsHidden().frame(width: 190)
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help(l.copy("Обновить статистику", "Refresh statistics"))
            }.padding(compact ? 10 : 16)
            Divider()
            if let report {
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 12 : 18) {
                        Text(dates(report.range) + "  ·  " + AppTimeZone.shortLabel + "  ·  " + l.copy("Пн–Пт 09:00–18:00", "Mon–Fri 09:00–18:00"))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: compact ? 2 : 4), spacing: 8) {
                            metric(l.copy("Занято", "Busy"), l.length(report.busy), l.meetings(report.events.count))
                            metric(l.copy("Загрузка", "Load"), "\(report.load)%", l.copy("из ", "of ") + l.length(report.capacity))
                            metric("Focus Time", l.length(report.focus), l.copy("по названию", "by title"))
                            metric(l.copy("Вне графика", "After hours"), l.length(report.outside),
                                   l.copy("включая выходные", "incl. weekends"))
                        }
                        let recurring = report.totals(recurring: true)
                        let single = report.totals(recurring: false)
                        let unknown = report.totals(recurring: nil)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: compact ? 2 : 4), spacing: 8) {
                            metric(l.copy("Повторяющиеся", "Recurring"), l.length(recurring.minutes), l.meetings(recurring.count))
                            metric(l.copy("Разовые", "One-off"), l.length(single.minutes), l.meetings(single.count))
                            metric(l.copy("Паузы < 10 мин", "Breaks < 10 min"), String(report.shortTransitions),
                                   l.copy("включая встречи подряд", "incl. back-to-back"))
                            metric(l.copy("Окна от часа", "Gaps ≥ 1 hour"), l.length(Workday.minutes(report.focusWindows)),
                                   l.copy("Дней без окна · ", "Days without a gap · ") + String(report.daysWithoutWindow))
                        }
                        if unknown.count > 0 {
                            Text(l.copy("Без данных о повторе · ", "Recurrence unknown · ") + l.meetings(unknown.count) + " · " + l.length(unknown.minutes))
                        }
                        Text(l.copy("По типам суммируется длительность каждой встречи. В загрузке пересечения учтены один раз.",
                                    "Type totals include each meeting in full. Load counts overlaps once.")).font(.caption).foregroundStyle(.secondary)
                        if let previous {
                            let delta = report.load - previous.load
                            let sign = delta > 0 ? "+" : ""
                            Text(l.copy("Сравнение с ", "Compared with ") + dates(previous.range) +
                                 "  ·  \(sign)\(delta) " + l.copy("п. п.", "pp") + "  ·  " + l.length(previous.busy) + l.copy(" ранее", " previously"))
                        } else if comparisonFailed {
                            HStack {
                                Text(l.copy("Предыдущий период недоступен. Сравнение пропущено.", "Previous period unavailable. Comparison omitted."))
                                Button(l.copy("Повторить", "Retry")) { revision += 1 }
                            }
                        } else {
                            Text(l.copy("Загружаем предыдущий период…", "Loading previous period…")).foregroundStyle(.secondary)
                        }
                        Text(advice(report)).font(.callout).padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        Text(l.copy("Занятость по часам, %", "Occupancy by hour, %")).font(.headline)
                        heatmap(report)
                        DisclosureGroup(l.copy("По дням", "Daily breakdown")) {
                            ForEach(report.days, id: \.date) { day in
                                HStack {
                                    Text(label(day.date)).frame(width: 60, alignment: .leading)
                                    ProgressView(value: Double(day.busy), total: 540).tint(color)
                                    Text(l.length(day.busy + day.outside)).frame(width: 95, alignment: .trailing)
                                }.help(l.copy("Полоса показывает только рабочие часы", "Bar shows working hours only"))
                            }
                        }
                        ranking(l.copy("Организаторы", "Organizers"), report.breakdown {
                            $0.isOrganizer ? l.copy("Я", "Me") : ($0.organizer ?? "—")
                        })
                        ranking(l.copy("Платформы", "Platforms"), report.breakdown {
                            $0.joinURL == nil ? l.copy("Без ссылки", "No link") : $0.platform.displayName
                        })
                        if counters.invitations {
                            ranking(l.copy("Мой ответ", "My response"), report.breakdown { event in
                                switch event.responseType {
                                case .accepted: return l.tr("meeting.attendees.status.accepted")
                                case .tentative: return l.tr("meeting.attendees.status.tentative")
                                case .organizer: return l.tr("meeting.attendees.status.organizer")
                                default: return l.tr("meeting.attendees.status.noresponse")
                                }
                            })
                        }
                        if !service.isDemo { teamSection(report) }
                        Text(l.copy("Считаем расписание, включая будущие события. Пересечения учитываются один раз. Исключены события на весь день, отменённые, отклонённые и отмеченные как «Свободен». Focus Time входит в занятость. В разбивках время разных групп может пересекаться.",
                                    "Scheduled time includes future events. Overlaps count once. All-day, cancelled, declined and explicitly free events are excluded. Focus Time counts as busy. Breakdowns can overlap."))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(compact ? 12 : 20).monospacedDigit()
                }
            } else if failed {
                Spacer()
                Text(l.copy("Не удалось загрузить выбранный период из Exchange.", "Could not load this period from Exchange."))
                Button(l.copy("Повторить", "Retry")) { revision += 1 }
                Spacer()
            } else {
                Spacer()
                ProgressView(l.copy("Загружаем расписание…", "Loading schedule…"))
                Spacer()
            }
        }
        .frame(minWidth: compact ? 0 : 650, minHeight: compact ? 0 : 490)
        .onChange(of: period, perform: periodChanged)
        .task(id: "\(period)-\(revision)-\(zone)-\(service.accounts.map(\.id))") { await load() }
    }

    private func load() async {
        report = nil
        previous = nil
        failed = false
        comparisonFailed = false
        var cal = AppTimeZone.calendar
        cal.firstWeekday = 2
        let now = Date()
        let unit: Calendar.Component = period >= 3 ? .month : .weekOfYear
        let step = period == 2 ? 4 : 1
        let anchor = cal.dateInterval(of: unit, for: now)!.start
        let end = (period == 1 || period == 4) ? anchor :
            (period == 2 ? cal.startOfDay(for: now) : cal.date(byAdding: unit, value: 1, to: anchor)!)
        let middle = cal.date(byAdding: unit, value: -step, to: end)!
        let start = cal.date(byAdding: unit, value: -step, to: middle)!
        do {
            let recent = DateInterval(start: middle, end: end)
            let earlier = DateInterval(start: start, end: middle)
            let rows = try await service.schedule(in: recent)
            try Task.checkCancellation()
            report = LoadReport(recent, events: rows, calendar: cal)
            let prior = try await service.schedule(in: earlier)
            try Task.checkCancellation()
            previous = LoadReport(earlier, events: prior, calendar: cal)
            DiagnosticLog.event("Analytics loaded answers=\(counters.invitations) overlaps=\(counters.overlaps) demo=\(service.isDemo) days=\(report?.days.count ?? 0)")
        } catch {
            guard !Task.isCancelled else { return }
            failed = report == nil
            comparisonFailed = report != nil
            DiagnosticLog.event("Analytics unavailable comparisonOnly=\(comparisonFailed)")
        }
    }

    private func label(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = AppTimeZone.zone
        f.dateFormat = "dd.MM"
        return f.string(from: date)
    }
    private func dates(_ range: DateInterval) -> String {
        label(range.start) + "–" + label(range.end.addingTimeInterval(-1))
    }

    private func advice(_ r: LoadReport) -> String {
        let gaps = l.copy("Окон от часа · ", "Gaps ≥60 min · ") + String(r.longGaps)
        if r.longest >= 180 {
            return gaps + l.copy(". Самый длинный блок без перерыва — ", ". Longest stretch without a break — ") + l.length(r.longest) + l.copy(". Добавьте паузу.", ". Add a break.")
        }
        if r.load >= 60 { return gaps + l.copy(". Выделите время для работы до следующего планирования.", ". Reserve focus time before the next planning session.") }
        guard counters.overlaps else { return gaps }
        return gaps + l.copy(". Пересечений · ", ". Overlaps · ") + String(r.days.reduce(0) { $0 + $1.conflicts.count })
    }

    private func metric(_ title: String, _ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 6) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }.padding(compact ? 8 : 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }

    private func heatmap(_ r: LoadReport) -> some View {
        let weekdays = l.effectiveLanguageCode == "ru" ? ["Пн","Вт","Ср","Чт","Пт"] : ["Mon","Tue","Wed","Thu","Fri"]
        return Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(width: 32, height: 1)
                ForEach(9..<18) { hour in Text(compact ? String(hour) : "\(hour):00").foregroundStyle(.secondary) }
            }
            ForEach(2..<7) { weekday in
                GridRow {
                    Text(weekdays[weekday - 2])
                    ForEach(9..<18) { hour in
                        let amount = r.heat(weekday: weekday, hour: hour)
                        Text(amount.map { String($0) } ?? "–").frame(maxWidth: .infinity, minHeight: 24)
                            .background(color.opacity(0.06 + Double(amount ?? 0) / 180), in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityLabel(weekdays[weekday - 2] + " \(hour):00 · \(amount ?? 0)%")
                    }
                }
            }
        }.font(.caption)
    }

    private func ranking(_ title: String, _ rows: [(String, Int)]) -> some View {
        DisclosureGroup(title) {
            ForEach(rows, id: \.0) { row in
                HStack { Text(row.0); Spacer(); Text(l.length(row.1)).bold() }
            }
        }
    }

    private func teamSection(_ report: LoadReport) -> some View {
        let keys = teams.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let unknown = l.copy("Без совпадения", "No match")
        return VStack(alignment: .leading, spacing: 6) {
            TextField(l.copy("Названия команд через запятую", "Team names, comma separated"), text: $teams)
                .textFieldStyle(.roundedBorder)
            Text(l.copy("Применяем первое совпадение в теме или категории встречи. Названия сохраняются на Mac.",
                        "Uses the first match in the subject or category. Names are saved locally.")).font(.caption).foregroundStyle(.secondary)
            if !keys.isEmpty {
                ranking(l.copy("Команды", "Teams"), report.breakdown { event in
                    keys.first { key in ([event.title] + event.categories).contains { $0.localizedCaseInsensitiveContains(key) } } ?? unknown
                })
            }
        }
    }
}
