import Foundation

/// A calendar event found in a Messages conversation, ready to leave as an `.ics` file.
struct MessageCalendarEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    /// For all-day events this is the last day of the event.
    var end: Date
    var allDay: Bool
    var location: String
    var eventCount: Int
    /// A valid iCalendar 2.0 document.
    var ics: Data

    var fileName: String { MessagesCalendarEvents.fileName(for: title) }
}

/// Finds calendar events in Messages attachments, app and link payloads, and message text.
enum MessagesCalendarEvents {
    struct Details {
        var title: String
        var start: Date
        var end: Date?
        var allDay = false
        var location = ""
        var notes = ""
        var link: String?
        var repeatRule: String?
        var attendees: [String] = []
        var isPrivate = false
        var reminderSeconds: Int?
    }

    static let extensions: Set<String> = ["ics", "ical", "ifb", "vcs", "icalendar"]
    private static let maxFileSize = 5 * 1024 * 1024

    static func isCalendarAttachment(filename: String, name: String, mime: String, uti: String) -> Bool {
        if CalendarICSImporter.isCalendarPayload(filename: filename, mimeType: mime)
            || CalendarICSImporter.isCalendarPayload(filename: name, mimeType: mime) {
            return true
        }
        for path in [filename, name] where extensions.contains((path as NSString).pathExtension.lowercased()) {
            return true
        }
        let type = uti.lowercased()
        return type.hasPrefix("com.apple.ical")
            || type == "public.calendar-event"
            || type.contains("vcalendar")
            || type.contains("icalendar")
    }

