import AppKit
import Foundation

/// Finds a local Windows 3.1 emulator and keeps the virtual disk plus chosen media.
enum Windows31Support {
    static let mediaPathKey = "dagodesk.windows31.mediaPath"
    static let mediaBookmarkKey = "dagodesk.windows31.mediaBookmark"
    static let dosPathKey = "dagodesk.windows31.dosPath"
    static let dosBookmarkKey = "dagodesk.windows31.dosBookmark"
    static let diskPathKey = "dagodesk.windows31.diskPath"
    static let bootFromDiskKey = "dagodesk.windows31.bootFromDisk"
    static let diskSizeBytes: UInt64 = 512 * 1024 * 1024

    struct Tool: Equatable {
        var executable: URL
        var kind: Kind

        enum Kind: String {
            case qemuI386 = "qemu-system-i386"
            case qemuX86_64 = "qemu-system-x86_64"
            case dosboxX = "dosbox-x"
        }

        var displayName: String {
            switch kind {
            case .qemuI386, .qemuX86_64:
                return "QEMU"
            case .dosboxX:
                return "DOSBox-X"
            }
        }
    }

    enum MediaKind: String {
        case floppy
        case floppySet
        case iso
        case folder
        case hardDisk
    }

    struct Media: Equatable {
        var url: URL
        var kind: MediaKind
        var floppyImages: [URL]
        var displayName: String { url.lastPathComponent }
    }

    static func applicationSupportFolder() -> URL {
        let folder = DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("Windows31", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func defaultDiskURL() -> URL {
        applicationSupportFolder().appendingPathComponent("windows31.img")
    }

    static func rememberedDiskURL() -> URL {
        if let path = UserDefaults.standard.string(forKey: diskPathKey), !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return defaultDiskURL()
    }

    static func rememberDisk(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: diskPathKey)
    }

    static func findTool() -> Tool? {
        let names: [(String, Tool.Kind)] = [
            ("qemu-system-i386", .qemuI386),
            ("qemu-system-x86_64", .qemuX86_64)
        ]
        var directories = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/opt/homebrew/sbin",
            "/usr/bin"
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            directories.append(contentsOf: path.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        for directory in directories where seen.insert(directory).inserted {
            for (name, kind) in names {
                let url = URL(fileURLWithPath: directory).appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: url.path) {
                    return Tool(executable: url, kind: kind)
                }
            }
        }
        let appCandidates: [(String, Tool.Kind)] = [
            ("/opt/homebrew/opt/qemu/bin/qemu-system-i386", .qemuI386),
            ("/usr/local/opt/qemu/bin/qemu-system-i386", .qemuI386)
        ]
        for (path, kind) in appCandidates where FileManager.default.isExecutableFile(atPath: path) {
            return Tool(executable: URL(fileURLWithPath: path), kind: kind)
        }
        return nil
    }

    static func missingToolMessage() -> String {
        "QEMU is not installed. Windows 3.1 needs QEMU so the screen can appear in DagoDesk. Install it with Homebrew: brew install qemu"
    }

    static func restoreBookmark(pathKey: String, bookmarkKey: String) -> URL? {
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                _ = url.startAccessingSecurityScopedResource()
                if stale {
                    remember(url, pathKey: pathKey, bookmarkKey: bookmarkKey)
                }
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        if let path = UserDefaults.standard.string(forKey: pathKey), !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    static func remember(_ url: URL, pathKey: String, bookmarkKey: String) {
        UserDefaults.standard.set(url.path, forKey: pathKey)
        if let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    static func classifyMedia(at url: URL) -> Media? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            let floppies = floppyImages(in: url)
            if floppies.isEmpty {
                return Media(url: url, kind: .folder, floppyImages: [])
            }
            return Media(url: url, kind: .floppySet, floppyImages: floppies)
        }
        let ext = url.pathExtension.lowercased()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if ["iso", "cdr", "toast", "cue"].contains(ext) {
            return Media(url: url, kind: .iso, floppyImages: [])
        }
        if ext == "bin", size > 2_949_120 {
            return Media(url: url, kind: .iso, floppyImages: [])
        }
        if ["img", "ima", "vfd", "flp", "dsk", "image"].contains(ext), size > 0, size <= 2_949_120 {
            return Media(url: url, kind: .floppy, floppyImages: [url])
        }
        if ["img", "ima", "qcow2", "vhd", "vhdx", "vmdk", "raw"].contains(ext) || size > 2_949_120 {
            return Media(url: url, kind: .hardDisk, floppyImages: [])
        }
        return Media(url: url, kind: .floppy, floppyImages: [url])
    }

    static func floppyImages(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items.filter { url in
            let ext = url.pathExtension.lowercased()
            guard ["img", "ima", "vfd", "flp", "dsk", "image"].contains(ext) else { return false }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 0 && size <= 2_949_120
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Copies the owner's chosen image into Application Support so the sandboxed emulator can read it.
    /// The copy stays on this Mac. Nothing is written into the repository.
    static func copyMediaIntoSupport(_ media: Media) throws -> Media {
        let destinationRoot = applicationSupportFolder().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        if media.kind == .floppySet {
            let destination = destinationRoot.appendingPathComponent("FloppySet", isDirectory: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            var copied: [URL] = []
            for image in media.floppyImages {
                let target = destination.appendingPathComponent(image.lastPathComponent)
                try FileManager.default.copyItem(at: image, to: target)
                copied.append(target)
            }
            return Media(url: destination, kind: .floppySet, floppyImages: copied)
        }
        let destination = destinationRoot.appendingPathComponent(media.url.lastPathComponent)
        if media.url.standardizedFileURL != destination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: media.url, to: destination)
        }
        if media.kind == .iso, media.url.pathExtension.lowercased() == "cue" {
            try copyCueCompanions(from: media.url, beside: destination)
        }
        return classifyMedia(at: destination) ?? Media(url: destination, kind: media.kind, floppyImages: media.floppyImages)
    }

    static func copyCueCompanions(from cue: URL, beside destinationCue: URL) throws {
        let text = (try? String(contentsOf: cue, encoding: .utf8))
            ?? (try? String(contentsOf: cue, encoding: .isoLatin1))
            ?? ""
        let folder = cue.deletingLastPathComponent()
        let destinationFolder = destinationCue.deletingLastPathComponent()
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("FILE ") else { continue }
            let name: String
            if let first = trimmed.firstIndex(of: "\""), let last = trimmed.lastIndex(of: "\""), first < last {
                name = String(trimmed[trimmed.index(after: first)..<last])
            } else {
                let parts = trimmed.split(separator: " ")
                guard parts.count >= 2 else { continue }
                name = String(parts[1])
            }
            let source = folder.appendingPathComponent(name)
            let target = destinationFolder.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            if source.standardizedFileURL != target.standardizedFileURL {
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: source, to: target)
            }
        }
    }

