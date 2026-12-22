import Foundation

enum OWACalendarViewRequestPayload {
    static func make(
        start: Date,
        end: Date,
        timezoneID: String,
        folderIdentifier: OWAFolderIdentifier?
    ) -> [String: Any] {
        let localFmt = localDateFormatter()
        return [
            "__type": "GetCalendarViewJsonRequest:#Exchange",
            "Header": commonHeader(timezoneID: timezoneID),
            "Body": [
                "__type": "GetCalendarViewRequest:#Exchange",
                "CalendarId": calendarID(folderIdentifier: folderIdentifier),
                "RangeStart": localFmt.string(from: start),
                "RangeEnd": localFmt.string(from: end),
            ] as [String: Any],
        ]
    }

    private static func calendarID(folderIdentifier: OWAFolderIdentifier?) -> [String: Any] {
        if let folderIdentifier {
            var folder: [String: Any] = [
                "__type": "FolderId:#Exchange",
                "Id": folderIdentifier.id,
            ]
            if let changeKey = folderIdentifier.changeKey {
                folder["ChangeKey"] = changeKey
            }
            return [
                "__type": "TargetFolderId:#Exchange",
                "BaseFolderId": folder,
            ]
        }

        return [
            "__type": "TargetFolderId:#Exchange",
            "BaseFolderId": [
                "__type": "DistinguishedFolderId:#Exchange",
                "Id": "calendar",
            ] as [String: Any],
        ]
    }

    private static func commonHeader(timezoneID: String) -> [String: Any] {
        [
            "__type": "JsonRequestHeaders:#Exchange",
            "RequestServerVersion": "V2017_08_18",
            "TimeZoneContext": [
                "__type": "TimeZoneContext:#Exchange",
                "TimeZoneDefinition": [
                    "__type": "TimeZoneDefinitionType:#Exchange",
                    "Id": timezoneID,
                ] as [String: Any],
            ] as [String: Any],
        ]
    }

    private static func localDateFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        return f
    }
}

// MARK: - GetCalendarEvent (attendees)

