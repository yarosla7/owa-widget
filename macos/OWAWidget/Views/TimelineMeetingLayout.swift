import Foundation

/// Only for presentation. Exchange identifiers stay unchanged for meeting actions.
struct TimelineOccurrence: Hashable, Sendable {
    let key: String
    let instance: String?
    let start: Date
    let end: Date
    let cancelled: Bool
    let declined: Bool

    init(_ event: CalendarEvent) {
        key = event.calendarKey
        instance = event.instanceKey
        start = event.startDate
        end = event.endDate
        cancelled = event.isEffectivelyCancelled
        declined = event.responseType == .declined
    }
}

struct HourSlotMeetingItem: Identifiable, Sendable, Hashable {
    struct ID: Hashable, Sendable {
        let occurrence: TimelineOccurrence
        let duplicate: Int
    }
    let id: ID

    let event: CalendarEvent
    let laneIndex: Int
    let laneCount: Int
}

struct DayHourSlot: Identifiable, Sendable, Hashable {
    let startDate: Date
    let endDate: Date
    let items: [HourSlotMeetingItem]

    var id: String { "\(startDate.timeIntervalSince1970)" }
}

struct TimelineBlockMetrics: Sendable, Hashable {
    let topOffset: Double
    let height: Double
}

struct TimelineCardFrame: Sendable, Hashable {
    let xOffset: Double
    let yOffset: Double
    let width: Double
    let height: Double

    var centerX: Double { xOffset + width / 2 }
    var centerY: Double { yOffset + height / 2 }
}

enum TimelineMeetingLayout {
    private static let slotDurationMinutes = 30

    static func makeHourSlots(
        events: [CalendarEvent],
        sectionDate: Date,
        calendar: Calendar = .current,
        startHour: Int = 0,
        endHour: Int = 24,
        referenceDate: Date? = nil
    ) -> [DayHourSlot] {
        let dayStart = calendar.startOfDay(for: sectionDate)
        let slotBounds = adjustedHourBounds(
            sectionDate: sectionDate,
            calendar: calendar,
            startHour: startHour,
            endHour: endHour,
            referenceDate: referenceDate
        )
        guard
            let sectionStart = calendar.date(byAdding: .hour, value: slotBounds.start, to: dayStart),
            let sectionEnd = calendar.date(byAdding: .hour, value: slotBounds.end, to: dayStart),
            sectionStart < sectionEnd
        else {
            return []
        }

        var slotsByIndex: [(index: Int, start: Date, end: Date)] = []
        var slotStart = sectionStart
        var slotIndex = 0
        while slotStart < sectionEnd {
            guard let slotEnd = calendar.date(byAdding: .minute, value: slotDurationMinutes, to: slotStart) else {
                break
            }
            slotsByIndex.append((index: slotIndex, start: slotStart, end: slotEnd))
            slotStart = slotEnd
            slotIndex += 1
        }

        var itemsBySlot: [Int: [HourSlotMeetingItem]] = Dictionary(
            uniqueKeysWithValues: slotsByIndex.map { ($0.index, []) }
        )

        let visible = events.filter {
            $0.startDate < sectionEnd && $0.endDate > sectionStart && $0.endDate > $0.startDate
        }.sorted(by: displayOrder)
        for cluster in clusters(visible, event: { $0 }) {
            for item in assignLanes(for: cluster) {
                guard let target = slotsByIndex.first(where: { item.event.startDate < $0.end }) else { continue }
                itemsBySlot[target.index, default: []].append(item)
            }
        }

        return slotsByIndex.map { slot in
            DayHourSlot(
                startDate: slot.start,
                endDate: slot.end,
                items: itemsBySlot[slot.index] ?? []
            )
        }
    }

    /// Organizer line on timeline cards: hidden in multi-lane compact layout except for non-first lanes when the meeting is at least one hour.
    static func showsTimelineOrganizer(laneIndex: Int, laneCount: Int, eventDuration: TimeInterval) -> Bool {
        let safeLaneCount = max(1, laneCount)
        if safeLaneCount <= 1 { return true }
        return laneIndex > 0 && eventDuration >= 3600
    }

    static func blockMetrics(
        for event: CalendarEvent,
        gridStart: Date,
        pointsPerMinute: Double,
        verticalGap: Double,
        minimumHeight: Double = 38,
        maximumHeight: Double = 96
    ) -> TimelineBlockMetrics {
        let minutesFromStart = max(0, event.startDate.timeIntervalSince(gridStart) / 60)
        let topOffset = minutesFromStart * pointsPerMinute
        let durationHeight = max(0, event.duration / 60 * pointsPerMinute)

        return TimelineBlockMetrics(
            topOffset: topOffset,
            height: durationHeight
        )
    }