    static func mediaFromChosenURLs(_ urls: [URL]) -> Media? {
        let files = urls.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        if files.count > 1 {
            let floppies = files.filter { url in
                classifyMedia(at: url)?.kind == .floppy
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if floppies.count == files.count, let first = floppies.first {
                return Media(url: first.deletingLastPathComponent(), kind: .floppySet, floppyImages: floppies)
            }
        }
        guard let url = urls.first else { return nil }
        return classifyMedia(at: url)
    }

    static let floppyExtensions = ["img", "ima", "vfd", "flp", "dsk", "image"]
    static let cdExtensions = ["iso", "cdr", "toast", "cue", "bin"]
    static let diskImageExtensions = floppyExtensions + cdExtensions + ["qcow2", "vhd", "vhdx", "vmdk", "raw"]

    static func cdImageURL(for media: Media) -> URL {
        let url = media.url
        guard url.pathExtension.lowercased() == "cue" else { return url }
        let text = (try? String(contentsOf: url, encoding: .utf8))
            ?? (try? String(contentsOf: url, encoding: .isoLatin1))
            ?? ""
        let folder = url.deletingLastPathComponent()
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("FILE ") else { continue }
            let name: String
            if let first = trimmed.firstIndex(of: "\""), let last = trimmed.lastIndex(of: "\""), first < last {
                name = String(trimmed[trimmed.index(after: first)..<last])
            } else {
                let parts = trimmed.split(separator: " ")
                guard parts.count >= 2 else { continue }
                name = String(parts[1])
            }
            let companion = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: companion.path) {
                return companion
            }
            let local = folder.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
            if FileManager.default.fileExists(atPath: local.path) {
                return local
            }
        }
        return url
    }

    static func copyDOSDiskIntoSupport(_ url: URL) throws -> URL {
        let destination = applicationSupportFolder().appendingPathComponent("dos-boot.\(url.pathExtension.isEmpty ? "img" : url.pathExtension)")
        if url.standardizedFileURL != destination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
        }
        return destination
    }

    static func ensureVirtualDisk(at url: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: url.path) {
            return
        }
        files.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: diskSizeBytes)
    }

    static func diskLooksInstalled(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512), data.count == 512 else { return false }
        return data[510] == 0x55 && data[511] == 0xAA
    }

    static func importHardDiskImage(from source: URL, to disk: URL) throws {
        try FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: disk.path) {
            try FileManager.default.removeItem(at: disk)
        }
        try FileManager.default.copyItem(at: source, to: disk)
    }

    static func freeTCPPort(startingAt start: UInt16 = 5910) -> UInt16? {
        for port in start..<(start + 80) {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let bound = withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(fd)
            if bound == 0 {
                return port
            }
        }
        return nil
    }
}