    static func isCalendarFile(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// Reads an attachment that is, or may hold, a calendar event.
    static func event(at url: URL, name: String, declared: Bool) -> MessageCalendarEvent? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maxFileSize else { return nil }
        if !declared {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let head = (try? handle.read(upToCount: 512)) ?? Data()
            let text = decode(head).uppercased()
            guard text.contains("BEGIN:VCALENDAR") || text.contains("BEGIN:VEVENT") else { return nil }
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let stem = (name as NSString).deletingPathExtension
        let stamp = attributes?[.modificationDate] as? Date ?? Date(timeIntervalSinceReferenceDate: 0)
        return event(fromCalendar: data, id: url.path, fallbackTitle: stem, stamp: stamp)
    }

    /// Builds an event from iCalendar or vCalendar text.
    static func event(fromCalendar data: Data, id: String, fallbackTitle: String, stamp: Date) -> MessageCalendarEvent? {
        let raw = decode(data)
        guard let body = calendarBlock(in: raw) else { return nil }
        let lines = unfold(body)
        let upperLines = lines.map { $0.uppercased() }
        let isLegacy = upperLines.contains("VERSION:1.0")
            || upperLines.contains { $0.contains("QUOTED-PRINTABLE") }
        let normalized = isLegacy ? modernizeLegacy(lines) : lines
        let wrapped = withAllDayEnds(wrap(normalized))
        guard let drafts = try? CalendarICSImporter.drafts(from: wrapped.joined(separator: "\r\n")),
              let first = drafts.first else { return nil }

        let title = first.title == "Imported Event" && !fallbackTitle.isEmpty ? fallbackTitle : first.title
        let ics: Data
        if isLegacy {
            let details = drafts.map { draft -> Details in
                Details(
                    title: draft.title == "Imported Event" ? title : draft.title,
                    start: draft.start,
                    end: draft.end,
                    allDay: draft.allDay,
                    location: draft.location,
                    notes: draft.notes,
                    repeatRule: rrule(for: draft.repeatRule),
                    attendees: draft.attendees,
                    isPrivate: draft.isPrivate,
                    reminderSeconds: reminderSeconds(draft.reminder)
                )
            }
            ics = document(details, seed: id, stamp: stamp)
        } else {
            ics = Data(complete(wrapped, seed: id, stamp: stamp).utf8)
        }
        return MessageCalendarEvent(
            id: id,
            title: title,
            start: first.start,
            end: first.end,
            allDay: first.allDay,
            location: first.location,
            eventCount: drafts.count,
            ics: ics
        )
    }

    /// Gives an all-day event without an end the one-day length iCalendar implies.
    private static func withAllDayEnds(_ lines: [String]) -> [String] {
        var out: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            out.append(line)
            index += 1
            guard line.uppercased() == "BEGIN:VEVENT" else { continue }
            let body = Array(lines[index...].prefix { $0.uppercased() != "END:VEVENT" })
            let names = Set(body.map { propertyName($0) })
            guard !names.contains("DTEND"), !names.contains("DURATION"),
                  let startLine = body.first(where: { propertyName($0) == "DTSTART" }),
                  let colon = startLine.firstIndex(of: ":") else { continue }
            let value = String(startLine[startLine.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard value.count == 8, let (day, _) = parseStamp(value, zone: .current),
                  let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { continue }
            out.append("DTEND;VALUE=DATE:" + dayStamp(next))
        }
        return out
    }

    // MARK: - Messages without a calendar attachment

    struct MessageResult {
        var events: [MessageCalendarEvent] = []
        /// True when the message text is only the raw calendar data or link the card replaces.
        var replacesText = false
    }

    static func events(inText text: String, payload: Data?, bundleID: String, messageID: Int64, date: Date) -> MessageResult {
        let id = "message-\(messageID)"
        let stamp = date == .distantPast ? Date(timeIntervalSinceReferenceDate: 0) : date

        if text.range(of: "BEGIN:V", options: .caseInsensitive) != nil,
           let block = calendarBlock(in: text),
           let found = event(fromCalendar: Data(block.utf8), id: id, fallbackTitle: "", stamp: stamp) {
            let rest = text.replacingOccurrences(of: block, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return MessageResult(events: [found], replacesText: rest.isEmpty)
        }

        if let payload, !payload.isEmpty {
            let preview = MessagesBalloonPayload(data: payload, bundleID: bundleID)
            if let embedded = preview.embeddedCalendar,
               let found = event(fromCalendar: embedded, id: id, fallbackTitle: preview.title ?? "", stamp: stamp) {
                return MessageResult(events: [found], replacesText: isBareLink(text))
            }
            if let details = previewDetails(preview, text: text, reference: stamp) {
                return MessageResult(events: [generated(details, id: id, stamp: stamp)], replacesText: isBareLink(text))
            }
        }

        guard !text.isEmpty, text.count <= 4000 else { return MessageResult() }

        for link in links(in: text) where isEventLink(link) {
            if let details = linkDetails(link) {
                return MessageResult(events: [generated(details, id: id, stamp: stamp)], replacesText: isBareLink(text))
            }
            if let details = inviteLinkDetails(link, title: nil, summary: nil, text: text, reference: stamp) {
                return MessageResult(events: [generated(details, id: id, stamp: stamp)])
            }
        }

        if let details = textDetails(text, reference: stamp) {
            return MessageResult(events: [generated(details, id: id, stamp: stamp)])
        }
        return MessageResult()
    }

    private static func generated(_ details: Details, id: String, stamp: Date) -> MessageCalendarEvent {
        let start = details.allDay ? Calendar.current.startOfDay(for: details.start) : details.start
        let fallbackEnd = details.allDay ? start : start.addingTimeInterval(3600)
        var end = max(details.end ?? fallbackEnd, start)
        if details.allDay { end = Calendar.current.startOfDay(for: end) }
        var fixed = details
        fixed.start = start
        fixed.end = end
        fixed.title = cleanTitle(details.title)
        return MessageCalendarEvent(
            id: id,
            title: fixed.title,
            start: start,
            end: end,
            allDay: details.allDay,
            location: details.location,
            eventCount: 1,
            ics: document([fixed], seed: id, stamp: stamp)
        )
    }

    private static func cleanTitle(_ raw: String) -> String {
        let flat = raw.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–—·|,")))
        return flat.isEmpty ? "Calendar Event" : String(flat.prefix(120))
    }

    // MARK: - Links

    private static let eventHosts = [
        "calendar.google.com", "calendar.yahoo.com", "calendar.proton.me",
        "eventbrite.com", "eventbrite.co.uk", "evite.com", "partiful.com", "lu.ma", "luma.com",
        "paperlesspost.com", "meetup.com", "punchbowl.com", "greenvelope.com", "withjoy.com",
        "splashthat.com", "eventcreate.com", "addevent.com", "addcal.io", "calendly.com",
        "opentable.com", "resy.com", "ticketmaster.com", "dice.fm", "posh.vip"
    ]

    static func isEventLink(_ link: URL) -> Bool {
        let scheme = link.scheme?.lowercased() ?? ""
        if scheme == "webcal" || scheme == "webcals" || scheme == "calshow" { return true }
        guard scheme == "http" || scheme == "https", let host = link.host?.lowercased() else { return false }
        let path = link.path.lowercased()
        if extensions.contains(link.pathExtension.lowercased()) { return true }
        if host == "icloud.com" || host.hasSuffix(".icloud.com") {
            return path.hasPrefix("/invites/") || path.hasPrefix("/calendar") || path.contains("/event")
        }
        if host.hasSuffix("google.com") { return path.hasPrefix("/calendar") }
        if host.contains("outlook.") || host.hasSuffix("office.com") || host.hasSuffix("office365.com") {
            return path.contains("calendar")
        }
        if host.hasSuffix("facebook.com") { return path.hasPrefix("/events/") }
        if host.contains("eventbrite.") { return path.hasPrefix("/e/") }
        return eventHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func links(in text: String) -> [URL] {
        guard text.contains("://") else { return [] }
        var found: [URL] = []
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'()[]"))
        for piece in text.components(separatedBy: separators) where piece.contains("://") {
            let trimmed = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?"))
            if let url = URL(string: trimmed) { found.append(url) }
        }
        return found
    }

    private static func isBareLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: trimmed) else { return false }
        return isEventLink(url)
    }

    /// Event details carried in a link's own query, as Google, Outlook, and Yahoo add-to-calendar links do.
    static func linkDetails(_ link: URL) -> Details? {
        guard let components = URLComponents(url: link, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty else { return nil }
        var query: [String: String] = [:]
        for item in items {
            guard let value = item.value?.replacingOccurrences(of: "+", with: " "), !value.isEmpty else { continue }
            query[item.name.lowercased()] = value
        }
        func value(_ keys: [String]) -> String? { keys.lazy.compactMap { query[$0] }.first }

        let zone = value(["ctz", "timezone", "tz"]).flatMap { TimeZone(identifier: $0) } ?? .current
        var start: (Date, Bool)?
        var end: (Date, Bool)?
        if let dates = query["dates"] {
            let parts = dates.split(separator: "/").map(String.init)
            start = parts.first.flatMap { parseStamp($0, zone: zone) }
            if parts.count > 1 { end = parseStamp(parts[1], zone: zone) }
        } else if let raw = value(["startdt", "dtstart", "startdate", "start", "st", "starttime", "start_time", "starts_at"]) {
            start = parseStamp(raw, zone: zone)
            if let rawEnd = value(["enddt", "dtend", "enddate", "end", "et", "endtime", "end_time", "ends_at"]) {
                end = parseStamp(rawEnd, zone: zone)
            }
        }
        guard let start else { return nil }
        let title = value(["text", "subject", "title", "summary", "event", "eventtitle", "name"]) ?? ""
        let allDay = start.1 || ["true", "1"].contains(query["allday"]?.lowercased() ?? "")
        var finish = end?.0
        if allDay, let finishDate = finish, finishDate > start.0 {
            finish = Calendar.current.date(byAdding: .day, value: -1, to: finishDate)
        }
        return Details(
            title: title,
            start: start.0,
            end: finish,
            allDay: allDay,
            location: value(["location", "in_loc", "where", "venue"]) ?? "",
            notes: value(["details", "body", "desc", "description", "notes"]) ?? "",
            link: link.scheme?.hasPrefix("http") == true ? link.absoluteString : nil
        )
    }

    private static func parseStamp(_ raw: String, zone: TimeZone) -> (Date, Bool)? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let number = Double(text), text.count >= 9 {
            let seconds = number > 100_000_000_000 ? number / 1000 : number
            guard seconds > 600_000_000, seconds < 4_000_000_000 else { return nil }
            return (Date(timeIntervalSince1970: seconds), false)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        let utc = TimeZone(secondsFromGMT: 0)!
        let formats: [(String, Bool, Bool)] = [
            ("yyyyMMdd'T'HHmmss'Z'", false, true),
            ("yyyyMMdd'T'HHmm'Z'", false, true),
            ("yyyyMMdd'T'HHmmss", false, false),
            ("yyyyMMdd'T'HHmm", false, false),
            ("yyyyMMdd", true, false),
            ("yyyy-MM-dd'T'HH:mm:ssXXXXX", false, false),
            ("yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", false, false),
            ("yyyy-MM-dd'T'HH:mmXXXXX", false, false),
            ("yyyy-MM-dd'T'HH:mm:ss", false, false),
            ("yyyy-MM-dd'T'HH:mm", false, false),
            ("yyyy-MM-dd HH:mm", false, false),
            ("yyyy-MM-dd", true, false)
        ]
        let endsInZ = text.hasSuffix("Z")
        for (format, allDay, isUTC) in formats {
            // DateFormatter accepts the UTC patterns without their trailing Z.
            if isUTC, !endsInZ { continue }
            formatter.dateFormat = format
            formatter.timeZone = isUTC ? utc : (allDay ? .current : zone)
            if let date = formatter.date(from: text) { return (date, allDay) }
        }
        return nil
    }

    private static func inviteLinkDetails(_ link: URL, title: String?, summary: String?, text: String, reference: Date) -> Details? {
        let prose = text.replacingOccurrences(of: link.absoluteString, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = [summary, title, prose].compactMap { $0 }.filter { !$0.isEmpty }
        for candidate in candidates {
            guard let when = detectDate(in: candidate, reference: reference) else { continue }
            let heading = title.flatMap { $0.isEmpty ? nil : $0 }
                ?? firstLine(of: prose)
                ?? "Calendar Event"
            return Details(
                title: heading,
                start: when.start,
                end: when.end,
                allDay: when.allDay,
                notes: summary ?? "",
                link: link.absoluteString
            )
        }
        return nil
    }

    // MARK: - App and link previews

    private static func previewDetails(_ preview: MessagesBalloonPayload, text: String, reference: Date) -> Details? {
        let link = preview.link.flatMap { URL(string: $0) }
        let calendarApp = preview.isCalendarApp
        let eventLink = link.map(isEventLink) ?? false
        let invitation = preview.isAppMessage && preview.layoutText.contains { isInvitation($0) }
        guard calendarApp || eventLink || invitation else { return nil }

        if let raw = preview.link {
            let queryLink = raw.hasPrefix("?") ? URL(string: "dd://event" + raw) : link
            if let queryLink, var details = linkDetails(queryLink) {
                if details.title.isEmpty { details.title = preview.title ?? "Calendar Event" }
                return details
            }
        }

        if let start = preview.startDate {
            return Details(
                title: preview.title ?? "Calendar Event",
                start: start,
                end: preview.endDate,
                allDay: preview.allDay,
                location: preview.location ?? "",
                notes: preview.summary ?? "",
                link: link?.scheme?.hasPrefix("http") == true ? link?.absoluteString : nil
            )
        }

        if preview.isAppMessage {
            let layout = preview.layoutText
            for line in layout {
                guard let when = detectDate(in: line, reference: reference) else { continue }
                let heading = preview.appTitle ?? firstLine(of: line.replacingOccurrences(of: when.phrase, with: "")) ?? "Calendar Event"
                let notes = layout.filter { $0 != heading }.joined(separator: "\n")
                return Details(
                    title: heading,
                    start: when.start,
                    end: when.end,
                    allDay: when.allDay,
                    notes: notes,
                    link: link?.scheme?.hasPrefix("http") == true ? link?.absoluteString : nil
                )
            }
            return nil
        }

        guard let link else { return nil }
        return inviteLinkDetails(link, title: preview.title, summary: preview.summary, text: text, reference: reference)
    }

    private static func isInvitation(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return ["you're invited", "you are invited", "invited you", "invitation", "rsvp", "add to calendar", "calendar event"]
            .contains { lower.contains($0) }
    }

    // MARK: - Event previews written as text

    private static func textDetails(_ text: String, reference: Date) -> Details? {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let cues = ["scheduled:", "when:", "all day ·", "invitation:", "you're invited", "you are invited",
                    "invited you", "event:", "add to calendar", "calendar event", "rsvp"]
        let looksCopied = text.contains(" – ") && text.contains("\n")
        guard looksCopied || cues.contains(where: { lower.contains($0) }) else { return nil }

        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let head = lines.first else { return nil }

        func labeled(_ names: [String]) -> String? {
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if names.contains(key) {
                    let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return value }
                }
            }
            return nil
        }

        let location = labeled(["location", "where", "venue", "place"]) ?? ""
        let notes = labeled(["notes", "description", "details"]) ?? ""

        let structured = labeled(["scheduled"]) != nil
            || (labeled(["when"]) != nil && (!location.isEmpty || labeled(["event", "title", "what", "subject"]) != nil))
            || isInvitation(text) || labeled(["event"]) != nil
        if structured, let whenText = labeled(["scheduled", "when", "date", "date and time", "time"]) {
            var combined = whenText
            if let time = labeled(["time"]), time != whenText { combined += " " + time }
            guard let when = detectDate(in: combined, reference: reference) else { return nil }
            let headIsDate = head.contains(whenText)
            let title = labeled(["event", "title", "what", "subject", "invitation"])
                ?? (headIsDate ? "Calendar Event" : head)
            return Details(title: stripCue(title), start: when.start, end: when.end, allDay: when.allDay,
                           location: location, notes: notes)
        }

        // DagoDesk's own Copy Event text.
        if lines.count >= 2 {
            let second = lines[1]
            let allDayLine = second.hasPrefix("All day · ")
            let halves = second.components(separatedBy: " – ")
            let timedRange = halves.count == 2 && halves.allSatisfy { $0.range(of: #"\b(19|20)\d\d\b"#, options: .regularExpression) != nil }
            if allDayLine || timedRange {
                let body = allDayLine ? String(second.dropFirst("All day · ".count)) : second
                if let when = detectDate(in: allDayLine ? body : halves[0], reference: reference) {
                    let finish = allDayLine ? nil : detectDate(in: halves[1], reference: reference)?.start
                    return Details(title: head, start: when.start, end: finish, allDay: allDayLine || when.allDay,
                                   location: location, notes: notes)
                }
            }
        }

        guard isInvitation(text) || lower.hasPrefix("event:") else { return nil }
        // Long conversations that mention an RSVP in passing are left alone.
        guard text.count <= 600 else { return nil }
        guard let when = detectDate(in: text, reference: reference) else { return nil }
        var title = labeled(["event", "title", "invitation"]) ?? stripCue(head)
        title = title.replacingOccurrences(of: when.phrase, with: "")
        if let at = title.range(of: " @ ") { title = String(title[..<at.lowerBound]) }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty, lines.count > 1 { title = lines[1].replacingOccurrences(of: when.phrase, with: "") }
        return Details(title: title, start: when.start, end: when.end, allDay: when.allDay, location: location, notes: notes)
    }

    private static func stripCue(_ line: String) -> String {
        let normalized = line.replacingOccurrences(of: "’", with: "'")
        let prefixes = ["invitation:", "invitation from google calendar:", "event:", "calendar event:",
                        "you're invited to ", "you are invited to ", "you're invited!", "you're invited:",
                        "you are invited!", "you are invited:"]
        let lower = normalized.lowercased()
        for prefix in prefixes where lower.hasPrefix(prefix) {
            return String(normalized.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if let range = normalized.range(of: "invited you to ", options: .caseInsensitive) {
            return String(normalized[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return line
    }

    private static func firstLine(of text: String) -> String? {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.contains("://") }
    }

    struct DetectedDate {
        var start: Date
        var end: Date?
        var allDay: Bool
        var phrase: String
    }

    static func detectDate(in text: String, reference: Date) -> DetectedDate? {
        guard !text.isEmpty, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector.firstMatch(in: text, options: [], range: range),
              var start = match.date,
              let swiftRange = Range(match.range, in: text) else { return nil }
        let phrase = String(text[swiftRange])
        let lower = phrase.lowercased()
        // A lone word such as "now" is not an event date.
        guard lower.rangeOfCharacter(from: .decimalDigits) != nil || weekdayOrMonth(lower) else { return nil }

        let hasTime = lower.range(of: #"\d\s*(a\.?m\.?|p\.?m\.?)|\d[:.]\d\d|noon|midnight|tonight|o'clock"#,
                                  options: .regularExpression) != nil
        start = anchor(start, phrase: lower, reference: reference)
        let duration = match.duration
        var end: Date? = duration > 0 ? start.addingTimeInterval(duration) : nil
        if !hasTime, let finish = end, finish > start {
            // A detected day range ends on its last day.
            end = Calendar.current.startOfDay(for: finish)
        }
        return DetectedDate(start: start, end: end, allDay: !hasTime, phrase: phrase)
    }

    private static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
                                   "today", "tomorrow", "tonight"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    private static func weekdayOrMonth(_ lower: String) -> Bool {
        weekdays.contains { lower.contains($0) }
    }

    /// Dates are detected against today. Relative and yearless dates belong near the message instead.
    private static func anchor(_ date: Date, phrase: String, reference: Date) -> Date {
        let calendar = Calendar.current
        guard phrase.range(of: #"\b(19|20)\d\d\b"#, options: .regularExpression) == nil else { return date }
        let hasMonth = months.contains { phrase.contains($0) }
            || phrase.range(of: #"\d{1,2}/\d{1,2}"#, options: .regularExpression) != nil
        if hasMonth {
            var result = date
            let floor = calendar.startOfDay(for: reference).addingTimeInterval(-86_400)
            // Move to the first occurrence on or after the message.
            let yearGap = calendar.component(.year, from: reference) - calendar.component(.year, from: date)
            if yearGap != 0, let moved = calendar.date(byAdding: .year, value: yearGap, to: date) { result = moved }
            if result < floor, let next = calendar.date(byAdding: .year, value: 1, to: result) { result = next }
            return result
        }
        let today = calendar.startOfDay(for: Date())
        let sent = calendar.startOfDay(for: reference)
        let offset = calendar.dateComponents([.day], from: today, to: sent).day ?? 0
        guard offset != 0 else { return date }
        if weekdays.prefix(7).contains(where: { phrase.contains($0) }) {
            // Keep the weekday, choosing the next one after the message.
            let target = calendar.component(.weekday, from: date)
            let sentDay = calendar.component(.weekday, from: sent)
            var ahead = (target - sentDay + 7) % 7
            if ahead == 0 { ahead = 7 }
            guard let day = calendar.date(byAdding: .day, value: ahead, to: sent) else { return date }
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? date
        }
        return calendar.date(byAdding: .day, value: offset, to: date) ?? date
    }

    // MARK: - iCalendar text

    private static func decode(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    static func calendarBlock(in text: String) -> String? {
        for name in ["VCALENDAR", "VEVENT"] {
            guard let begin = text.range(of: "BEGIN:\(name)", options: .caseInsensitive),
                  let end = text.range(of: "END:\(name)", options: [.caseInsensitive, .backwards]),
                  end.lowerBound > begin.upperBound else { continue }
            return String(text[begin.lowerBound..<end.upperBound])
        }
        return nil
    }

    private static func unfold(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for piece in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(piece)
            if let last = lines.last, last.uppercased().contains("QUOTED-PRINTABLE"), last.hasSuffix("=") {
                lines[lines.count - 1] = String(last.dropLast()) + line
            } else if (line.hasPrefix(" ") || line.hasPrefix("\t")), !lines.isEmpty {
                lines[lines.count - 1] += line.dropFirst()
            } else {
                lines.append(line)
            }
        }
        return lines
    }

    private static func wrap(_ lines: [String]) -> [String] {
        guard let first = lines.first, first.uppercased() == "BEGIN:VEVENT" else { return lines }
        return ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//DagoDesk//Messages//EN"] + lines + ["END:VCALENDAR"]
    }

    private static func modernizeLegacy(_ lines: [String]) -> [String] {
        lines.map { line in
            guard let colon = line.firstIndex(of: ":") else { return line }
            let left = String(line[..<colon])
            guard left.uppercased().contains("QUOTED-PRINTABLE") else { return line }
            let name = String(left.split(separator: ";").first ?? "")
            let value = decodeQuotedPrintable(String(line[line.index(after: colon)...]))
            return name + ":" + escape(value)
        }
    }

    private static func decodeQuotedPrintable(_ value: String) -> String {
        let bytes = Array(value.utf8)
        var out: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == 0x3D, index + 2 < bytes.count,
               let byte = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                out.append(byte)
                index += 3
            } else {
                out.append(bytes[index])
                index += 1
            }
        }
        return String(data: Data(out), encoding: .utf8) ?? String(data: Data(out), encoding: .isoLatin1) ?? value
    }

    /// Keeps every property of a received calendar and fills in the ones iCalendar 2.0 requires.
    private static func complete(_ lines: [String], seed: String, stamp: Date) -> String {
        var result: [String] = []
        let top = Set(lines.prefix(while: { $0.uppercased() != "BEGIN:VEVENT" && $0.uppercased() != "BEGIN:VTIMEZONE" })
            .map { propertyName($0) })
        var index = 0
        var eventNumber = 0
        while index < lines.count {
            let line = lines[index]
            let upper = line.uppercased()
            result.append(line)
            if index == 0 {
                if !top.contains("VERSION") { result.append("VERSION:2.0") }
                if !top.contains("PRODID") { result.append("PRODID:-//DagoDesk//Messages//EN") }
            }
            if upper == "BEGIN:VEVENT" {
                let body = lines[(index + 1)...].prefix(while: { $0.uppercased() != "END:VEVENT" })
                let names = Set(body.map { propertyName($0) })
                if !names.contains("UID") { result.append("UID:" + uid(seed: seed, index: eventNumber)) }
                if !names.contains("DTSTAMP") { result.append("DTSTAMP:" + utcStamp(stamp)) }
                eventNumber += 1
            }
            index += 1
        }
        return result.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func propertyName(_ line: String) -> String {
        String(line.prefix { $0 != ":" && $0 != ";" }).uppercased()
    }

    static func document(_ events: [Details], seed: String, stamp: Date) -> Data {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//DagoDesk//Messages//EN", "CALSCALE:GREGORIAN"]
        for (index, event) in events.enumerated() {
            lines.append("BEGIN:VEVENT")
            lines.append("UID:" + uid(seed: seed, index: index))
            lines.append("DTSTAMP:" + utcStamp(stamp))
            if event.allDay {
                let calendar = Calendar.current
                let first = calendar.startOfDay(for: event.start)
                let last = calendar.startOfDay(for: max(event.end ?? first, first))
                let after = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
                lines.append("DTSTART;VALUE=DATE:" + dayStamp(first))
                lines.append("DTEND;VALUE=DATE:" + dayStamp(after))
            } else {
                lines.append("DTSTART:" + utcStamp(event.start))
                let end = event.end ?? event.start.addingTimeInterval(3600)
                lines.append("DTEND:" + utcStamp(end > event.start ? end : event.start.addingTimeInterval(3600)))
            }
            lines.append("SUMMARY:" + escape(event.title))
            if !event.location.isEmpty { lines.append("LOCATION:" + escape(event.location)) }
            if !event.notes.isEmpty { lines.append("DESCRIPTION:" + escape(event.notes)) }
            if let link = event.link, !link.isEmpty { lines.append("URL:" + link) }
            if let rule = event.repeatRule { lines.append("RRULE:" + rule) }
            if event.isPrivate { lines.append("CLASS:PRIVATE") }
            for attendee in event.attendees { lines.append("ATTENDEE:mailto:" + attendee) }
            if let seconds = event.reminderSeconds {
                lines += ["BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:" + escape(event.title),
                          "TRIGGER:-PT\(seconds)S", "END:VALARM"]
            }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return Data((lines.map(fold).joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func rrule(for rule: String) -> String? {
        switch rule {
        case "Daily": return "FREQ=DAILY"
        case "Weekly": return "FREQ=WEEKLY"
        case "Biweekly": return "FREQ=WEEKLY;INTERVAL=2"
        case "Every weekday": return "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        case "Monthly": return "FREQ=MONTHLY"
        case "Yearly": return "FREQ=YEARLY"
        default: return nil
        }
    }

    private static func reminderSeconds(_ reminder: String) -> Int? {
        let parts = reminder.split(separator: " ")
        guard parts.count >= 3, let count = Int(parts[0]) else { return nil }
        switch parts[1] {
        case "minute", "minutes": return count * 60
        case "hour", "hours": return count * 3600
        case "day", "days": return count * 86_400
        case "week", "weeks": return count * 604_800
        default: return nil
        }
    }

    private static func uid(seed: String, index: Int) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16) + "-\(index)@dagodesk.messages"
    }

    private static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 2000, c.month ?? 1, c.day ?? 1,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func dayStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
    }

    /// Splits a content line into pieces of at most 75 octets.
    private static func fold(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var out = ""
        var width = 0
        for character in line {
            let size = String(character).utf8.count
            if width + size > 75 {
                out += "\r\n "
                width = 1
            }
            out.append(character)
            width += size
        }
        return out
    }

    static func fileName(for title: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var stem = title.components(separatedBy: banned).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if stem.lowercased().hasSuffix(".ics") { stem = String(stem.dropLast(4)) }
        stem = String(stem.prefix(80)).trimmingCharacters(in: .whitespaces)
        return (stem.isEmpty ? "Calendar Event" : stem) + ".ics"
    }
}

// MARK: - Balloon payloads

/// The readable parts of a Messages link preview or app message (`payload_data`).
struct MessagesBalloonPayload {
    var bundleID: String
    var title: String?
    var summary: String?
    var link: String?
    var appName: String?
    var appTitle: String?
    var layoutText: [String] = []
    var isAppMessage = false
    var embeddedCalendar: Data?
    var startDate: Date?
    var endDate: Date?
    var allDay = false
    var location: String?
    private var identifiers: [String] = []

    var isCalendarApp: Bool {
        let names = ([bundleID, appName ?? ""] + identifiers).map { $0.lowercased() }
        let markers = ["calendar", "mobilecal", "com.apple.ical", "invites", "eventbrite", "partiful",
                       "evite", "fantastical", "calshow", "luma", "meetup"]
        return names.contains { name in markers.contains { name.contains($0) } }
    }

    init(data: Data, bundleID: String) {
        self.bundleID = bundleID
        guard data.count <= 4 * 1024 * 1024, let root = MessagesKeyedArchive.decode(data) as? [String: Any] else {
            embeddedCalendar = Self.calendarData(in: data)
            return
        }

        if let info = root["userInfo"] as? [String: Any] {
            isAppMessage = true
            appName = Self.string(root["an"])
            link = Self.string(root["URL"])
            let imageTitle = Self.string(info["image-title"])
            let caption = Self.string(info["caption"])
            appTitle = imageTitle ?? Self.string(root["AccessibilityLabel"]) ?? caption.flatMap {
                $0.components(separatedBy: .newlines).first
            }
            title = appTitle
            layoutText = ["image-title", "image-subtitle", "caption", "subcaption",
                          "secondary-subcaption", "tertiary-subcaption"]
                .compactMap { Self.string(info[$0]) }
            if let text = Self.string(root["ldtext"]) { layoutText.append(text) }
        } else if let meta = (root["richLinkMetadata"] ?? root["metadata"]) as? [String: Any] {
            title = Self.string(meta["title"])
            summary = Self.string(meta["summary"])
            link = Self.string(meta["originalURL"]) ?? Self.string(meta["URL"])
            if let collaboration = meta["collaborationMetadata"] as? [String: Any] {
                title = Self.string(collaboration["title"]) ?? title
                link = link ?? Self.string(collaboration["collaborationIdentifier"])
            }
            if let type = Self.string(meta["itemType"]) { identifiers.append(type) }
        }

        walk(root, depth: 0)

        if embeddedCalendar == nil, let link, link.lowercased().hasPrefix("data:text/calendar") {
            embeddedCalendar = Self.dataURL(link)
        }
    }

    private mutating func walk(_ value: Any, depth: Int) {
        guard depth < 12 else { return }
        if let dictionary = value as? [String: Any] {
            for (key, child) in dictionary.sorted(by: { $0.key < $1.key }) {
                let name = key.lowercased()
                switch name {
                case "startdate", "eventstartdate", "eventstart", "starttime", "dtstart":
                    if startDate == nil { startDate = Self.date(child) }
                case "enddate", "eventenddate", "eventend", "endtime", "dtend":
                    if endDate == nil { endDate = Self.date(child) }
                case "allday", "isallday":
                    allDay = (child as? Bool) ?? false
                case "location", "eventlocation":
                    if location == nil { location = Self.string(child) }
                case "containeridentifier", "bundleidentifier", "bundleid", "applicationbundleidentifier":
                    if let text = Self.string(child) { identifiers.append(text) }
                default:
                    break
                }
                walk(child, depth: depth + 1)
            }
        } else if let array = value as? [Any] {
            for child in array.prefix(64) { walk(child, depth: depth + 1) }
        } else if embeddedCalendar == nil {
            if let text = value as? String, text.contains("BEGIN:V"), let block = MessagesCalendarEvents.calendarBlock(in: text) {
                embeddedCalendar = Data(block.utf8)
            } else if let data = value as? Data {
                if let found = Self.calendarData(in: data) {
                    embeddedCalendar = found
                } else if depth < 4, data.starts(with: Array("bplist".utf8)), let nested = MessagesKeyedArchive.decode(data) {
                    walk(nested, depth: depth + 1)
                }
            }
        }
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func date(_ value: Any) -> Date? {
        if let date = value as? Date { return date }
        if let number = (value as? NSNumber)?.doubleValue, number > 600_000_000, number < 4_000_000_000 {
            return Date(timeIntervalSince1970: number)
        }
        if let text = value as? String { return ISO8601DateFormatter().date(from: text) }
        return nil
    }

    private static func calendarData(in data: Data) -> Data? {
        guard data.range(of: Data("BEGIN:V".utf8)) != nil,
              let block = MessagesCalendarEvents.calendarBlock(in: String(decoding: data, as: UTF8.self)) else { return nil }
        return Data(block.utf8)
    }

    private static func dataURL(_ raw: String) -> Data? {
        guard let comma = raw.firstIndex(of: ",") else { return nil }
        let header = raw[..<comma].lowercased()
        let body = String(raw[raw.index(after: comma)...])
        if header.hasSuffix(";base64") {
            return Data(base64Encoded: body.removingPercentEncoding ?? body, options: .ignoreUnknownCharacters)
        }
        return Data((body.removingPercentEncoding ?? body).utf8)
    }
}

/// Turns an NSKeyedArchiver property list into plain dictionaries, arrays, and values.
enum MessagesKeyedArchive {
    private static let uidKey = "__dagodesk_uid"

    static func decode(_ data: Data) -> Any? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        guard let archive = plist as? [String: Any], archive["$objects"] != nil else { return plist }
        guard let xml = try? PropertyListSerialization.data(fromPropertyList: archive, format: .xml, options: 0),
              let text = String(data: xml, encoding: .utf8) else { return nil }
        let plain = text.replacingOccurrences(of: "<key>CF$UID</key>", with: "<key>\(uidKey)</key>")
        guard let reread = try? PropertyListSerialization.propertyList(from: Data(plain.utf8), options: [], format: nil) as? [String: Any],
              let objects = reread["$objects"] as? [Any],
              let top = reread["$top"] as? [String: Any],
              let rootRef = top["root"] ?? top.values.first else { return nil }
        var budget = 20_000
        return resolve(rootRef, objects: objects, depth: 0, budget: &budget)
    }

    private static func resolve(_ value: Any, objects: [Any], depth: Int, budget: inout Int) -> Any? {
        budget -= 1
        guard depth < 40, budget > 0 else { return nil }
        if let dictionary = value as? [String: Any] {
            if dictionary.count == 1, let index = (dictionary[uidKey] as? NSNumber)?.intValue {
                guard index > 0, index < objects.count else { return nil }
                return resolve(objects[index], objects: objects, depth: depth + 1, budget: &budget)
            }
            if let relative = dictionary["NS.relative"] {
                return resolve(relative, objects: objects, depth: depth + 1, budget: &budget)
            }
            if let time = dictionary["NS.time"] as? NSNumber { return Date(timeIntervalSinceReferenceDate: time.doubleValue) }
            if let string = dictionary["NS.string"] as? String { return string }
            if let bytes = dictionary["NS.data"] as? Data { return bytes }
            if let keys = dictionary["NS.keys"] as? [Any], let values = dictionary["NS.objects"] as? [Any] {
                var out: [String: Any] = [:]
                for (key, item) in zip(keys, values) {
                    guard let name = resolve(key, objects: objects, depth: depth + 1, budget: &budget) as? String,
                          let resolved = resolve(item, objects: objects, depth: depth + 1, budget: &budget) else { continue }
                    out[name] = resolved
                }
                return out
            }
            if let values = dictionary["NS.objects"] as? [Any] {
                return values.compactMap { resolve($0, objects: objects, depth: depth + 1, budget: &budget) }
            }
            var out: [String: Any] = [:]
            for (key, item) in dictionary where key != "$class" {
                if let resolved = resolve(item, objects: objects, depth: depth + 1, budget: &budget) {
                    out[key] = resolved
                }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.compactMap { resolve($0, objects: objects, depth: depth + 1, budget: &budget) }
        }
        return value
    }
}

/// Remembers calendar events already read, so the periodic thread reload stays cheap.
final class MessagesCalendarEventCache: @unchecked Sendable {
    static let shared = MessagesCalendarEventCache()

    private let lock = NSLock()
    private var files: [String: (modified: Date, event: MessageCalendarEvent?)] = [:]
    private var messages: [Int64: (fingerprint: Int, result: MessagesCalendarEvents.MessageResult)] = [:]

    func file(_ url: URL, name: String, declared: Bool) -> MessageCalendarEvent? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = attributes?[.modificationDate] as? Date ?? .distantPast
        lock.lock()
        let cached = files[url.path]
        lock.unlock()
        if let cached, cached.modified == modified { return cached.event }
        let event = MessagesCalendarEvents.event(at: url, name: name, declared: declared)
        lock.lock()
        if files.count > 500 { files = [:] }
        files[url.path] = (modified, event)
        lock.unlock()
        return event
    }

    func message(id: Int64, text: String, payload: Data?, bundleID: String, date: Date) -> MessagesCalendarEvents.MessageResult {
        var hasher = Hasher()
        hasher.combine(text)
        hasher.combine(payload)
        hasher.combine(bundleID)
        let fingerprint = hasher.finalize()
        lock.lock()
        let cached = messages[id]
        lock.unlock()
        if let cached, cached.fingerprint == fingerprint { return cached.result }
        let result = MessagesCalendarEvents.events(inText: text, payload: payload, bundleID: bundleID, messageID: id, date: date)
        lock.lock()
        if messages.count > 1000 { messages = [:] }
        messages[id] = (fingerprint, result)
        lock.unlock()
        return result
    }
}
