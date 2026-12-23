import SwiftUI
import AppKit

struct MeetingDaySection: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let date: Date
    let timedEvents: [CalendarEvent]
    let allDayEvents: [CalendarEvent]

    static func partition(
        events: [CalendarEvent],
        label: String,
        dayStart: Date,
        dayEnd: Date
    ) -> MeetingDaySection {
        let inDay = events.filter { $0.startDate < dayEnd && $0.endDate > dayStart }
        let allDay = inDay
            .filter { $0.isAllDay }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let timed = inDay.filter { !$0.isAllDay }
        return MeetingDaySection(
            label: label,
            date: dayStart,
            timedEvents: timed,
            allDayEvents: allDay
        )
    }
}

struct MeetingListView: View {
    let sections: [MeetingDaySection]
    var openings: [DateInterval] = []
    var reserve: (Date) -> Void = { _ in }
    var contentHorizontalPadding: CGFloat = 12
    var selectedEvent: CalendarEvent? = nil
    var onSelect: (CalendarEvent) -> Void = { _ in }
    var workHoursOnly = false
    var popup = false
    @EnvironmentObject private var localization: LocalizationService

    private let timeColumnWidth: CGFloat = 56

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { section in
                        Section {
                            hourlySection(section: section, proxy: proxy)
                        } header: {
                            VStack(alignment: .leading, spacing: 0) {
                                sectionHeader(section.label)
                                AllDayEventsHeaderView(
                                    events: section.allDayEvents,
                                    contentHorizontalPadding: contentHorizontalPadding,
                                    timeColumnWidth: timeColumnWidth,
                                    selectedEventID: selectedEvent?.id,
                                    onSelect: onSelect
                                )
                            }
                            .background(Color(nsColor: .windowBackgroundColor).opacity(0.95))
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func sectionHeader(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.95))
    }

    // MARK: - Section layout

