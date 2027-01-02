import AppKit
import Combine
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Starts QEMU for Windows XP and keeps the VNC display connected.
@MainActor
final class WindowsXPEmulatorSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        case running
        case stopping
    }

    @Published var phase: Phase = .idle
    @Published var status = "Windows XP is stopped."
    @Published var prompt: String?
    @Published var tools: WindowsXPToolLocator.Tools?
    @Published var isoName: String?
    @Published var diskReady = false
    @Published var diskInstalled = false
    @Published var frame: WindowsXPVncClient.Frame?
    @Published var qemuLog = ""

    private var process: Process?
    private var vnc: WindowsXPVncClient?
    private var vncPort: UInt16 = 0
    private var monitorPort: UInt16 = 0
    private var outputPipe: Pipe?

    var isRunning: Bool { phase == .running || phase == .starting }
    var toolsMissing: Bool { tools == nil }

    init() {
        refresh()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stop()
            }
        }
    }

    func refresh() {
        tools = WindowsXPToolLocator.locate()
        isoName = WindowsXPEmulatorStore.rememberedISOName()
        diskReady = WindowsXPEmulatorStore.diskExists()
        WindowsXPEmulatorStore.markInstalledIfNeeded()
        diskInstalled = WindowsXPEmulatorStore.diskLooksInstalled()
        if tools == nil {
            status = WindowsXPToolLocator.missingMessage
        } else if !diskReady {
            status = "Create a virtual disk, then choose a Windows XP install image."
        } else if diskInstalled {
            status = "Installed Windows XP disk is ready."
        } else if isoName == nil {
            status = "Choose a Windows XP install image. DagoDesk does not download Windows."
        } else {
            status = "Ready to install Windows XP from \(isoName ?? "the chosen image")."
        }
    }

    func chooseISO() {
        prompt = nil
        let panel = NSOpenPanelBridge.chooseISO()
        guard let url = panel else { return }
        guard WindowsXPEmulatorStore.isSupportedMedia(url) else {
            prompt = "Choose a .iso, .img, .cdr, or .toast image. DagoDesk does not download Windows."
            return
        }
        selectInstallImage(url)
    }

    /// Selects a disk image opened from the Windows XP Files column.
    func selectInstallImage(_ url: URL) {
        prompt = nil
        if isRunning {
            prompt = "Stop Windows XP before choosing a different install image."
            return
        }
        guard WindowsXPEmulatorStore.isSupportedMedia(url) else {
            prompt = "Choose a .iso, .img, .cdr, or .toast image. DagoDesk does not download Windows."
            return
        }
        do {
            try WindowsXPEmulatorStore.rememberISO(url)
            refresh()
        } catch {
            prompt = "Could not keep that install image: \(error.localizedDescription)"
        }
    }

    func createDisk() {
        prompt = nil
        do {
            try WindowsXPEmulatorStore.createVirtualDisk()
            refresh()
        } catch {
            prompt = "Could not create the virtual disk: \(error.localizedDescription)"
        }
    }

    func start() {
        prompt = nil
        refresh()
        guard tools != nil else {
            prompt = WindowsXPToolLocator.missingMessage
            status = WindowsXPToolLocator.missingMessage
            return
        }
        guard WindowsXPEmulatorStore.diskExists() else {
            prompt = "Create a virtual disk before starting Windows XP."
            status = prompt ?? status
            return
        }
        let installed = WindowsXPEmulatorStore.diskLooksInstalled()
        let iso = WindowsXPEmulatorStore.isoForLaunch()
        if !installed, iso == nil {
            prompt = "Choose a Windows XP install image (.iso, .img, .cdr, or .toast). DagoDesk does not download Windows, disks, or product keys."
            status = prompt ?? status
            return
        }
        startQEMU(iso: iso, bootInstalled: installed)
    }

    func shutDown() {
        guard isRunning else { return }
        phase = .stopping
        status = "Shutting down Windows XP…"
        sendMonitor("system_powerdown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.phase == .stopping else { return }
            self.stop()
        }
    }

    func stop() {
        phase = .stopping
        status = "Stopping the emulator…"
        sendMonitor("quit")
        vnc?.disconnect()
        vnc = nil
        if let process, process.isRunning {
            process.terminate()
        }
        finishStopped(message: "Windows XP is stopped.")
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        vnc?.sendPointer(x: x, y: y, buttons: buttons)
    }

    func sendKey(down: Bool, keysym: UInt32) {
        vnc?.sendKey(down: down, keysym: keysym)
    }

    private func startQEMU(iso: URL?, bootInstalled: Bool) {
        stopExistingProcess()
        guard let tools else { return }
        phase = .starting
        status = bootInstalled ? "Starting installed Windows XP…" : "Starting Windows XP setup…"
        qemuLog = ""
        frame = nil

        let support = WindowsXPEmulatorStore.supportDirectory()
        let disk = WindowsXPEmulatorStore.diskURL()
        guard let port = Self.freeLocalPort(startingAt: 5910) else {
            phase = .idle
            prompt = "Could not open a local display port for the emulator."
            return
        }
        guard let monitorPort = Self.freeLocalPort(startingAt: 4510, endingAt: 4599) else {
            phase = .idle
            prompt = "Could not open a local monitor port for the emulator."
            return
        }
        vncPort = port
        self.monitorPort = monitorPort
        let display = Int(port) - 5900

        var arguments: [String] = [
            "-name", "Windows XP",
            "-machine", "pc",
            "-cpu", tools.displayName.contains("i386") ? "pentium3" : "qemu64",
            "-m", "512",
            "-drive", "file=\(disk.path),format=raw,if=ide,index=0,media=disk",
            "-vga", "std",
            "-usb",
            "-device", "usb-tablet",
            "-netdev", "user,id=n0",
            "-device", "rtl8139,netdev=n0",
            "-rtc", "base=localtime",
            "-display", "none",
            "-vnc", "127.0.0.1:\(display)",
            "-monitor", "tcp:127.0.0.1:\(monitorPort),server,nowait"
        ]
        if let firmware = tools.firmwareDirectory {
            arguments.insert(contentsOf: ["-L", firmware.path], at: 0)
        }
        if let iso {
            arguments.append(contentsOf: [
                "-drive", "file=\(iso.path),media=cdrom,index=2,readonly=on"
            ])
        }
        arguments.append(contentsOf: ["-boot", bootInstalled ? "order=c" : "order=d"])

        let process = Process()
        process.executableURL = tools.qemuSystem
        process.arguments = arguments
        process.currentDirectoryURL = support
        var environment = ProcessInfo.processInfo.environment
        let extras = [
            tools.qemuSystem.deletingLastPathComponent().path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        environment["PATH"] = extras.joined(separator: ":")
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        outputPipe = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                self?.appendLog(text)
            }
        }
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                self?.handleExit(status: finished.terminationStatus)
            }
        }
        do {
            try process.run()
            self.process = process
            connectDisplay()
        } catch {
            phase = .idle
            prompt = "QEMU could not start: \(error.localizedDescription)"
            status = prompt ?? status
        }
    }

    private func connectDisplay() {
        let client = WindowsXPVncClient()
        client.onFrame = { [weak self] frame in
            Task { @MainActor in
                self?.frame = frame
                if self?.phase == .starting {
                    self?.phase = .running
                    self?.status = "Windows XP is running."
                }
            }
        }
        client.onDisconnect = { [weak self] message in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                if let message {
                    self.appendLog(message + "\n")
                }
            }
        }
        vnc = client
        client.connect(host: "127.0.0.1", port: vncPort)
    }

    private func handleExit(status: Int32) {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        WindowsXPEmulatorStore.markInstalledIfNeeded()
        let extra = qemuLog.trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == .starting, status != 0 {
            prompt = extra.isEmpty
                ? "QEMU exited before Windows XP started."
                : extra.split(separator: "\n").suffix(4).joined(separator: "\n")
        }
        finishStopped(message: "Windows XP is stopped.")
    }

    private func finishStopped(message: String) {
        process = nil
        vnc?.disconnect()
        vnc = nil
        frame = nil
        phase = .idle
        refresh()
        status = message
    }

    private func stopExistingProcess() {
        vnc?.disconnect()
        vnc = nil
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
    }

    private func sendMonitor(_ command: String) {
        let port = monitorPort
        DispatchQueue.global(qos: .userInitiated).async {
            WindowsXPMonitor.send(command, port: port)
        }
    }

    private func appendLog(_ text: String) {
        qemuLog += text
        if qemuLog.count > 8000 {
            qemuLog = String(qemuLog.suffix(8000))
        }
    }

    private static func freeLocalPort(startingAt start: UInt16, endingAt end: UInt16 = 5999) -> UInt16? {
        for port in start...end {
            if canBind(port) { return port }
        }
        return nil
    }

    private static func canBind(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }
}

private enum NSOpenPanelBridge {
    static func chooseISO() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = WindowsXPEmulatorStore.mediaExtensions.compactMap {
            UTType(filenameExtension: $0)
        }
        panel.allowsOtherFileTypes = false
        panel.message = "Choose a Windows XP install image you already have (.iso, .img, .cdr, or .toast). DagoDesk does not download Windows."
        panel.prompt = "Choose Image"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}

private enum WindowsXPMonitor {
    static func send(_ command: String, port: UInt16) {
        guard port > 0 else { return }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 256)
        _ = Darwin.read(fd, &buffer, buffer.count)
        let line = command + "\n"
        _ = line.withCString { Darwin.write(fd, $0, strlen($0)) }
    }
}

