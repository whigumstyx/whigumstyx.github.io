import Foundation

/// Parses iCalendar / vCalendar invites (`.ics`, `.ical`, `.vcs`, `text/calendar`) into DagoDesk events.
enum CalendarICSImporter {
    struct Draft: Equatable {
        var title: String
        var notes: String
        var start: Date
        var end: Date
        var allDay: Bool
        var location: String
        var repeatRule: String
        var reminder: String
        var isPrivate: Bool
        var attendees: [String]
    }

    enum ImportError: LocalizedError {
        case empty
        case unreadable
        case noEvents

        var errorDescription: String? {
            switch self {
            case .empty: return "The calendar file is empty."
            case .unreadable: return "Couldn’t read that calendar file."
            case .noEvents: return "No events found in that calendar file."
            }
        }
    }

    /// True when a mail attachment looks like a calendar invite.
    static func isCalendarAttachment(_ attachment: MailAttachment) -> Bool {
        isCalendarPayload(filename: attachment.filename, mimeType: attachment.mimeType)
    }

    static func isCalendarPayload(filename: String, mimeType: String) -> Bool {
        let mime = mimeType.lowercased()
        let name = filename.lowercased()
        if mime.contains("text/calendar")
            || mime.contains("application/ics")
            || mime.contains("application/calendar")
            || mime.contains("text/x-vcalendar") {
            return true
        }
        return name.hasSuffix(".ics")
            || name.hasSuffix(".ical")
            || name.hasSuffix(".ifb")
            || name.hasSuffix(".vcs")
    }

    static func drafts(from attachment: MailAttachment) throws -> [Draft] {
        guard let data = attachment.data, !data.isEmpty else { throw ImportError.empty }
        return try drafts(from: data)
    }

