import SwiftUI

enum PlannerSection: String {
    case day, week, month, analytics

    func range(containing date: Date, calendar: Calendar) -> DateInterval {
        var cal = calendar
        cal.firstWeekday = 2
        let unit: Calendar.Component = self == .month ? .month : self == .week ? .weekOfYear : .day
        return cal.dateInterval(of: unit, for: date)!
    }
}

/// Keep historical reads separate from the live reminder cache.
struct ScheduleReader<Content: View>: View {
    @EnvironmentObject private var service: CalendarService
    @EnvironmentObject private var l: LocalizationService
    let range: DateInterval
    @ViewBuilder let content: ([CalendarEvent]) -> Content
    @State private var rows: [CalendarEvent]?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let rows, !failed {
                content(rows)
            } else if failed {
                VStack(spacing: 12) {
                    Text(l.copy("Не удалось загрузить календарь за этот период.", "Could not load this period."))
                    Button(l.copy("Повторить", "Retry")) { retry += 1 }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: service.bookingFocus) { active in
            if !active && service.isDemo { retry += 1 }
        }
        .task(id: retry) {
            failed = false
            do {
                let fresh = try await service.schedule(in: range)
                try Task.checkCancellation()
                rows = fresh
                DiagnosticLog.event("Planner period loaded")
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                DiagnosticLog.event("Planner period read failed")
            }
        }
    }
}

struct CalendarOverview: View {
    var counters = PlannerCounters()
    @EnvironmentObject private var l: LocalizationService
    @AppStorage("planner.tint") private var tint = PlannerTint.blue.rawValue
    let section: PlannerSection
    @Binding var date: Date
    let openDay: (Date, CalendarEvent?) -> Void
    @State private var refresh = UUID()
    private var cal: Calendar { AppTimeZone.calendar }
    private var color: Color { PlannerTint(rawValue: tint)?.color ?? .blue }
    private var weekly: Bool { section == .week }
    private var weekdays: [String] {
        l.effectiveLanguageCode == "ru" ? ["Пн","Вт","Ср","Чт","Пт","Сб","Вс"] : ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"]
    }

    private func title(_ range: DateInterval) -> String {
        let f = DateFormatter()
        f.locale = l.locale
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.setLocalizedDateFormatFromTemplate(weekly ? "dMMM" : "LLLLyyyy")
        let first = f.string(from: range.start)
        guard weekly else { return first.prefix(1).uppercased() + String(first.dropFirst()) }
        f.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        return first + " – " + f.string(from: range.end.addingTimeInterval(-1))
    }

    var body: some View {
        let range = section.range(containing: date, calendar: cal)
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button { date = cal.date(byAdding: .day, value: -1, to: range.start)! } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel(l.copy("Назад", "Previous"))
                Button { date = range.end } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel(l.copy("Вперёд", "Next"))
                Button(l.copy("Сегодня", "Today")) { date = cal.startOfDay(for: Date()) }
                Text(title(range)).font(.title3.bold())
                Spacer()
                Text(AppTimeZone.shortLabel).foregroundStyle(.secondary)
                Button { refresh = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .help(l.copy("Обновить", "Refresh"))
            }
            ScheduleReader(range: range) { rows in
                let days = LoadReport(range, events: rows, calendar: cal).days
                if weekly { week(days) } else { month(days) }
            }.id(range).id(refresh)
            HStack(spacing: 16) {
                Label(weekly ? l.copy("Встречи", "Meetings") : l.copy("Загрузка с 09 до 18", "Load from 9 to 18"), systemImage: "square.fill").foregroundStyle(color)
                if weekly { Label("Focus Time", systemImage: "scope").foregroundStyle(.green) }
                if counters.overlaps {
                    Label(l.copy("Пересечения встреч", "Overlapping meetings"), systemImage: "rectangle.on.rectangle")
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text(l.copy("Выберите день, чтобы открыть расписание", "Select a day to see its schedule")).foregroundStyle(.secondary)
            }.font(.callout)
        }.padding(16)
    }