    @ViewBuilder
    private func hourlySection(
        section: MeetingDaySection, proxy: ScrollViewProxy
    ) -> some View {
        let slots = TimelineMeetingLayout.makeHourSlots(
            events: section.timedEvents,
            sectionDate: section.date,
            calendar: AppTimeZone.calendar,
            startHour: workHoursOnly ? 9 : 0,
            endHour: workHoursOnly ? 18 : 24,
            referenceDate: workHoursOnly ? nil : Date()
        )

        if let first = slots.first, let last = slots.last {
            let grid = DayGrid(items: slots.flatMap(\.items), start: first.startDate, end: last.endDate, popup: popup, openings: openings)
            let columns = grid.cards.map(\.columns).max() ?? 1
            let minWidth = timeColumnWidth + 10 + grid.minimumWidth
            let height = grid.y(last.endDate)
            GeometryReader { geo in
                if geo.size.width < minWidth {
                    ScrollView(.horizontal) {
                        gridContent(grid, slots: slots).frame(width: minWidth, height: height)
                    }
                } else {
                    gridContent(grid, slots: slots)
                }
            }
            .frame(height: height)
            .background(alignment: .topLeading) {
                if section.date == sections.first?.date {
                    TimelineOpeningMarker(
                        day: section.date, opening: grid.opening(now: Date(), calendar: AppTimeZone.calendar),
                        header: section.allDayEvents.isEmpty ? 24 : 62, proxy: proxy
                    ).id(section.date)
                }
            }
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.bottom, 12)
            #if DEBUG
            .onAppear {
                DiagnosticLog.event("Day grid popup=\(popup) cards=\(grid.cards.count) columns=\(columns)")
            }
            #endif
        }
    }

    private func gridContent(_ grid: DayGrid, slots: [DayHourSlot]) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(slots) { slot in
                    timeGridRow(slot, grid: grid)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    let inset = timeColumnWidth + 10
                    let width = max(grid.minimumWidth, geo.size.width - inset)
                    ForEach(grid.focusSlots) { slot in
                        focusButton(slot.interval, frame: grid.frame(for: slot, in: width))
                    }
                    ForEach(grid.cards) { card in
                        meetingCard(card, frame: grid.frame(for: card, in: width))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    private func focusButton(_ gap: DateInterval, frame: TimelineCardFrame) -> some View {
        let span = localization.span(gap)
        let duration = localization.length(Int(gap.duration / 60))
        return Button { reserve(gap.start) } label: {
            ViewThatFits {
                HStack {
                    Label(span, systemImage: "scope")
                    Spacer()
                    Text(duration)
                }
                VStack(spacing: 2) {
                    Text(span)
                    Label(duration, systemImage: "scope")
                }
                Text(span)
            }
            .font(.caption.weight(.medium)).monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: frame.width, height: frame.height)
            .foregroundStyle(PlannerTint.current)
            .background(PlannerTint.current.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PlannerTint.current.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus Time, \(span), \(duration)")
        .help("Focus Time · \(span) · \(duration)")
        .position(x: timeColumnWidth + 10 + frame.centerX, y: frame.centerY)
    }

    private func meetingCard(_ card: DayGrid.Card, frame: TimelineCardFrame) -> some View {
        let inset = timeColumnWidth + 10
        let event = card.item.event
        return Button { onSelect(event) } label: {
            TimelineMeetingBlockView(
                event: event,
                compact: card.item.laneCount > 1,
                showsOrganizer: card.item.laneCount == 1,
                isSelected: selectedEvent.map(TimelineOccurrence.init) == card.id.occurrence
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11yEventLabel(event))
        .accessibilityHint(localization.tr("a11y.meeting.open.details.hint"))
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .clipped()
        .overlay(alignment: .topLeading) {
            if let depth = card.depth, depth > 0 {
                Path { p in
                    p.move(to: CGPoint(x: -10, y: card.stemStart - card.top))
                    p.addLine(to: CGPoint(x: -10, y: 12))
                    p.addQuadCurve(to: CGPoint(x: -4, y: 18), control: CGPoint(x: -10, y: 18))
                    p.addLine(to: CGPoint(x: 0, y: 18))
                }
                .stroke(meetingAccentColor(for: event).opacity(0.65), lineWidth: 1.4)
                .allowsHitTesting(false)
            }
        }
        .help(localization.span(DateInterval(start: event.startDate, duration: max(0, event.duration))) + "  " + event.title)
        .position(x: inset + frame.centerX, y: frame.centerY)
    }

    // MARK: - Time grid row (no cards)

    private func timeGridRow(_ slot: DayHourSlot, grid: DayGrid) -> some View {
        let fixedHeight = grid.y(slot.endDate) - grid.y(slot.startDate)
        let middle = slot.startDate.addingTimeInterval(15 * 60)
        let quarterOffset = grid.y(middle) - grid.y(slot.startDate)
        let expanded = fixedHeight > 45 || !slot.items.isEmpty
        let isCurrentSlot = isCurrentTimeSlot(slot)
        let isHalfHourSlot = AppTimeZone.calendar.component(.minute, from: slot.startDate) == 30

        return HStack(alignment: .top, spacing: 10) {
            Text(!isHalfHourSlot || expanded ? localization.shortTime(slot.startDate) : "")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: timeColumnWidth, alignment: .trailing)

            Color.clear
        }
        .frame(height: fixedHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isCurrentSlot ? Color.accentColor.opacity(0.08) : .clear)
        )
        .overlay(alignment: .top) {
            if !isHalfHourSlot || expanded {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.4))
                    .frame(height: 1)
                    .padding(.leading, timeColumnWidth + 10)
            }
        }
        .overlay(alignment: .topLeading) {
            if expanded && min(quarterOffset, fixedHeight - quarterOffset) >= 15 {
                Text(localization.shortTime(middle))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: timeColumnWidth, alignment: .trailing)
                    .offset(y: quarterOffset)
            }
        }
        // The grid is a visual scaffold; VoiceOver should focus on actual meeting cards.
        .accessibilityHidden(true)
    }

    private func a11yEventLabel(_ event: CalendarEvent) -> String {
        let time = "\(localization.shortTime(event.startDate))–\(localization.shortTime(event.endDate))"
        var parts: [String] = [event.title, time]
        if event.isHappeningNow {
            parts.append(localization.tr("meeting.happening.now"))
        }
        if let organizer = event.organizer, !organizer.isEmpty {
            parts.append(organizer)
        }
        if event.joinURLForActions != nil {
            parts.append(localization.tr("a11y.meeting.has.join"))
        }
        if event.isEffectivelyCancelled {
            parts.append(localization.tr("meeting.status.cancelled"))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Scroll helpers

    private func isCurrentTimeSlot(_ slot: DayHourSlot) -> Bool {
        let now = Date()
        return slot.startDate <= now && now < slot.endDate
    }
}

// The marker belongs to the vertical scroll view, even when cards need an inner horizontal one.
// An empty first layout is provisional. Scroll again only when real timed events arrive.
private struct TimelineOpeningMarker: View {
    let day: Date
    let opening: DayGrid.Opening
    let header: Double
    let proxy: ScrollViewProxy
    @State private var positioned = false
    private var target: String { "timeline-opening-\(day.timeIntervalSince1970)" }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: 1, height: max(0, opening.offset - header))
            Color.clear.frame(width: 1, height: 1).id(target)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: opening.meeting != nil) {
            guard !positioned else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            proxy.scrollTo(target, anchor: .top)
            positioned = opening.meeting != nil
        }
        .onDisappear { positioned = false }
    }
}