/// Runs QEMU for Windows 3.1 and keeps the process, disk, and chosen media.
@MainActor
final class Windows31Session: ObservableObject {
    @Published var tool: Windows31Support.Tool?
    @Published var media: Windows31Support.Media?
    @Published var dosDisk: URL?
    @Published var diskURL: URL
    @Published var isRunning = false
    @Published var isPaused = false
    @Published var statusMessage = ""
    @Published var promptMessage = ""
    @Published var vncPort: UInt16?
    @Published var floppyIndex = 0
    @Published var bootFromDisk = UserDefaults.standard.bool(forKey: Windows31Support.bootFromDiskKey)

    private var process: Process?
    private var accessedURLs: [URL] = []
    private var qmp = Windows31QMPClient()
    private var logHandle: FileHandle?

    init() {
        diskURL = Windows31Support.rememberedDiskURL()
        refreshTool()
        restoreRememberedMedia()
        updateIdlePrompt()
    }

    var toolMissing: Bool { tool == nil }

    var diskInstalled: Bool {
        Windows31Support.diskLooksInstalled(at: diskURL) || bootFromDisk
    }

    var canChangeFloppy: Bool {
        isRunning && (media?.floppyImages.count ?? 0) > 1
    }

    func refreshTool() {
        tool = Windows31Support.findTool()
        if tool == nil {
            statusMessage = Windows31Support.missingToolMessage()
        }
    }

    func restoreRememberedMedia() {
        if let copyPath = UserDefaults.standard.string(forKey: "dagodesk.windows31.mediaCopyPath"),
           FileManager.default.fileExists(atPath: copyPath) {
            media = Windows31Support.classifyMedia(at: URL(fileURLWithPath: copyPath))
        } else if let url = Windows31Support.restoreBookmark(
            pathKey: Windows31Support.mediaPathKey,
            bookmarkKey: Windows31Support.mediaBookmarkKey
        ) {
            accessedURLs.append(url)
            media = Windows31Support.classifyMedia(at: url)
        }
        if let url = Windows31Support.restoreBookmark(
            pathKey: Windows31Support.dosPathKey,
            bookmarkKey: Windows31Support.dosBookmarkKey
        ) {
            accessedURLs.append(url)
            dosDisk = url
        }
        diskURL = Windows31Support.rememberedDiskURL()
        Windows31Support.rememberDisk(diskURL)
        bootFromDisk = UserDefaults.standard.bool(forKey: Windows31Support.bootFromDiskKey)
            || Windows31Support.diskLooksInstalled(at: diskURL)
    }