    static func drafts(from data: Data) throws -> [Draft] {
        guard !data.isEmpty else { throw ImportError.empty }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ImportError.unreadable
        }
        return try drafts(from: text)
    }

    static func drafts(from text: String) throws -> [Draft] {
        let lines = unfoldedLines(in: text)
        guard !lines.isEmpty else { throw ImportError.empty }

        var drafts: [Draft] = []
        var inEvent = false
        var fields: [String: String] = [:]
        var attendees: [String] = []
        var alarmTriggers: [String] = []
        var inAlarm = false

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" {
                inEvent = true
                inAlarm = false
                fields = [:]
                attendees = []
                alarmTriggers = []
                continue
            }
            if upper == "END:VEVENT" {
                if inEvent, let draft = draft(from: fields, attendees: attendees, alarmTriggers: alarmTriggers) {
                    drafts.append(draft)
                }
                inEvent = false
                fields = [:]
                attendees = []
                alarmTriggers = []
                continue
            }
            guard inEvent else { continue }
            if upper == "BEGIN:VALARM" { inAlarm = true; continue }
            if upper == "END:VALARM" { inAlarm = false; continue }

            let parsed = splitProperty(line)
            // An alarm's own description is not the event's notes.
            if inAlarm, parsed.name != "TRIGGER" { continue }
            switch parsed.name {
            case "SUMMARY":
                fields["SUMMARY"] = unescape(parsed.value)
            case "DESCRIPTION":
                fields["DESCRIPTION"] = unescape(parsed.value)
            case "LOCATION":
                fields["LOCATION"] = unescape(parsed.value)
            case "DTSTART":
                fields["DTSTART"] = parsed.value
                fields["DTSTART_PARAMS"] = parsed.params
            case "DTEND":
                fields["DTEND"] = parsed.value
                fields["DTEND_PARAMS"] = parsed.params
            case "DURATION":
                fields["DURATION"] = parsed.value
            case "RRULE":
                fields["RRULE"] = parsed.value
            case "CLASS":
                fields["CLASS"] = parsed.value
            case "ATTENDEE", "ORGANIZER":
                if let email = attendeeEmail(from: parsed.value) {
                    attendees.append(email)
                }
            case "TRIGGER":
                alarmTriggers.append(parsed.value)
            default:
                break
            }
        }

        guard !drafts.isEmpty else { throw ImportError.noEvents }
        return drafts
    }

    // MARK: - Mapping

    private static func draft(
        from fields: [String: String],
        attendees: [String],
        alarmTriggers: [String]
    ) -> Draft? {
        guard let startRaw = fields["DTSTART"],
              let start = parseDate(startRaw, params: fields["DTSTART_PARAMS"] ?? "") else {
            return nil
        }

        let startAllDay = isAllDay(params: fields["DTSTART_PARAMS"] ?? "", value: startRaw)
        let end: Date
        let allDay: Bool
        if let endRaw = fields["DTEND"],
           let parsedEnd = parseDate(endRaw, params: fields["DTEND_PARAMS"] ?? "") {
            let endAllDay = isAllDay(params: fields["DTEND_PARAMS"] ?? "", value: endRaw)
            allDay = startAllDay || endAllDay
            // All-day DTEND is exclusive in RFC 5545 — show the last inclusive day.
            if allDay, parsedEnd > start {
                end = Calendar.current.date(byAdding: .day, value: -1, to: parsedEnd) ?? parsedEnd
            } else {
                end = max(parsedEnd, start)
            }
        } else if let duration = fields["DURATION"], let seconds = parseDurationSeconds(duration) {
            allDay = startAllDay
            end = start.addingTimeInterval(TimeInterval(max(seconds, 0)))
        } else {
            allDay = startAllDay
            end = allDay
                ? (Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(3600))
                : start.addingTimeInterval(3600)
        }

        let title = fields["SUMMARY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = fields["DESCRIPTION"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let location = fields["LOCATION"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let privacy = (fields["CLASS"] ?? "").uppercased() == "PRIVATE"
            || (fields["CLASS"] ?? "").uppercased() == "CONFIDENTIAL"

        return Draft(
            title: (title?.isEmpty == false) ? title! : "Imported Event",
            notes: notes.replacingOccurrences(of: "\\n", with: "\n"),
            start: start,
            end: max(end, start),
            allDay: allDay,
            location: location,
            repeatRule: mapRepeatRule(fields["RRULE"]),
            reminder: mapReminder(alarmTriggers),
            isPrivate: privacy,
            attendees: uniqueEmails(attendees)
        )
    }

    private static func mapRepeatRule(_ rrule: String?) -> String {
        guard let rrule, !rrule.isEmpty else { return "Does not repeat" }
        let parts = Dictionary(
            rrule
                .split(separator: ";")
                .compactMap { piece -> (String, String)? in
                    let bits = piece.split(separator: "=", maxSplits: 1).map(String.init)
                    guard bits.count == 2 else { return nil }
                    return (bits[0].uppercased(), bits[1].uppercased())
                },
            uniquingKeysWith: { first, _ in first }
        )
        let freq = parts["FREQ"] ?? ""
        let interval = Int(parts["INTERVAL"] ?? "1") ?? 1
        let byDay = parts["BYDAY"] ?? ""

        switch freq {
        case "DAILY":
            return interval == 1 ? "Daily" : "Does not repeat"
        case "WEEKLY":
            if interval == 2 { return "Biweekly" }
            let weekdays = Set(byDay.split(separator: ",").map(String.init))
            if weekdays == Set(["MO", "TU", "WE", "TH", "FR"]) {
                return "Every weekday"
            }
            return "Weekly"
        case "MONTHLY":
            return "Monthly"
        case "YEARLY":
            return "Yearly"
        default:
            return "Does not repeat"
        }
    }

    private static func mapReminder(_ triggers: [String]) -> String {
        guard let first = triggers.first else { return "No reminder" }
        let seconds = abs(parseDurationSeconds(first) ?? 0)
        switch seconds {
        case 0: return "0 minutes before"
        case 300: return "5 minutes before"
        case 900: return "15 minutes before"
        case 1_800: return "30 minutes before"
        case 3_600: return "1 hour before"
        case 7_200: return "2 hours before"
        case 86_400: return "1 day before"
        case 172_800: return "2 days before"
        case 604_800: return "1 week before"
        default:
            if seconds < 60 { return "0 minutes before" }
            if seconds < 3_600 {
                let minutes = seconds / 60
                if minutes <= 5 { return "5 minutes before" }
                if minutes <= 15 { return "15 minutes before" }
                if minutes <= 30 { return "30 minutes before" }
                return "1 hour before"
            }
            if seconds < 86_400 { return seconds <= 7_200 ? "2 hours before" : "1 day before" }
            if seconds < 604_800 { return seconds <= 172_800 ? "2 days before" : "1 week before" }
            return "1 week before"
        }
    }

    // MARK: - iCalendar parsing helpers

    private static func unfoldedLines(in text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result: [String] = []
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix(" ") || line.hasPrefix("\t"), let last = result.popLast() {
                result.append(last + String(line.dropFirst()))
            } else {
                result.append(line)
            }
        }
        return result.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func splitProperty(_ line: String) -> (name: String, params: String, value: String) {
        guard let colon = line.firstIndex(of: ":") else {
            return (line.uppercased(), "", "")
        }
        let left = String(line[..<colon])
        let value = String(line[line.index(after: colon)...])
        let pieces = left.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(pieces[0]).uppercased()
        let params = pieces.count > 1 ? String(pieces[1]) : ""
        return (name, params, value)
    }

    private static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\\\", with: "\\")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
    }

    private static func isAllDay(params: String, value: String) -> Bool {
        if params.uppercased().split(separator: ";").contains("VALUE=DATE") { return true }
        // DATE values are 8 digits with no time component.
        let digits = value.filter(\.isNumber)
        return digits.count == 8 && !value.contains("T")
    }

    private static func parseDate(_ value: String, params: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAllDay(params: params, value: trimmed) {
            let digits = String(trimmed.filter(\.isNumber).prefix(8))
            guard digits.count == 8 else { return nil }
            var components = DateComponents()
            components.year = Int(digits.prefix(4))
            components.month = Int(digits.dropFirst(4).prefix(2))
            components.day = Int(digits.suffix(2))
            return Calendar.current.date(from: components)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if trimmed.hasSuffix("Z") {
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            if let date = formatter.date(from: trimmed) { return date }
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
            return formatter.date(from: String(trimmed.dropLast()))
        }

        if let tzid = paramValue(params, named: "TZID"),
           let zone = TimeZone(identifier: tzid) {
            formatter.timeZone = zone
        } else {
            formatter.timeZone = .current
        }
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        if let date = formatter.date(from: trimmed) { return date }
        formatter.dateFormat = "yyyyMMdd'T'HHmm"
        return formatter.date(from: trimmed)
    }

    private static func paramValue(_ params: String, named name: String) -> String? {
        for piece in params.split(separator: ";") {
            let bits = piece.split(separator: "=", maxSplits: 1).map(String.init)
            guard bits.count == 2, bits[0].uppercased() == name.uppercased() else { continue }
            return bits[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }

    /// Parses ISO-8601 durations like `-PT15M`, `P1D`, `PT1H30M`.
    private static func parseDurationSeconds(_ raw: String) -> Int? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var sign = 1
        if text.hasPrefix("-") {
            sign = -1
            text = String(text.dropFirst())
        } else if text.hasPrefix("+") {
            text = String(text.dropFirst())
        }
        guard text.hasPrefix("P") else { return nil }
        text = String(text.dropFirst())

        var total = 0
        var number = ""
        var inTime = false

        func flush(_ unit: Character) {
            guard let value = Int(number) else {
                number = ""
                return
            }
            number = ""
            switch unit {
            case "W": total += value * 7 * 24 * 3600
            case "D": total += value * 24 * 3600
            case "H": total += value * 3600
            case "M": total += value * (inTime ? 60 : 30 * 24 * 3600)
            case "S": total += value
            default: break
            }
        }

        for ch in text {
            if ch == "T" {
                inTime = true
                continue
            }
            if ch.isNumber {
                number.append(ch)
            } else {
                flush(ch)
            }
        }
        return sign * total
    }

    private static func attendeeEmail(from value: String) -> String? {
        var raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mailto = raw.range(of: "mailto:", options: .caseInsensitive) {
            raw = String(raw[mailto.upperBound...])
        }
        raw = raw.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        guard raw.contains("@") else { return nil }
        return raw
    }

    private static func uniqueEmails(_ emails: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for email in emails {
            let key = email.lowercased()
            if seen.insert(key).inserted {
                result.append(email)
            }
        }
        return result
    }
}
