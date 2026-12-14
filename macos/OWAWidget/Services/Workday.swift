import Foundation

/// Half-open intervals. Calendar load counts occupied time once across accounts.
struct Workday {
    let date: Date
    let hours: DateInterval?
    let meetings: [CalendarEvent]
    let gaps: [DateInterval]
    let occupied: [DateInterval]
    let unanswered: [CalendarEvent]
    let shortTransitions: Int
    let conflicts: [CalendarEvent]
    let hasDayBlock: Bool
    let focusMinutes: Int

    static func active(_ event: CalendarEvent) -> Bool {
        !event.isMarkedFree && !event.isEffectivelyCancelled && event.responseType != .declined && event.endDate > event.startDate
    }

    static func merge(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for item in intervals.sorted(by: { $0.start < $1.start }) where item.duration > 0 {
            if let last = result.last, last.end >= item.start {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, item.end))
            } else {
                result.append(item)
            }
        }
        return result
    }

    static func minutes(_ intervals: [DateInterval], in bounds: DateInterval? = nil) -> Int {
        let seconds = intervals.reduce(0.0) { total, span in
            guard let bounds else { return total + span.duration }
            return total + max(0, min(span.end, bounds.end).timeIntervalSince(max(span.start, bounds.start)))
        }
        return Int(seconds / 60)
    }

    static func overlaps(_ item: CalendarEvent, with events: [CalendarEvent]) -> [CalendarEvent] {
        guard active(item), !item.isAllDay else { return [] }
        return events.filter {
            active($0) && !$0.isAllDay && ($0.id != item.id || $0.accountID != item.accountID)
                && $0.startDate < item.endDate && $0.endDate > item.startDate
        }
    }

    init(_ date: Date, events: [CalendarEvent], calendar cal: Calendar) {
        let start = cal.startOfDay(for: date)
        self.date = start
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let today = events.filter { $0.startDate < end && $0.endDate > start }
        unanswered = today.filter {
            $0.responseType == .notResponded && !$0.isOrganizer && !$0.isEffectivelyCancelled
                && $0.responseRequested != false && ($0.responseRequested == true || $0.organizer != nil)
        }.sorted { $0.startDate < $1.startDate }
        let relevant = today.filter(Self.active)
        let block = relevant.contains { $0.isAllDay }
        hasDayBlock = block
        let timed = relevant.filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
        meetings = timed
        func span(_ e: CalendarEvent) -> DateInterval {
            DateInterval(start: max(e.startDate, start), end: min(e.endDate, end))
        }
        occupied = Self.merge(timed.map(span))
        focusMinutes = Self.minutes(Self.merge(timed.filter {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "focus time"
        }.map(span)))
        var until = Date.distantPast
        var transitions = 0
        var clashes: [CalendarEvent] = []
        for event in timed {
            if event.startDate < until { clashes.append(event) }
            else if event.startDate.timeIntervalSince(until) < 600 { transitions += 1 }
            until = max(until, event.endDate)
        }
        shortTransitions = transitions
        conflicts = clashes
        let work: DateInterval? = (2...6).contains(cal.component(.weekday, from: start))
            ? DateInterval(start: cal.date(bySettingHour: 9, minute: 0, second: 0, of: start)!,
                           end: cal.date(bySettingHour: 18, minute: 0, second: 0, of: start)!) : nil
        hours = work
        var windows: [DateInterval] = []
        if let work, !block {
            var cursor = work.start
            for interval in occupied where interval.start < work.end && interval.end > work.start {
                if interval.start > cursor { windows.append(DateInterval(start: cursor, end: interval.start)) }
                cursor = max(cursor, interval.end)
            }
            if cursor < work.end { windows.append(DateInterval(start: cursor, end: work.end)) }
        }
        gaps = windows
    }

    var busy: Int { hours.map { Self.minutes(occupied, in: $0) } ?? 0 }
    var outside: Int { Self.minutes(occupied) - busy }
    var free: Int { Self.minutes(gaps) }

    func available(after now: Date, minimum: Int = 30) -> [DateInterval] {
        gaps.compactMap { gap in
            let start = max(gap.start, now)
            let rounded = Date(timeIntervalSince1970: ceil(start.timeIntervalSince1970 / 60) * 60)
            guard gap.end.timeIntervalSince(rounded) >= Double(minimum * 60) else { return nil }
            return DateInterval(start: rounded, end: gap.end)
        }
    }

    func options(after now: Date, minutes: Int, calendar cal: Calendar) -> [DateInterval] {
        guard [30, 60, 90, 120].contains(minutes) else { return [] }
        let length = Double(minutes * 60)
        return available(after: now, minimum: minutes).flatMap { gap -> [DateInterval] in
            var starts = [gap.start]
            let delta = 15 - cal.component(.minute, from: gap.start) % 15
            var next = gap.start.addingTimeInterval(Double(delta * 60))
            while next.addingTimeInterval(length) <= gap.end {
                starts.append(next)
                next = next.addingTimeInterval(900)
            }
            return starts.map { DateInterval(start: $0, duration: length) }
        }
    }
}