    static func cardFrame(
        for event: CalendarEvent,
        laneIndex: Int,
        laneCount: Int,
        gridStart: Date,
        leftInset: Double,
        cardAreaWidth: Double,
        laneSpacing: Double,
        pointsPerMinute: Double,
        verticalGap: Double
    ) -> TimelineCardFrame {
        let safeLaneCount = max(1, laneCount)
        let safeLaneIndex = min(max(0, laneIndex), safeLaneCount - 1)
        let safeLaneSpacing = max(0, laneSpacing)
        let availableWidth = max(0, cardAreaWidth)
        let cardWidth = max(
            0,
            (availableWidth - Double(safeLaneCount - 1) * safeLaneSpacing) / Double(safeLaneCount)
        )
        let xOffset = leftInset + Double(safeLaneIndex) * (cardWidth + safeLaneSpacing)
        let metrics = blockMetrics(
            for: event,
            gridStart: gridStart,
            pointsPerMinute: pointsPerMinute,
            verticalGap: verticalGap
        )

        return TimelineCardFrame(
            xOffset: xOffset,
            yOffset: metrics.topOffset,
            width: cardWidth,
            height: metrics.height
        )
    }

    private static func adjustedHourBounds(
        sectionDate: Date,
        calendar: Calendar,
        startHour: Int,
        endHour: Int,
        referenceDate: Date?
    ) -> (start: Int, end: Int) {
        guard
            let referenceDate,
            calendar.isDate(referenceDate, inSameDayAs: sectionDate)
        else {
            return (startHour, endHour)
        }

        let currentHour = calendar.component(.hour, from: referenceDate)
        let safeStart = max(0, min(23, startHour))
        let safeEnd = max(safeStart + 1, min(24, endHour))
        let adjustedStart = min(safeStart, currentHour)
        let adjustedEnd = max(safeEnd, currentHour + 1)
        return (adjustedStart, adjustedEnd)
    }

    private static func displayOrder(_ a: CalendarEvent, _ b: CalendarEvent) -> Bool {
        if a.startDate != b.startDate { return a.startDate < b.startDate }
        // Keep the replacement on the left when both cards start together.
        let inactiveA = a.isEffectivelyCancelled || a.responseType == .declined
        let inactiveB = b.isEffectivelyCancelled || b.responseType == .declined
        if inactiveA != inactiveB { return !inactiveA }
        if a.endDate != b.endDate { return a.endDate < b.endDate }
        let title = a.title.localizedCaseInsensitiveCompare(b.title)
        if title != .orderedSame { return title == .orderedAscending }
        return a.calendarKey < b.calendarKey
    }

    static func makeOverlapClusters(items: [HourSlotMeetingItem]) -> [[HourSlotMeetingItem]] {
        clusters(items.sorted { displayOrder($0.event, $1.event) }, event: { $0.event })
    }

    private static func clusters<T>(_ sorted: [T], event: (T) -> CalendarEvent) -> [[T]] {
        var result: [[T]] = []
        var current: [T] = []
        var end = Date.distantPast
        for item in sorted {
            let meeting = event(item)
            if !current.isEmpty && meeting.startDate >= end {
                result.append(current)
                current = []
            }
            current.append(item)
            end = max(end, meeting.endDate)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func assignLanes(for events: [CalendarEvent]) -> [HourSlotMeetingItem] {
        // Keep the assignment per row. A cancellation and its replacement can share a key.
        var ends: [Date] = []
        var duplicates: [TimelineOccurrence: Int] = [:]
        let rows = events.map { event in
            let lane = ends.firstIndex { $0 <= event.startDate } ?? ends.count
            if lane == ends.count { ends.append(event.endDate) }
            else { ends[lane] = event.endDate }
            let occurrence = TimelineOccurrence(event)
            let duplicate = duplicates[occurrence, default: 0]
            duplicates[occurrence] = duplicate + 1
            let id = HourSlotMeetingItem.ID(occurrence: occurrence, duplicate: duplicate)
            return (id, event, lane)
        }
        return rows.map { id, event, lane in
            HourSlotMeetingItem(id: id, event: event, laneIndex: lane, laneCount: ends.count)
        }
    }
}