enum OWAGetCalendarEventPayload {
    /// Mirrors the OWA web client's calendar peek request (`action=GetCalendarEvent`). `GetCalendarView`
    /// (the sync request) does not return attendee collections; `GetCalendarEvent` returns the full
    /// event — including `RequiredAttendees`/`OptionalAttendees` — for a single event id.
    static func make(itemId: String, changeKey: String?, timezoneID: String) -> [String: Any] {
        var eventId: [String: Any] = [
            "__type": "ItemId:#Exchange",
            "Id": itemId,
        ]
        if let changeKey {
            eventId["ChangeKey"] = changeKey
        }
        return [
            "__type": "GetCalendarEventJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID),
            "Body": [
                "__type": "GetCalendarEventRequest:#Exchange",
                "EventIds": [eventId],
                "ItemShape": [
                    "__type": "ItemResponseShape:#Exchange",
                    "BaseShape": "IdOnly",
                    "FilterHtmlContent": true,
                    "BlockExternalImagesIfSenderUntrusted": true,
                    "BlockContentFromUnknownSenders": false,
                    "AddBlankTargetToLinks": true,
                    "ClientSupportsIrm": true,
                    "FilterInlineSafetyTips": true,
                    "MaximumBodySize": 0,
                    "BodyType": "HTML",
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - Shared helpers

private func owaSharedHeader(timezoneID: String, version: String = "V2017_08_18") -> [String: Any] {
    [
        "__type": "JsonRequestHeaders:#Exchange",
        "RequestServerVersion": version,
        "TimeZoneContext": [
            "__type": "TimeZoneContext:#Exchange",
            "TimeZoneDefinition": [
                "__type": "TimeZoneDefinitionType:#Exchange",
                "Id": timezoneID,
            ] as [String: Any],
        ] as [String: Any],
    ]
}

private func owaLocalDateFormatter() -> DateFormatter {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone.current
    return f
}

/// Wall-clock time with milliseconds, as the OWA web client sends it for write actions
/// (`2026-01-28T10:00:00.000`). Kept separate from the read formatter so the read requests,
/// which already work, are not changed.
private func owaWriteDateFormatter() -> DateFormatter {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone.current
    return f
}

// MARK: - FindPeople

enum OWAFindPeoplePayload {
    /// Calendar attendee lookup in the OWA compose view.
    /// **No `ParentFolderId`** — differs from GAL-bulk scripts; includes `AggregationRestriction`, `Context`, and
    /// `PersonaShape.AdditionalProperties`. Requires URL `…FindPeople&ID=-199&AC=1` and headers `X-OWA-ActionId` / `X-OWA-ActionName`.
    static func makeComposeCalendarHAR(query: String, timezoneID: String) -> [String: Any] {
        let aggregationRestriction: [String: Any] = [
            "__type": "RestrictionType:#Exchange",
            "Item": [
                "__type": "Or:#Exchange",
                "Items": [
                    [
                        "__type": "Exists:#Exchange",
                        "Item": [
                            "__type": "PropertyUri:#Exchange",
                            "FieldURI": "PersonaEmailAddress",
                        ] as [String: Any],
                    ],
                    [
                        "__type": "IsEqualTo:#Exchange",
                        "Item": [
                            "__type": "PropertyUri:#Exchange",
                            "FieldURI": "PersonaType",
                        ] as [String: Any],
                        "FieldURIOrConstant": [
                            "__type": "FieldURIOrConstantType:#Exchange",
                            "Item": [
                                "__type": "Constant:#Exchange",
                                "Value": "DistributionList",
                            ] as [String: Any],
                        ] as [String: Any],
                    ],
                ] as [Any],
            ] as [String: Any],
        ]
        let context: [[String: Any]] = [
            ["__type": "ContextProperty:#Exchange", "Key": "AppName", "Value": "OWA"],
            ["__type": "ContextProperty:#Exchange", "Key": "AppScenario", "Value": "Calendar"],
            ["__type": "ContextProperty:#Exchange", "Key": "ClientSessionId", "Value": ""],
        ]
        return [
            "__type": "FindPeopleJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID, version: "Exchange2013"),
            "Body": [
                "__type": "FindPeopleRequest:#Exchange",
                "IndexedPageItemView": [
                    "__type": "IndexedPageView:#Exchange",
                    "BasePoint": "Beginning",
                    "Offset": 0,
                ] as [String: Any],
                "QueryString": query,
                "AggregationRestriction": aggregationRestriction,
                "PersonaShape": [
                    "__type": "PersonaResponseShape:#Exchange",
                    "BaseShape": "Default",
                    "AdditionalProperties": [
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaAttributions"],
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaCompanyName"],
                    ],
                ] as [String: Any],
                "ShouldResolveOneOffEmailAddress": true,
                "SearchPeopleSuggestionIndex": false,
                "Context": context,
            ] as [String: Any],
        ]
    }
}

// MARK: - GetUserAvailabilityInternal

enum OWAUserAvailabilityPayload {
    static func make(emails: [String], start: Date, end: Date, timezoneID: String) -> [String: Any] {
        let fmt = owaLocalDateFormatter()
        let mailboxes: [[String: Any]] = emails.map { email in
            [
                "__type": "MailboxData:#Exchange",
                "Email": [
                    "__type": "EmailAddress:#Exchange",
                    "Address": email,
                ] as [String: Any],
            ]
        }
        return [
            "request": [
                "__type": "GetUserAvailabilityInternalJsonRequest:#Exchange",
                "Header": owaSharedHeader(timezoneID: timezoneID, version: "Exchange2013"),
                "Body": [
                    "__type": "GetUserAvailabilityRequest:#Exchange",
                    "MailboxDataArray": mailboxes,
                    "FreeBusyViewOptions": [
                        "__type": "FreeBusyViewOptions:#Exchange",
                        "MergedFreeBusyIntervalInMinutes": 30,
                        "RequestedView": "DetailedMerged",
                        "TimeWindow": [
                            "__type": "Duration:#Exchange",
                            "StartTime": fmt.string(from: start),
                            "EndTime": fmt.string(from: end),
                        ] as [String: Any],
                    ] as [String: Any],
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - CreateCalendarEvent

enum OWACreateCalendarEventPayload {
    /// HTML for calendar item body; plain-text lines become `<br/>`-separated escaped text.
    static func calendarBodyHTML(plainAgenda: String) -> String {
        let sanitized = plainAgenda.replacingOccurrences(of: "]]>", with: "]] >")
        let trimmed = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return emptyHTMLBody() }
        let inner = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
            .map { escapePlainForHTMLFragment(String($0)) }
            .joined(separator: "<br/>")
        return "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\">" +
            "</head><body dir=\"ltr\"><div>\(inner)</div></body></html>"
    }

    private static func escapePlainForHTMLFragment(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func emptyHTMLBody() -> String {
        "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\">" +
        "</head><body dir=\"ltr\"><div><br></div></body></html>"
    }

    /// Стандартный EWS-форматтер для дат в UTC: `yyyy-MM-dd'T'HH:mm:ss'Z'`.
    static func ewsDateFormatter() -> DateFormatter {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return fmt
    }

    /// Чистый XML-эскейп для значений в EWS SOAP-payload.
    static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Собирает SOAP-envelope для EWS `CreateItem` (приглашение на встречу).
    ///
    /// Чистая функция — без сети и без actor-зависимостей, чтобы покрывать
    /// тестами экранирование XML, порядок Required → Optional и защиту CDATA.
    static func createItemSOAP(
        title: String,
        agenda: String,
        location: String,
        start: Date,
        end: Date,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee] = [],
        dateFormatter: DateFormatter? = nil
    ) -> String {
        let fmt = dateFormatter ?? ewsDateFormatter()

        func attendeesXML(_ list: [ResolvedAttendee]) -> String {
            list.map { a in
                "<t:Attendee><t:Mailbox><t:EmailAddress>\(escapeXML(a.email))</t:EmailAddress></t:Mailbox></t:Attendee>"
            }.joined()
        }

        // EWS schema order: RequiredAttendees must precede OptionalAttendees in CalendarItem.
        // Пустой `<t:RequiredAttendees/>` Exchange отвергает на схеме — поэтому при отсутствии
        // участников опускаем элемент полностью и превращаем CreateItem в обычный appointment.
        let requiredXML = requiredAttendees.isEmpty
            ? ""
            : "<t:RequiredAttendees>\(attendeesXML(requiredAttendees))</t:RequiredAttendees>"
        let optionalXML = optionalAttendees.isEmpty
            ? ""
            : "<t:OptionalAttendees>\(attendeesXML(optionalAttendees))</t:OptionalAttendees>"

        // SendToNone превращает запрос в self-only appointment без рассылки приглашений;
        // если есть хотя бы один участник — копируем приглашение всем и сохраняем в календарь.
        let sendDisposition = requiredAttendees.isEmpty && optionalAttendees.isEmpty
            ? "SendToNone"
            : "SendToAllAndSaveCopy"

        let agendaTrimmed = agenda.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyXML: String
        if agendaTrimmed.isEmpty {
            bodyXML = ""
        } else {
            let html = calendarBodyHTML(plainAgenda: agenda)
            bodyXML = "<t:Body BodyType=\"HTML\"><![CDATA[\(html)]]></t:Body>"
        }

        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let locationXML = trimmedLocation.isEmpty
            ? ""
            : "<t:Location>\(escapeXML(trimmedLocation))</t:Location>"

        return """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
        xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
        xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header>
            <t:RequestServerVersion Version="Exchange2013_SP1"/>
            <t:TimeZoneContext><t:TimeZoneDefinition Id="UTC"/></t:TimeZoneContext>
          </soap:Header>
          <soap:Body>
            <m:CreateItem SendMeetingInvitations="\(sendDisposition)">
              <m:SavedItemFolderId><t:DistinguishedFolderId Id="calendar"/></m:SavedItemFolderId>
              <m:Items>
                <t:CalendarItem>
                  <t:Subject>\(escapeXML(title))</t:Subject>
                  \(bodyXML)
                  <t:ReminderIsSet>true</t:ReminderIsSet>
                  <t:ReminderMinutesBeforeStart>15</t:ReminderMinutesBeforeStart>
                  <t:Start>\(fmt.string(from: start))</t:Start>
                  <t:End>\(fmt.string(from: end))</t:End>
                  <t:LegacyFreeBusyStatus>Busy</t:LegacyFreeBusyStatus>
                  \(locationXML)
                  \(requiredXML)
                  \(optionalXML)
                </t:CalendarItem>
              </m:Items>
            </m:CreateItem>
          </soap:Body>
        </soap:Envelope>
        """
    }
}

// MARK: - GetCalendarEvent attendees parser

/// Tolerant extractor for attendees out of a `GetCalendarEvent` response. The exact wrapper shape
/// varies by Exchange build, so we recursively locate `RequiredAttendees`/`OptionalAttendees`
/// wherever they sit and accept the several shapes OWA uses for the attendee list.
enum OWACalendarEventAttendeesParser {
    static func attendees(fromJSONData data: Data) -> [EventAttendee] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var result: [EventAttendee] = []
        collect(in: json, into: &result)
        return result
    }

    private static func collect(in value: Any, into result: inout [EventAttendee]) {
        if let array = value as? [Any] {
            for element in array { collect(in: element, into: &result) }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        if let required = dict["RequiredAttendees"] {
            result.append(contentsOf: parseContainer(required, kind: .required))
        }
        if let optional = dict["OptionalAttendees"] {
            result.append(contentsOf: parseContainer(optional, kind: .optional))
        }
        for (key, nested) in dict where key != "RequiredAttendees" && key != "OptionalAttendees" {
            collect(in: nested, into: &result)
        }
    }

    /// Accepts `{ "Attendee": [...] }`, `{ "Attendee": {...} }`, `[ {...} ]`, or a single attendee dict.
    private static func parseContainer(_ value: Any, kind: EventAttendeeKind) -> [EventAttendee] {
        if let dict = value as? [String: Any], let inner = dict["Attendee"] {
            return parseList(inner, kind: kind)
        }
        return parseList(value, kind: kind)
    }

    private static func parseList(_ value: Any, kind: EventAttendeeKind) -> [EventAttendee] {
        if let array = value as? [Any] {
            return array.compactMap { parseAttendee($0, kind: kind) }
        }
        if let single = parseAttendee(value, kind: kind) {
            return [single]
        }
        return []
    }

    private static func parseAttendee(_ value: Any, kind: EventAttendeeKind) -> EventAttendee? {
        guard let dict = value as? [String: Any] else { return nil }
        let mailbox = dict["Mailbox"] as? [String: Any]
        let name = (mailbox?["Name"] as? String ?? dict["Name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawEmail = (mailbox?["EmailAddress"] as? String ?? dict["EmailAddress"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (rawEmail?.isEmpty == false) ? rawEmail : nil
        let displayName = name.isEmpty ? (email ?? "") : name
        guard !displayName.isEmpty else { return nil }
        return EventAttendee(
            name: displayName,
            email: email,
            kind: kind,
            response: mapResponse(dict["ResponseType"] as? String)
        )
    }

    private static func mapResponse(_ raw: String?) -> MeetingResponseType {
        switch raw {
        case "Accept":    return .accepted
        case "Tentative": return .tentative
        case "Decline":   return .declined
        case "Organizer": return .organizer
        default:          return .notResponded
        }
    }
}

// MARK: - GetCalendarEvent body parser

/// Extracts the **full** meeting body from a `GetCalendarEvent` response.
///
/// `GetCalendarView` (the sync request) only ever returns `Preview`, which Exchange cuts at
/// exactly 255 characters — that cut is what users saw as a truncated agenda. The peek request
/// already used for attendees returns the complete body, so the description is recovered from
/// the very same response without an extra round trip.
///
/// Like the attendees parser this walks the payload instead of decoding a fixed shape: the
/// wrapper differs between Exchange builds, and the response envelope itself has a `Body` key
/// (the service response) that must not be mistaken for the item body — only dictionaries
/// carrying a `Value` string qualify.
enum OWACalendarEventBodyParser {

    struct ParsedBody: Equatable {
        let value: String
        let isHTML: Bool
    }

    /// Body fields in the order the provider prefers them: plain text first, HTML last.
    private static let fieldPriority = ["TextBody", "UniqueBody", "Body", "NormalizedBody"]

    /// Returns the body as plain text plus the original markup (the detail panel rebuilds real
    /// tables from it), or `nil` when the response carries no body at all.
    static func body(fromJSONData data: Data) -> (text: String, html: String?)? {
        guard let parsed = parse(fromJSONData: data) else { return nil }
        let isMarkup = parsed.isHTML || MeetingBodyHTMLConverter.looksLikeHTML(parsed.value)
        let text = isMarkup
            ? MeetingBodyHTMLConverter.plainText(from: parsed.value)
            : parsed.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return (text, isMarkup ? parsed.value : nil)
    }

    static func parse(fromJSONData data: Data) -> ParsedBody? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var found: [String: ParsedBody] = [:]
        collect(in: json, into: &found)
        for field in fieldPriority {
            if let body = found[field] { return body }
        }
        return nil
    }

    private static func collect(in value: Any, into found: inout [String: ParsedBody]) {
        if let array = value as? [Any] {
            for element in array { collect(in: element, into: &found) }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        for field in fieldPriority {
            guard found[field] == nil,
                  let candidate = dict[field] as? [String: Any],
                  let raw = candidate["Value"] as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let isHTML = (candidate["BodyType"] as? String)?.caseInsensitiveCompare("HTML") == .orderedSame
            found[field] = ParsedBody(value: raw, isHTML: isHTML)
        }

        for nested in dict.values { collect(in: nested, into: &found) }
    }
}

// MARK: - CalendarFolders parser

enum OWACalendarFoldersParser {
    static func defaultCalendarFolderIdentifier(from data: Data) -> OWAFolderIdentifier? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let candidates = folderCandidates(in: json)

        return candidates.first { $0.isDefaultCalendar }?.identifier
            ?? candidates.first { $0.looksLikePrimaryCalendar }?.identifier
            ?? candidates.first?.identifier
    }

    private struct Candidate {
        let identifier: OWAFolderIdentifier
        let displayName: String?
        let distinguishedFolderID: String?
        let isDefaultFolder: Bool
        let isDefaultCalendar: Bool

        var looksLikePrimaryCalendar: Bool {
            let normalizedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return distinguishedFolderID == "calendar" || normalizedName == "calendar" || isDefaultFolder
        }
    }

    private static func folderCandidates(in value: Any) -> [Candidate] {
        if let dictionary = value as? [String: Any] {
            var candidates: [Candidate] = []

            if let folderID = dictionary["FolderId"] as? [String: Any],
               let id = folderID["Id"] as? String,
               !id.isEmpty {
                candidates.append(
                    Candidate(
                        identifier: OWAFolderIdentifier(id: id, changeKey: folderID["ChangeKey"] as? String),
                        displayName: dictionary["DisplayName"] as? String,
                        distinguishedFolderID: dictionary["DistinguishedFolderId"] as? String,
                        isDefaultFolder: dictionary["IsDefaultFolder"] as? Bool ?? false,
                        isDefaultCalendar: dictionary["IsDefaultCalendar"] as? Bool ?? false
                    )
                )
            }

            for nested in dictionary.values {
                candidates.append(contentsOf: folderCandidates(in: nested))
            }
            return candidates
        }

        if let array = value as? [Any] {
            return array.flatMap { folderCandidates(in: $0) }
        }

        return []
    }
}

extension OWACreateCalendarEventPayload {
    static func reply(_ id: String, _ key: String, _ action: MeetingResponseAction, _ proposal: DateInterval? = nil) throws -> String {
        guard !id.isEmpty, !key.isEmpty else { throw OWAError.invalidResponse }
        let name = switch action {
        case .accept: "AcceptItem"
        case .tentative: "TentativelyAcceptItem"
        case .decline: "DeclineItem"
        }
        var dates = ""
        if let proposal {
            guard action != .accept, proposal.duration > 0 else { throw OWAError.invalidResponse }
            let f = ewsDateFormatter()
            dates = "<t:ProposedStart>\(f.string(from: proposal.start))</t:ProposedStart><t:ProposedEnd>\(f.string(from: proposal.end))</t:ProposedEnd>"
        }
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"
          xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types"
          xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header><t:RequestServerVersion Version="Exchange2013_SP1"/></soap:Header>
          <soap:Body><m:CreateItem MessageDisposition="SendAndSaveCopy"><m:Items>
            <t:\(name)><t:ReferenceItemId Id="\(escapeXML(id))" ChangeKey="\(escapeXML(key))"/>\(dates)</t:\(name)>
          </m:Items></m:CreateItem></soap:Body>
        </soap:Envelope>
        """
    }

    // MARK: - OWA REST (service.svc) write payloads

    /// `service.svc?action=CreateItem` body that answers a meeting invitation.
    ///
    /// Use the same OWA session for calendar reads and writes.
    ///
    /// `ReferenceItemId` carries the identifier of the single calendar occurrence, so an answer
    /// applies to that occurrence only and never to the whole series.
    static func replyJSON(
        itemId: String,
        changeKey: String?,
        action: MeetingResponseAction,
        proposal: DateInterval? = nil,
        timezoneID: String
    ) -> [String: Any] {
        let type: String = switch action {
        case .accept: "AcceptItem:#Exchange"
        case .tentative: "TentativelyAcceptItem:#Exchange"
        case .decline: "DeclineItem:#Exchange"
        }
        var item: [String: Any] = [
            "__type": type,
            // Only the id is sent. Exchange rewrites an item when it is answered, so the
            // `ChangeKey` cached from the calendar list is stale right after the first reply
            // and the server rejects the second one with `ErrorStaleObject`. A reference item
            // without a key means "current version", which is what a person pressing a button
            // expects. The id identifies the single occurrence, never the series master.
            "ReferenceItemId": [
                "__type": "ItemId:#Exchange",
                "Id": itemId,
            ] as [String: Any],
        ]
        if let proposal, proposal.duration > 0 {
            let fmt = owaWriteDateFormatter()
            item["ProposedStart"] = fmt.string(from: proposal.start)
            item["ProposedEnd"] = fmt.string(from: proposal.end)
        }
        return [
            "__type": "CreateItemJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID),
            "Body": [
                "__type": "CreateItemRequest:#Exchange",
                "MessageDisposition": "SendAndSaveCopy",
                "Items": [item],
            ] as [String: Any],
        ]
    }

    /// `service.svc?action=CreateCalendarEvent` body: create an appointment, optionally with
    /// invitations. Mirrors the documented OWA request shape (CalendarItem + SavedItemFolderId).
    static func createEventJSON(
        title: String,
        agenda: String,
        location: String,
        start: Date,
        end: Date,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee],
        folderIdentifier: OWAFolderIdentifier?,
        timezoneID: String
    ) -> [String: Any] {
        let fmt = owaWriteDateFormatter()

        func attendeeJSON(_ list: [ResolvedAttendee]) -> [[String: Any]] {
            list.map { a in
                [
                    "__type": "AttendeeType:#Exchange",
                    "Mailbox": [
                        "__type": "EmailAddress:#Exchange",
                        "Name": a.displayName.isEmpty ? a.email : a.displayName,
                        "EmailAddress": a.email,
                        "RoutingType": "SMTP",
                        "MailboxType": "Mailbox",
                    ] as [String: Any],
                ]
            }
        }

        var item: [String: Any] = [
            "__type": "CalendarItem:#Exchange",
            "Subject": title,
            "Start": fmt.string(from: start),
            "End": fmt.string(from: end),
            "IsAllDayEvent": false,
            "FreeBusyType": "Busy",
            // The documented create shape always carries this counter, even when zero.
            "unfoldedIndex": 0,
        ]

        let trimmedAgenda = agenda.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAgenda.isEmpty {
            item["Body"] = [
                "__type": "BodyContentType:#Exchange",
                "BodyType": "HTML",
                "Value": calendarBodyHTML(plainAgenda: agenda),
            ]
        }

        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLocation.isEmpty {
            item["Location"] = [
                "__type": "EnhancedLocation:#Exchange",
                "DisplayName": trimmedLocation,
            ]
        }

        // Empty attendee arrays are rejected by the schema, so they are omitted entirely —
        // that turns the request into a personal appointment without invitations.
        if !requiredAttendees.isEmpty { item["RequiredAttendees"] = attendeeJSON(requiredAttendees) }
        if !optionalAttendees.isEmpty { item["OptionalAttendees"] = attendeeJSON(optionalAttendees) }

        // The documented create shape names the calendar folder directly. A resolved folder id
        // from `GetCalendarFolders` made Exchange answer `ErrorInternalServerError`, so creation
        // targets the default calendar by its distinguished name.
        let folder: [String: Any] = [
            "__type": "TargetFolderId:#Exchange",
            "BaseFolderId": [
                "__type": "DistinguishedFolderId:#Exchange",
                "Id": "calendar",
            ] as [String: Any],
        ]

        return [
            "__type": "CreateItemJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID),
            "Body": [
                "__type": "CreateItemRequest:#Exchange",
                "SavedItemFolderId": folder,
                // Without this the server does not save the item at all. The same value is used
                // for an appointment without attendees.
                "SendMeetingInvitations": "SendToAllAndSaveCopy",
                "Items": [item],
            ] as [String: Any],
        ]
    }
}

/// Reads the outcome of an OWA JSON write. A login page or a truncated body is not a receipt.
enum OWAServiceWriteResult {
    struct Outcome {
        let codes: [String]
        let created: (id: String, changeKey: String?)?
        var failureCode: String? { codes.first { $0.hasPrefix("Error") } }
        var sawReceipt: Bool { failureCode == nil && (codes == ["NoError"] || created != nil) }
    }

    static func inspect(_ data: Data) -> Outcome {
        let invalid = Outcome(codes: [], created: nil)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["Body"] as? [String: Any] else { return invalid }
        let row: [String: Any]
        if let messages = body["ResponseMessages"] {
            guard let values = (messages as? [String: Any])?["Items"] as? [[String: Any]],
                  values.count == 1 else { return invalid }
            row = values[0]
        } else { row = body }
        for part in [root, body, row] {
            if let code = part["ResponseCode"] as? String,
               code.range(of: "^Error[A-Za-z0-9]{1,78}$", options: .regularExpression) != nil {
                return Outcome(codes: [code], created: nil)
            }
            if part["FaultMessage"] != nil ||
                (part["ResponseClass"] != nil && part["ResponseClass"] as? String != "Success") ||
                (part["ResponseCode"] != nil && part["ResponseCode"] as? String != "NoError") { return invalid }
        }
        let codes = row["ResponseCode"] as? String == "NoError" ? ["NoError"] : []
        if let items = row["Items"] as? [[String: Any]], items.count == 1,
           let item = items[0]["ItemId"] as? [String: Any],
           let id = item["Id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Outcome(codes: codes, created: (id, item["ChangeKey"] as? String))
        }
        return Outcome(codes: codes, created: nil)
    }
}

/// Read the entire single-item SOAP response. A login page or a truncated response is not a receipt.
final class EWSCreateResult: NSObject, XMLParserDelegate {
    private var success = false
    private var messages = 0
    private var codes = 0
    private var collecting = false
    private var code = ""
    private var path: [String] = []
    private let expected = ["Envelope", "Body", "CreateItemResponse", "ResponseMessages", "CreateItemResponseMessage"]
    private let ns = "http://schemas.microsoft.com/exchange/services/2006/messages"

    static func check(_ data: Data, status: Int) throws {
        guard status == 200 || status == 500 else { throw OWAError.httpError(status, "EWS CreateItem") }
        let result = EWSCreateResult()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = result
        guard parser.parse(), result.messages == 1, result.codes == 1 else { throw OWAError.invalidResponse }
        let name = result.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == 200, result.success, name == "NoError" else {
            guard name.hasPrefix("Error"), name.count < 90, name.allSatisfy({ $0.isLetter || $0.isNumber }) else {
                throw OWAError.invalidResponse
            }
            throw OWAError.ewsError(name)
        }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        path.append(name)
        if path == expected && namespaceURI == ns {
            messages += 1
            success = attributes["ResponseClass"] == "Success"
        }
        if path == expected + ["ResponseCode"] && namespaceURI == ns {
            codes += 1
            collecting = true
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting { code += string }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        collecting = false
        if !path.isEmpty { path.removeLast() }
    }
}
