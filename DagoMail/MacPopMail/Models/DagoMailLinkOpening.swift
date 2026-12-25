import AppKit
import Foundation

/// Routes user-facing links into DagoMail’s Browser (http/https), Map (map URLs),
/// or the system (mailto / tel / file). Prefer this over `NSWorkspace.shared.open`
/// for anything the person clicked or selected inside the app.
@MainActor
enum DagoMailLinkOpening {
    /// Opens `url` in the appropriate DagoMail workspace or the system handler.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        let scheme = (url.scheme ?? "").lowercased()

        if scheme == "mailto" || scheme == "tel" || scheme == "sms" || scheme == "facetime" {
            return NSWorkspace.shared.open(url)
        }
        if scheme == "file" {
            if PDFOpening.open(url) { return true }
            if OfficeOpening.open(url) { return true }
            return NSWorkspace.shared.open(url)
        }

        if let mapQuery = MapSessionController.addressQuery(fromMapURL: url) {
            Task { @MainActor in
                MapSessionController.shared.revealAddress(mapQuery)
            }
            return true
        }
        if scheme == "maps" {
            if let q = MapSessionController.addressQuery(fromMapURL: url) {
                Task { @MainActor in
                    MapSessionController.shared.revealAddress(q)
                }
            }
            return true
        }

        if scheme == "http" || scheme == "https" || scheme.isEmpty {
            var absolute = url
            if scheme.isEmpty, let https = URL(string: "https://\(url.absoluteString)") {
                absolute = https
            }
            if let mapQuery = MapSessionController.addressQuery(fromMapURL: absolute) {
                Task { @MainActor in
                    MapSessionController.shared.revealAddress(mapQuery)
                }
                return true
            }
            if PDFOpening.open(absolute) { return true }
            NotificationCenter.default.post(
                name: .dagoMailOpenBrowserURL,
                object: nil,
                userInfo: ["url": absolute.absoluteString]
            )
            return true
        }

        return NSWorkspace.shared.open(url)
    }

    /// Parses a typed/pasted address (adds https when needed) then opens it.
    @discardableResult
    static func open(urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let url = URL(string: trimmed), url.scheme != nil {
            return open(url)
        }
        if let url = URL(string: "https://\(trimmed)") {
            return open(url)
        }
        return false
    }
}
