import Foundation

enum MeetingResponseType: String, Codable, Sendable, Hashable {
    case notResponded, accepted, tentative, declined, organizer
}

enum MeetingResponseAction: Sendable {
    case accept, tentative, decline
}

extension MeetingResponseType {
    var selectedReply: MeetingResponseAction? {
        switch self {
        case .accepted: .accept
        case .tentative: .tentative
        case .declined: .decline
        case .notResponded, .organizer: nil
        }
    }

    var attendanceKey: String {
        switch self {
        case .accepted: "meeting.attendance.accepted"
        case .declined: "meeting.attendance.declined"
        case .tentative, .notResponded: "meeting.attendance.unconfirmed"
        case .organizer: "meeting.role.organizer"
        }
    }
}

extension CalendarEvent {
    /// Resolve the open card against the current calendar, including recurring instances.
    /// A cancellation and its replacement can coexist under one Exchange identifier.
    func currentOccurrence(in events: [CalendarEvent]) -> CalendarEvent? {
        let matches = events.filter {
            $0.accountID == accountID && $0.id == id && $0.startDate == startDate && $0.endDate == endDate
                && (instanceKey == nil || $0.instanceKey == nil || $0.instanceKey == instanceKey)
        }
        if let same = matches.first(where: { $0.isEffectivelyCancelled == isEffectivelyCancelled }) {
            return same
        }
        return isEffectivelyCancelled ? nil : matches.first
    }
}
