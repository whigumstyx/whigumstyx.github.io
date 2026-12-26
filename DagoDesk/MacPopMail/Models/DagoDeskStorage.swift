import Foundation

/// Folders that used the earlier app name. The first access moves that folder to the DagoDesk name.
enum DagoDeskStorage {
    static func applicationSupportRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return folder(in: base, named: "DagoDesk", legacyName: "DagoMail")
    }

    static func folder(in base: URL, named name: String, legacyName: String) -> URL {
        let modern = base.appendingPathComponent(name, isDirectory: true)
        let legacy = base.appendingPathComponent(legacyName, isDirectory: true)
        let files = FileManager.default
        if !files.fileExists(atPath: modern.path), files.fileExists(atPath: legacy.path) {
            try? files.moveItem(at: legacy, to: modern)
        }
        if files.fileExists(atPath: modern.path) || !files.fileExists(atPath: legacy.path) {
            return modern
        }
        return legacy
    }
}
