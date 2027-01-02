import Foundation

/// Finds a host emulator that can boot Windows XP. Nothing is downloaded here.
enum WindowsXPToolLocator {
    struct Tools: Equatable {
        var qemuSystem: URL
        var qemuImg: URL?
        var firmwareDirectory: URL?
        var displayName: String
    }

    static func locate() -> Tools? {
        let names = ["qemu-system-i386", "qemu-system-x86_64"]
        for name in names {
            if let system = firstExecutable(named: name) {
                let img = firstExecutable(named: "qemu-img")
                return Tools(
                    qemuSystem: system,
                    qemuImg: img,
                    firmwareDirectory: firmwareDirectory(near: system),
                    displayName: name
                )
            }
        }
        return nil
    }

    static var missingMessage: String {
        "QEMU is not installed. Install it with Homebrew (`brew install qemu`) so DagoDesk can start Windows XP. DagoDesk does not download Windows."
    }

    private static func firstExecutable(named name: String) -> URL? {
        for path in candidatePaths(named: name) {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    private static func candidatePaths(named name: String) -> [String] {
        var paths: [String] = []
        let homebrew = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/opt/homebrew/sbin/\(name)",
            "/usr/local/sbin/\(name)"
        ]
        paths.append(contentsOf: homebrew)
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for folder in path.split(separator: ":") {
                paths.append("\(folder)/\(name)")
            }
        }
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: name) {
            paths.append(bundled.path)
        }
        let support = WindowsXPEmulatorStore.supportDirectory()
            .appendingPathComponent("Tools/\(name)")
        paths.append(support.path)
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    private static func firmwareDirectory(near binary: URL) -> URL? {
        let prefix = binary.deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [
            prefix.appendingPathComponent("share/qemu", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/share/qemu", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/share/qemu", isDirectory: true)
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