struct LoadReport {
    let days: [Workday]
    let events: [CalendarEvent]
    let range: DateInterval
    let calendar: Calendar
    init(_ range: DateInterval, events: [CalendarEvent], calendar cal: Calendar) {
        self.range = range
        calendar = cal
        let active = events.filter { Workday.active($0) && $0.startDate < range.end && $0.endDate > range.start }
        self.events = active.filter { !$0.isAllDay }
        var result: [Workday] = []
        var date = range.start
        while date < range.end {
            result.append(Workday(date, events: active, calendar: cal))
            date = cal.date(byAdding: .day, value: 1, to: date)!
        }
        days = result
    }
    var busy: Int { days.reduce(0) { $0 + $1.busy } }
    var outside: Int { days.reduce(0) { $0 + $1.outside } }
    var focus: Int { days.reduce(0) { $0 + $1.focusMinutes } }
    var capacity: Int { Workday.minutes(days.compactMap(\.hours)) }
    var load: Int { capacity > 0 ? Int((Double(busy) * 100 / Double(capacity)).rounded()) : 0 }
    var focusWindows: [DateInterval] { days.flatMap(\.gaps).filter { $0.duration >= 3600 } }
    var longGaps: Int { focusWindows.count }
    var shortTransitions: Int { days.reduce(0) { $0 + $1.shortTransitions } }
    var daysWithoutWindow: Int {
        days.filter { $0.hours != nil && !$0.hasDayBlock && !$0.gaps.contains { $0.duration >= 3600 } }.count
    }

    func totals(recurring: Bool?) -> (count: Int, minutes: Int) {
        let items = events.filter { $0.isRecurring == recurring }
        let spans = items.map { DateInterval(start: $0.startDate, end: $0.endDate) }
        return (items.count, Workday.minutes(spans, in: range))
    }
    var longest: Int { Int((days.flatMap(\.occupied).map(\.duration).max() ?? 0) / 60) }

    func heat(weekday: Int, hour: Int) -> Int? {
        let days = days.filter { calendar.component(.weekday, from: $0.date) == weekday }
        guard !days.isEmpty else { return nil }
        let minutes = days.reduce(0) { total, day in
            let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.date)!
            return total + Workday.minutes(day.occupied, in: DateInterval(start: start, duration: 3600))
        }
        return Int((Double(minutes) * 100 / Double(days.count * 60)).rounded())
    }

    func breakdown(_ label: (CalendarEvent) -> String) -> [(String, Int)] {
        Dictionary(grouping: events, by: label).map { name, items in
            (name, Workday.minutes(Workday.merge(items.map { DateInterval(start: $0.startDate, end: $0.endDate) }), in: range))
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
    }
}

enum ScheduleChange: Equatable {
    case invitation, moved, cancelled

    static func compare(old: [CalendarEvent], new: [CalendarEvent], overlap: DateInterval, now: Date) -> [(ScheduleChange, CalendarEvent)] {
        var prior: [String: CalendarEvent] = [:]
        func key(_ event: CalendarEvent) -> String { event.accountID.uuidString + "|" + event.id }
        for item in old { prior[key(item)] = item }
        return new.compactMap { item in
            guard !item.id.hasPrefix("local:"), !item.isOrganizer, item.responseType != .organizer, item.responseType != .declined,
                  item.endDate > now, item.startDate >= overlap.start, item.startDate < overlap.end else { return nil }
            guard let first = prior[key(item)] else {
                return !item.isEffectivelyCancelled && item.responseType == .notResponded ? (.invitation, item) : nil
            }
            guard !first.isEffectivelyCancelled, first.responseType != .declined else { return nil }
            if item.isEffectivelyCancelled { return (.cancelled, item) }
            if first.startDate != item.startDate || first.endDate != item.endDate { return (.moved, item) }
            return nil
        }
    }
}