    func chooseMedia() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedFileTypes = Windows31Support.diskImageExtensions
        panel.message = "Choose floppy images or a CD image made from your Windows 3.1 disks, or a folder of those images. DagoDesk installs only from media you choose on this Mac."
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        selectMedia(panel.urls)
    }

    /// Selects owner-chosen disk images as Windows 3.1 media, the same way Choose Media does.
    func selectMedia(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            _ = url.startAccessingSecurityScopedResource()
            accessedURLs.append(url)
        }
        guard let classified = Windows31Support.mediaFromChosenURLs(urls) else {
            statusMessage = "Choose floppy images or a CD image made from your Windows 3.1 disks."
            return
        }
        do {
            let stored = try Windows31Support.copyMediaIntoSupport(classified)
            media = stored
            Windows31Support.remember(
                classified.url,
                pathKey: Windows31Support.mediaPathKey,
                bookmarkKey: Windows31Support.mediaBookmarkKey
            )
            UserDefaults.standard.set(stored.url.path, forKey: "dagodesk.windows31.mediaCopyPath")
            if stored.kind == .hardDisk {
                try Windows31Support.importHardDiskImage(from: stored.url, to: diskURL)
                Windows31Support.rememberDisk(diskURL)
                setBootFromDisk(Windows31Support.diskLooksInstalled(at: diskURL))
            }
            floppyIndex = 0
            statusMessage = "Using \(stored.displayName)."
            updateIdlePrompt()
        } catch {
            statusMessage = "Could not keep that install media. \(error.localizedDescription)"
        }
    }

    func chooseDOSDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a DOS boot floppy you already have. Windows 3.1 setup needs DOS. DagoDesk does not download DOS or Windows."
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = url.startAccessingSecurityScopedResource()
        accessedURLs.append(url)
        do {
            let stored = try Windows31Support.copyDOSDiskIntoSupport(url)
            dosDisk = stored
            Windows31Support.remember(
                stored,
                pathKey: Windows31Support.dosPathKey,
                bookmarkKey: Windows31Support.dosBookmarkKey
            )
            statusMessage = "DOS boot disk: \(stored.lastPathComponent)."
            updateIdlePrompt()
        } catch {
            statusMessage = "Could not keep that DOS disk. \(error.localizedDescription)"
        }
    }

    func start(installFromMedia: Bool = false) {
        refreshTool()
        guard let tool else {
            statusMessage = Windows31Support.missingToolMessage()
            promptMessage = statusMessage
            return
        }
        if isRunning { return }

        let diskExists = FileManager.default.fileExists(atPath: diskURL.path)
        let installed = diskExists && Windows31Support.diskLooksInstalled(at: diskURL)
        let useDisk = !installFromMedia && (bootFromDisk || installed)
        if !useDisk && media == nil && dosDisk == nil {
            promptMessage = "Choose floppy images or a CD image made from your Windows 3.1 disks, then press Start. Windows 3.1 setup also needs a DOS boot disk you already have. DagoDesk installs only from media you choose on this Mac."
            statusMessage = promptMessage
            return
        }

        do {
            try Windows31Support.ensureVirtualDisk(at: diskURL)
            Windows31Support.rememberDisk(diskURL)
        } catch {
            statusMessage = "Could not create the Windows 3.1 disk. \(error.localizedDescription)"
            promptMessage = statusMessage
            return
        }

        guard let port = Windows31Support.freeTCPPort() else {
            statusMessage = "No free local port is available for the emulator screen."
            promptMessage = statusMessage
            return
        }
        guard let qmpPort = Windows31Support.freeTCPPort(startingAt: port + 1) else {
            statusMessage = "No free local port is available for emulator control."
            promptMessage = statusMessage
            return
        }

        let folder = Windows31Support.applicationSupportFolder()
        let logURL = folder.appendingPathComponent("qemu.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        logHandle = try? FileHandle(forWritingTo: logURL)

        let arguments = qemuArguments(
            tool: tool,
            disk: diskURL,
            vncPort: port,
            qmpPort: qmpPort,
            bootDisk: useDisk
        )

        let process = Process()
        process.executableURL = tool.executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        var environment = ProcessInfo.processInfo.environment
        environment["QEMU_AUDIO_DRV"] = "none"
        process.environment = environment
        if let logHandle {
            process.standardOutput = logHandle
            process.standardError = logHandle
        }
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                self?.handleTermination(status: finished.terminationStatus)
            }
        }

        do {
            try process.run()
        } catch {
            statusMessage = "Could not start \(tool.displayName). \(error.localizedDescription)"
            promptMessage = statusMessage
            return
        }

        self.process = process
        vncPort = port
        isRunning = true
        isPaused = false
        promptMessage = ""
        statusMessage = useDisk
            ? "Booting the installed Windows 3.1 disk."
            : "Installing from your media onto the DagoDesk disk."
        qmp.connect(port: qmpPort)
        if useDisk {
            setBootFromDisk(true)
        }
    }

    func stop() {
        qmp.quit()
        if let process, process.isRunning {
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) {
                if process.isRunning {
                    process.interrupt()
                }
            }
        }
        finishStopped()
    }

    func shutDown() {
        qmp.powerDown()
        statusMessage = "Shutting down Windows 3.1…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, self.isRunning else { return }
            self.stop()
        }
    }

    func setPaused(_ paused: Bool) {
        guard isRunning else { return }
        isPaused = paused
        if paused {
            qmp.stopVM()
        } else {
            qmp.continueVM()
        }
    }

    func nextFloppy() {
        guard let media, media.floppyImages.count > 1 else { return }
        floppyIndex = (floppyIndex + 1) % media.floppyImages.count
        let image = media.floppyImages[floppyIndex]
        qmp.changeFloppy(path: image.path)
        statusMessage = "Floppy \(floppyIndex + 1) of \(media.floppyImages.count): \(image.lastPathComponent)"
    }

    func updateIdlePrompt() {
        if toolMissing {
            promptMessage = Windows31Support.missingToolMessage()
            return
        }
        if isRunning { return }
        if diskInstalled {
            promptMessage = "Press Start to boot the installed Windows 3.1 disk."
            return
        }
        if media == nil {
            promptMessage = "Choose floppy images or a CD image made from your Windows 3.1 disks. DagoDesk creates a virtual disk in Application Support and installs only from media you choose on this Mac."
            return
        }
        promptMessage = "Press Start to install Windows 3.1 onto the DagoDesk disk. If setup needs DOS, choose a DOS boot disk you already have."
    }

    private func qemuArguments(
        tool: Windows31Support.Tool,
        disk: URL,
        vncPort: UInt16,
        qmpPort: UInt16,
        bootDisk: Bool
    ) -> [String] {
        let display = Int(vncPort) - 5900
        var arguments = [
            "-name", "Windows 3.1",
            "-machine", "pc",
            "-cpu", "pentium",
            "-m", "64",
            "-vga", "std",
            "-drive", "file=\(disk.path),format=raw,if=ide,index=0,media=disk",
            "-display", "none",
            "-vnc", "127.0.0.1:\(display)",
            "-qmp", "tcp:127.0.0.1:\(qmpPort),server,nowait",
            "-nic", "none",
            "-rtc", "base=localtime",
            "-usb",
            "-device", "usb-tablet"
        ]
        if let bios = biosDirectory(for: tool) {
            arguments.insert(contentsOf: ["-L", bios.path], at: 0)
        }

        if bootDisk {
            arguments.append(contentsOf: ["-boot", "order=c"])
            attachInstallMedia(to: &arguments, bootFromMedia: false)
        } else {
            attachInstallMedia(to: &arguments, bootFromMedia: true)
            if dosDisk != nil || media?.kind == .floppy || media?.kind == .floppySet {
                arguments.append(contentsOf: ["-boot", "order=acd"])
            } else if media?.kind == .iso {
                arguments.append(contentsOf: ["-boot", "order=dc"])
            } else {
                arguments.append(contentsOf: ["-boot", "order=cd"])
            }
        }
        return arguments
    }

    private func attachInstallMedia(to arguments: inout [String], bootFromMedia: Bool) {
        if let dosDisk {
            arguments.append(contentsOf: [
                "-drive", "file=\(dosDisk.path),format=raw,if=floppy,index=0"
            ])
        } else if let media, media.kind == .floppy || media.kind == .floppySet {
            let image = media.floppyImages.indices.contains(floppyIndex)
                ? media.floppyImages[floppyIndex]
                : media.url
            arguments.append(contentsOf: [
                "-drive", "file=\(image.path),format=raw,if=floppy,index=0"
            ])
        }
        if let media {
            switch media.kind {
            case .iso:
                arguments.append(contentsOf: ["-cdrom", Windows31Support.cdImageURL(for: media).path])
            case .folder:
                arguments.append(contentsOf: [
                    "-drive", "file=fat:ro:\(media.url.path),format=raw,if=ide,index=1,media=disk"
                ])
            case .floppy, .floppySet:
                if dosDisk != nil, let image = media.floppyImages.first {
                    arguments.append(contentsOf: ["-cdrom", image.path])
                }
            case .hardDisk:
                break
            }
        }
        _ = bootFromMedia
    }

    private func biosDirectory(for tool: Windows31Support.Tool) -> URL? {
        let candidates = [
            tool.executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/qemu"),
            URL(fileURLWithPath: "/opt/homebrew/share/qemu"),
            URL(fileURLWithPath: "/usr/local/share/qemu")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("bios-256k.bin").path) || FileManager.default.fileExists(atPath: $0.appendingPathComponent("bios.bin").path) }
    }

    private func handleTermination(status: Int32) {
        if isRunning {
            if Windows31Support.diskLooksInstalled(at: diskURL) {
                setBootFromDisk(true)
            }
            finishStopped()
            let logURL = Windows31Support.applicationSupportFolder().appendingPathComponent("qemu.log")
            let logText = (try? String(contentsOf: logURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !logText.isEmpty, status != 15 {
                statusMessage = logText.split(whereSeparator: \.isNewline).last.map(String.init) ?? "The emulator stopped."
            } else if status != 0 && status != 15 {
                statusMessage = "The emulator stopped (\(status))."
            } else {
                statusMessage = diskInstalled
                    ? "Windows 3.1 is stopped. Press Start to boot the installed disk."
                    : "The emulator stopped."
            }
            updateIdlePrompt()
        }
    }

    private func finishStopped() {
        qmp.close()
        process = nil
        isRunning = false
        isPaused = false
        vncPort = nil
        try? logHandle?.close()
        logHandle = nil
        if Windows31Support.diskLooksInstalled(at: diskURL) {
            setBootFromDisk(true)
        }
        statusMessage = diskInstalled
            ? "Windows 3.1 is stopped. Press Start to boot the installed disk."
            : "The emulator stopped."
        updateIdlePrompt()
    }

    private func setBootFromDisk(_ value: Bool) {
        bootFromDisk = value
        UserDefaults.standard.set(value, forKey: Windows31Support.bootFromDiskKey)
    }
}

/// Sends a few QEMU Machine Protocol commands over a local TCP port.
final class Windows31QMPClient: @unchecked Sendable {
    private var fd: Int32 = -1
    private let queue = DispatchQueue(label: "dagodesk.windows31.qmp")

    func connect(port: UInt16) {
        queue.async {
            for _ in 0..<20 {
                if self.openSocket(port: port) {
                    _ = self.readAvailable()
                    self.write(#"{ "execute": "qmp_capabilities" }"#)
                    return
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    func changeFloppy(path: String) {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        write(#"{ "execute": "blockdev-change-medium", "arguments": { "device": "floppy0", "filename": "\#(escaped)", "format": "raw" } }"#)
        write(#"{ "execute": "change", "arguments": { "device": "floppy0", "target": "\#(escaped)" } }"#)
    }

    func stopVM() { write(#"{ "execute": "stop" }"#) }
    func continueVM() { write(#"{ "execute": "cont" }"#) }
    func powerDown() { write(#"{ "execute": "system_powerdown" }"#) }
    func quit() { write(#"{ "execute": "quit" }"#) }

    func close() {
        queue.async {
            if self.fd >= 0 {
                Darwin.close(self.fd)
                self.fd = -1
            }
        }
    }

    private func openSocket(port: UInt16) -> Bool {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(sock, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            Darwin.close(sock)
            return false
        }
        fd = sock
        return true
    }

    private func readAvailable() -> String {
        guard fd >= 0 else { return "" }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buffer, buffer.count, MSG_DONTWAIT)
        guard n > 0 else { return "" }
        return String(bytes: buffer.prefix(n), encoding: .utf8) ?? ""
    }

    private func write(_ command: String) {
        queue.async {
            guard self.fd >= 0, let data = (command + "\n").data(using: .utf8) else { return }
            data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                _ = send(self.fd, base, buffer.count, 0)
            }
        }
    }
}
