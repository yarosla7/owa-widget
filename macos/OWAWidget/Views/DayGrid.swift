import Foundation

/// Shared time scale for cards, grid lines, current time and Focus Time.
struct DayGrid {
    struct Card: Identifiable {
        let item: HourSlotMeetingItem
        let top: Double
        let height: Double
        let depth: Int?
        let stemStart: Double
        let sharesFocusLane: Bool
        var id: HourSlotMeetingItem.ID { item.id }
        var columns: Int { depth == nil ? item.laneCount : 1 }

        func frame(in width: Double) -> TimelineCardFrame {
            let column = width / Double(columns)
            let x = depth.map { Double($0) * 20 } ?? (Double(item.laneIndex) * column)
            let right = depth == nil ? x + column : width
            return TimelineCardFrame(xOffset: x, yOffset: top, width: max(0, right - x - 5), height: height)
        }
    }

    struct FocusSlot: Identifiable {
        let interval: DateInterval
        let sharesRow: Bool
        var id: Date { interval.start }
    }

    private struct Row {
        let item: HourSlotMeetingItem
        let start: Date
        let end: Date
        var depth: Int?
        var index = 0
        var count = 1
        var minimum: Double { depth == nil && item.laneCount > 1 ? 68 : 60 }
    }

    let cards: [Card]
    let focusSlots: [FocusSlot]
    private static let minimumLane = 112.0
    private let sharedCardWidth: Double
    let minimumWidth: Double

    // Reserve one consistent lane across partial overlaps, including a gap
    // spanning several independent clusters. Never move a time anchor.
    private func focusWidth(in width: Double) -> Double {
        min(196, max(Self.minimumLane, min(width * 0.35, width - sharedCardWidth)))
    }

    func frame(for card: Card, in width: Double) -> TimelineCardFrame {
        card.frame(in: card.sharesFocusLane ? width - focusWidth(in: width) : width)
    }

    func frame(for slot: FocusSlot, in width: Double) -> TimelineCardFrame {
        let span = slot.interval
        let w = slot.sharesRow ? focusWidth(in: width) : width
        return TimelineCardFrame(xOffset: width - w, yOffset: y(span.start) + 2,
                                 width: w, height: max(0, y(span.end) - y(span.start) - 4))
    }

    private let times: [Date]
    private let positions: [Date: Double]

    init(items: [HourSlotMeetingItem], start: Date, end: Date, popup: Bool,
         openings: [DateInterval] = []) {
        let visible = openings.filter { $0.start < end && start < $0.end && $0.duration > 0 }
        var sharedStarts = Set<Date>()
        var sharedCards = Set<HourSlotMeetingItem.ID>()
        var rows: [Row] = []
        for group in TimelineMeetingLayout.makeOverlapClusters(items: items) {
            // Cancelled, declined and explicitly free cards remain visible but
            // do not consume availability. Keep every lane in their cluster aligned.
            guard let first = group.first else { continue }
            let left = max(start, first.event.startDate)
            let right = min(end, group.reduce(first.event.endDate) { max($0, $1.event.endDate) })
            let hits = visible.filter { $0.start < right && left < $0.end }
            if !hits.isEmpty {
                sharedStarts.formUnion(hits.map(\.start))
                sharedCards.formUnion(group.map(\.id))
            }
            let stairs = popup && first.laneCount + (hits.isEmpty ? 0 : 1) >= 3
            var active: [Date] = []
            var i = 0
            while i < group.count {
                let item = group[i]
                let from = max(start, item.event.startDate)
                let until = min(end, item.event.endDate)
                guard from < until else { i += 1; continue }
                if !stairs {
                    rows.append(Row(item: item, start: from, end: until))
                    i += 1
                    continue
                }
                // Equal starts share a time anchor and get separate, equally tall rows.
                var next = i + 1
                while next < group.count && group[next].event.startDate <= from { next += 1 }
                active.removeAll { $0 <= from }
                let stop = next < group.count ? min(until, group[next].event.startDate) : until
                for j in i..<next {
                    rows.append(Row(item: group[j], start: from, end: stop, depth: min(2, active.count),
                                    index: j - i, count: next - i))
                    active.append(group[j].event.endDate)
                }
                i = next
            }
        }

        // At each end, enforce all minimum heights without moving an earlier anchor.
        let ends = Dictionary(grouping: rows, by: \.end)
        let anchors = Set(rows.map(\.start) + Array(ends.keys) + [start, end]).sorted()
        var points: [Date: Double] = [:]
        var last = start
        var offset = 0.0
        for time in anchors {
            offset += time.timeIntervalSince(last) / 60
            for row in ends[time] ?? [] {
                offset = max(offset, points[row.start]! + row.minimum * Double(row.count))
            }
            points[time] = offset
            last = time
        }
        times = anchors
        positions = points
        // Continue a branch when concurrency drops back to a shallower level.
        var stems = [0.0, 0.0, 0.0]
        let laidOut = rows.map { row in
            let top = points[row.start]!
            let stride = (points[row.end]! - top) / Double(row.count)
            let y = top + Double(row.index) * stride + 1
            let level = row.depth ?? 0
            let stemStart = stems[level]
            if level < 2 { stems[level + 1] = y + stride - 5 }
            stems[level] = y + 12
            return Card(item: row.item, top: y, height: stride - 5,
                        depth: row.depth, stemStart: stemStart, sharesFocusLane: sharedCards.contains(row.item.id))
        }
        cards = laidOut
        focusSlots = visible.map { FocusSlot(interval: $0, sharesRow: sharedStarts.contains($0.start)) }
        sharedCardWidth = Double(laidOut.filter(\.sharesFocusLane).map(\.columns).max() ?? 0) * 138
        minimumWidth = max(Double(laidOut.map(\.columns).max() ?? 1) * 138,
                           sharedCardWidth + Self.minimumLane)
    }

    func y(_ time: Date) -> Double {
        if let position = positions[time] { return position }
        guard let i = times.firstIndex(where: { $0 > time }) else { return positions[times.last!]! }
        if i == 0 { return 0 }
        let a = times[i - 1], b = times[i]
        let fraction = time.timeIntervalSince(a) / b.timeIntervalSince(a)
        return positions[a]! + (positions[b]! - positions[a]!) * fraction
    }
}

// Keep the calendar's vertical target independent of card lanes and horizontal scrolling.
extension DayGrid {
    struct Opening: Equatable {
        let offset: Double
        let meeting: Date?
    }

    func opening(now: Date, calendar: Calendar) -> Opening {
        let start = times[0]
        let today = calendar.isDate(start, inSameDayAs: now)
        let events = cards.map { $0.item.event }.filter {
            !$0.isAllDay && !$0.isEffectivelyCancelled && $0.responseType != .declined
        }
        let ongoing = events.filter { $0.startDate <= now && now < $0.endDate }.map(\.startDate).max()
        let upcoming = events.map(\.startDate).filter { $0 > now }.min()
        let meeting = today ? ongoing ?? upcoming ?? events.map(\.startDate).max() : events.map(\.startDate).min()
        guard let meeting else {
            let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start) ?? start
            return Opening(offset: y(today ? max(morning, now.addingTimeInterval(-3600)) : morning), meeting: nil)
        }
        // Short, overlapping events stretch the grid. Keep the target card on screen even then.
        let offset = max(y(meeting.addingTimeInterval(-3600)), y(meeting) - 100)
        return Opening(offset: offset, meeting: meeting)
    }
}