    private func month(_ days: [Workday]) -> some View {
        let padding = (cal.component(.weekday, from: days[0].date) + 5) % 7
        let rows = (days.count + padding + 6) / 7
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { i in
                    Text(weekdays[i]).font(.headline).frame(maxWidth: .infinity)
                        .foregroundStyle(i < 5 ? Color.primary : Color.secondary)
                }
            }
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(0..<7, id: \.self) { col in
                        let i = row * 7 + col - padding
                        if days.indices.contains(i) { monthCell(days[i]) }
                        else { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                    }
                }.frame(maxHeight: .infinity)
            }
        }
    }

    private func monthCell(_ day: Workday) -> some View {
        let today = cal.isDateInToday(day.date)
        let minutes = day.busy + day.outside
        let load = day.hasDayBlock ? 1 : Double(day.busy) / 540
        return Button { openDay(day.date, nil) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(String(cal.component(.day, from: day.date))).font(.headline)
                    Spacer(minLength: 0)
                    if counters.overlaps && !day.conflicts.isEmpty {
                        Image(systemName: "rectangle.on.rectangle").foregroundStyle(.orange)
                            .help(l.copy("Встречи пересекаются по времени", "Meetings overlap in time"))
                            .accessibilityLabel(l.copy("Пересечения встреч", "Overlapping meetings"))
                    }
                }
                if day.hasDayBlock {
                    Text(l.copy("Весь день", "All day"))
                } else if !day.meetings.isEmpty {
                    Text(l.length(minutes)).monospacedDigit()
                }
                if !day.meetings.isEmpty {
                    Text(l.meetings(day.meetings.count)).font(.caption).foregroundStyle(.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.75).padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(day.hours == nil ? Color.secondary.opacity(0.08) : color.opacity(0.04 + 0.47 * load),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color, lineWidth: today ? 2 : 0))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func week(_ days: [Workday]) -> some View {
        let spans = days.flatMap(\.occupied)
        let first = min(9, spans.map { cal.component(.hour, from: $0.start) }.min() ?? 9)
        let last = max(18, spans.map { cal.component(.hour, from: $0.end.addingTimeInterval(-1)) + 1 }.max() ?? 18)
        let scale: CGFloat = 64
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Color.clear.frame(width: 46, height: 1)
                ForEach(days.indices, id: \.self) { i in
                    let day = days[i]
                    Button { openDay(day.date, nil) } label: {
                        VStack(spacing: 3) {
                            Text(weekdays[i] + " " + String(cal.component(.day, from: day.date))).bold()
                                .foregroundStyle(cal.isDateInToday(day.date) ? color : .primary)
                            Text(day.hasDayBlock ? l.copy("Весь день", "All day") : l.length(day.busy + day.outside))
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(color.opacity(cal.isDateInToday(day.date) ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            ScrollView {
                HStack(alignment: .top, spacing: 4) {
                    VStack(spacing: 0) {
                        ForEach(first..<last, id: \.self) { hour in
                            Text(String(format: "%02d:00", hour)).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 46, height: scale, alignment: .topLeading)
                        }
                    }
                    ForEach(days, id: \.date) { day in
                        weekColumn(day, first: first, last: last, scale: scale)
                    }
                }.frame(height: CGFloat(last - first) * scale)
            }
        }
    }

    private func weekColumn(_ day: Workday, first: Int, last: Int, scale: CGFloat) -> some View {
        let items = TimelineMeetingLayout.makeHourSlots(events: day.meetings, sectionDate: day.date, calendar: cal).flatMap(\.items)
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(first..<last, id: \.self) { hour in
                        Rectangle().fill(Color.secondary.opacity(day.hours == nil || day.hasDayBlock || !(9..<18).contains(hour) ? 0.09 : 0.025))
                            .frame(height: scale).overlay(alignment: .top) { Divider() }
                    }
                }.contentShape(Rectangle()).onTapGesture { openDay(day.date, nil) }
                ForEach(items, id: \.event.calendarKey) { item in
                    let event = item.event
                    let width = geo.size.width / CGFloat(item.laneCount)
                    let start = max(0, hourOffset(event.startDate, on: day) - CGFloat(first))
                    let end = min(CGFloat(last - first), hourOffset(event.endDate, on: day) - CGFloat(first))
                    let height = max(2, (end - start) * scale - 2)
                    weekCard(item, day: day, height: height, width: width)
                        .offset(x: CGFloat(item.laneIndex) * width, y: start * scale + 1)
                }
            }
        }
    }

    private func hourOffset(_ date: Date, on day: Workday) -> CGFloat {
        if date < day.date { return 0 }
        if !cal.isDate(date, inSameDayAs: day.date) { return 24 }
        return CGFloat(cal.component(.hour, from: date)) + CGFloat(cal.component(.minute, from: date)) / 60
    }

    static func intervalLabel(_ event: CalendarEvent, calendar: Calendar) -> String {
        func clock(_ date: Date) -> String {
            String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        }
        return clock(event.startDate) + "–" + clock(event.endDate)
    }

    private func weekCard(_ item: HourSlotMeetingItem, day: Workday, height: CGFloat, width: CGFloat) -> some View {
        let event = item.event
        let accent = counters.overlaps && item.laneCount > 1 ? Color.orange : event.title == "Focus Time" ? .green : color
        let time = Self.intervalLabel(event, calendar: cal)
        return Button { openDay(day.date, event) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(time).font(.system(size: 10)).monospacedDigit().foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.55).allowsTightening(true)
                if height >= 26 {
                    Text(event.title).fontWeight(.medium).lineLimit(height > 49 ? 2 : 1)
                }
            }.font(.caption).padding(.horizontal, 4)
                .frame(width: max(1, width - 2), height: height, alignment: .leading)
                .background(accent.opacity(0.14))
                .overlay(alignment: .leading) { Rectangle().fill(accent).frame(width: 2) }
                .clipShape(RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(time + "  " + event.title).accessibilityLabel(time + "  " + event.title)
    }
}
