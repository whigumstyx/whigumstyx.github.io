import Foundation

/// Splits and normalizes email address header values (To / Cc / From).
enum MailAddressParsing {
    /// Split on comma/semicolon while respecting quotes and `<angle>` addresses.
    static func split(_ value: String) -> [String] {
        var results: [String] = []
        var current = ""
        var inQuotes = false
        var angleDepth = 0

        for ch in value {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
                continue
            }
            if !inQuotes {
                if ch == "<" {
                    angleDepth += 1
                    current.append(ch)
                    continue
                }
                if ch == ">" {
                    angleDepth = max(0, angleDepth - 1)
                    current.append(ch)
                    continue
                }
                if (ch == "," || ch == ";"), angleDepth == 0 {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { results.append(trimmed) }
                    current = ""
                    continue
                }
            }
            current.append(ch)
        }

        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { results.append(trimmed) }
        return results
    }

    static func extract(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "<"),
           let end = trimmed.firstIndex(of: ">"),
           start < end {
            return String(trimmed[trimmed.index(after: start)..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    static func displayName(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "<"), start > trimmed.startIndex else { return nil }
        var name = String(trimmed[..<start]).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 {
            name = String(name.dropFirst().dropLast())
        }
        return name.isEmpty ? nil : name
    }

    static func joined(_ parts: [String]) -> String {
        parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
