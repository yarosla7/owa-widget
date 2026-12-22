import Foundation

/// Only explicitly read-only service operations are eligible for transient retries.
enum OWAServicePolicy {
    static let reads: Set<String> = ["GetCalendarFolders", "GetCalendarView", "GetCalendarEvent",
                                      "FindPeople", "GetUserAvailabilityInternal", "GetOwaUserConfiguration"]
    /// Only failures establishing a connection allow another explicit attempt.
    /// A timeout or lost connection may follow a committed write.
    static func unreachable(_ error: Error) -> Bool {
        guard let url = error as? URLError else { return false }
        switch url.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet: return true
        default: return false
        }
    }

    struct Failure {
        let kind: String
        let wait: TimeInterval
        let retryable: Bool
    }

    static func classify(status: Int, data: Data, retryAfter: String?, now: Date = Date()) -> Failure? {
        guard status >= 400 || data.range(of: Data("ErrorServerBusy".utf8)) != nil else { return nil }
        var wait: TimeInterval = 0
        if let header = retryAfter?.trimmingCharacters(in: .whitespaces) {
            if let seconds = Int(header), seconds > 0 { wait = Double(seconds) }
            else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                if let date = formatter.date(from: header) { wait = max(0, date.timeIntervalSince(now)) }
            }
        }
        let prefix = String(decoding: data.prefix(2048), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var code: String?
        func visit(_ value: Any, _ depth: Int) {
            guard depth < 16 else { return }
            if let fields = value as? [String: Any] {
                if let error = fields["ResponseCode"] as? String, error.hasPrefix("Error") { code = error }
                let raw = fields["BackOffMilliseconds"] ?? fields["BackOff"] ??
                    (fields["Name"] as? String == "BackOffMilliseconds" ? fields["Value"] : nil)
                if let raw, let ms = Int(String(describing: raw)), ms > 0 { wait = max(wait, Double(ms)/1000) }
                for child in fields.values { visit(child, depth + 1) }
            } else if let list = value as? [Any] {
                for child in list.prefix(64) { visit(child, depth + 1) }
            }
        }
        if let json = try? JSONSerialization.jsonObject(with: data) { visit(json, 0) }
        let schema = prefix.localizedCaseInsensitiveContains("OwaSerializationException") ||
            prefix.localizedCaseInsensitiveContains("cannot deserialize") || code == "ErrorInternalServerError"
        if schema { return Failure(kind: "schema", wait: 0, retryable: false) }
        let busy = code == "ErrorServerBusy" || status == 429 || status == 503
        let infra = [502, 504].contains(status) || (status == 500 && (prefix.isEmpty || prefix.hasPrefix("<")))
        guard busy || infra else { return nil }
        return Failure(kind: busy ? "throttled" : "infra", wait: wait,
                       retryable: code == nil || code == "ErrorServerBusy")
    }
}
