import AppKit
import Darwin
import Foundation

/// Runs QEMU for Windows 98 and shows the guest through a local VNC connection.
@MainActor
final class Windows98EmulatorSession: ObservableObject {
    static let shared = Windows98EmulatorSession()

    @Published private(set) var tools: Windows98QEMU.Tools?
    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var frame: CGImage?
    @Published var statusMessage: String?
    @Published var promptMessage: String?
    @Published var showsPrompt = false

    let store = Windows98DiskStore()

    private var process: Process?
    private var vnc: Windows98VNCClient?
    private var qmpPort: Int?
    private var stderrPipe: Pipe?
    private var terminateObserver: NSObjectProtocol?
    private var bootFromMedia = false

    var missingToolMessage: String? {
        tools == nil ? Windows98QEMU.missingToolMessage() : nil
    }

    init() {
        refreshTools()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stop()
            }
        }
    }

    func refreshTools() {
        tools = Windows98QEMU.locateTools()
        store.restore()
        if tools == nil {
            statusMessage = Windows98QEMU.missingToolMessage()
        } else {
            statusMessage = store.statusMessage
        }
    }

    func chooseMedia() {
        store.chooseMedia()
        statusMessage = store.statusMessage
        if tools == nil {
            statusMessage = Windows98QEMU.missingToolMessage()
        }
    }

    /// Opening a disk image in the Files column selects it as Windows 98 install media.
    func selectMedia(at url: URL) {
        if isRunning {
            promptMessage = "Stop Windows 98 before choosing different install media."
            showsPrompt = true
            return
        }
        do {
            try store.importMedia(from: url)
            statusMessage = store.statusMessage
            if tools == nil {
                statusMessage = Windows98QEMU.missingToolMessage()
            }
        } catch {
            promptMessage = error.localizedDescription
            showsPrompt = true
            statusMessage = error.localizedDescription
        }
    }

    func start(installFromMedia: Bool = false) {
        refreshTools()
        promptMessage = nil
        showsPrompt = false
        guard tools != nil else {
            statusMessage = Windows98QEMU.missingToolMessage()
            presentPrompt(Windows98QEMU.missingToolMessage())
            return
        }
        if !store.hasDisk {
            presentPrompt(store.noDiskPrompt)
            statusMessage = store.noDiskPrompt
            return
        }
        if !store.diskLooksInstalled && !store.hasMedia && !installFromMedia {
            presentPrompt(store.missingMediaMessage)
            statusMessage = store.missingMediaMessage
            return
        }
        if installFromMedia && !store.hasMedia {
            presentPrompt(store.missingMediaMessage)
            return
        }
        bootFromMedia = installFromMedia || !store.diskLooksInstalled
        launch()
    }

    func startInstall() {
        if !store.hasDisk {
            do {
                try store.createDiskIfNeeded()
            } catch {
                presentPrompt(error.localizedDescription)
                return
            }
        }
        start(installFromMedia: true)
    }

    func shutDown() {
        guard isRunning else { return }
        statusMessage = "Asking Windows 98 to shut down…"
        sendQMP("system_powerdown")
    }

    func stop() {
        sendQMP("quit")
        vnc?.disconnect()
        vnc = nil
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
        isRunning = false
        isStarting = false
        frame = nil
        store.refreshStatus()
        statusMessage = tools == nil ? Windows98QEMU.missingToolMessage() : store.statusMessage
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        vnc?.sendPointer(x: x, y: y, buttons: buttons)
    }

    func sendKey(keysym: UInt32, down: Bool) {
        vnc?.sendKey(keysym: keysym, down: down)
    }

    func setDisplayActive(_ active: Bool) {
        if active {
            vnc?.requestFullFrame()
        }
    }

    private func presentPrompt(_ message: String) {
        promptMessage = message
        showsPrompt = true
    }

    private func launch() {
        guard let tools else { return }
        stop()
        isStarting = true
        statusMessage = bootFromMedia
            ? "Starting Windows 98 from the install media…"
            : "Starting the installed Windows 98 disk…"
        guard let display = Windows98QEMU.pickVNCDisplay(),
              let qmp = Windows98QEMU.pickQMPPort() else {
            isStarting = false
            presentPrompt("Could not reserve a local display port for Windows 98.")
            return
        }
        qmpPort = qmp
        let arguments = Windows98QEMU.arguments(
            tools: tools,
            disk: store.diskURL,
            media: store.storedMediaURL,
            mediaKind: store.mediaKind,
            bootFromMedia: bootFromMedia,
            vncDisplay: display,
            qmpPort: qmp
        )
        let process = Process()
        process.executableURL = tools.system
        process.arguments = arguments
        let err = Pipe()
        stderrPipe = err
        process.standardError = err
        process.standardOutput = Pipe()
        process.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                self?.handleExit(proc)
            }
        }
        do {
            try process.run()
        } catch {
            isStarting = false
            presentPrompt("Could not start QEMU: \(error.localizedDescription)")
            return
        }
        self.process = process
        isRunning = true
        connectDisplay(port: 5900 + display)
    }

    private func connectDisplay(port: Int) {
        let client = Windows98VNCClient()
        client.onFrame = { [weak self] image in
            Task { @MainActor in
                self?.frame = image
                self?.isStarting = false
                if self?.isRunning == true {
                    self?.statusMessage = "Windows 98 is running. Click the screen so keyboard and mouse reach the guest."
                }
            }
        }
        client.onDisconnect = { [weak self] reason in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                if let reason, self.frame == nil {
                    self.statusMessage = reason
                }
            }
        }
        vnc = client
        client.connect(host: "127.0.0.1", port: port)
    }

    private func handleExit(_ proc: Process) {
        guard process === proc else { return }
        let errText = String(data: stderrPipe?.fileHandleForReading.readDataToEndOfFile() ?? Data(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        process = nil
        vnc?.disconnect()
        vnc = nil
        isRunning = false
        isStarting = false
        frame = nil
        store.refreshStatus()
        if proc.terminationStatus != 0, let errText, !errText.isEmpty {
            statusMessage = errText
        } else {
            statusMessage = store.statusMessage
        }
    }

    private func sendQMP(_ command: String) {
        guard let qmpPort else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let fd = Self.openTCP(port: qmpPort) else { return }
            defer { close(fd) }
            _ = Self.readAvailable(fd)
            Self.write(fd, "{\"execute\":\"qmp_capabilities\"}\n")
            _ = Self.readAvailable(fd)
            Self.write(fd, "{\"execute\":\"\(command)\"}\n")
            _ = Self.readAvailable(fd)
        }
    }

    private static func openTCP(port: Int) -> Int32? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddr in
                Darwin.connect(fd, sockAddr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            close(fd)
            return nil
        }
        return fd
    }

    private static func write(_ fd: Int32, _ text: String) {
        let data = Array(text.utf8)
        data.withUnsafeBytes { buffer in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
            _ = Darwin.send(fd, base, data.count, 0)
        }
    }

    private static func readAvailable(_ fd: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let n = recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else { return "" }
        return String(bytes: buffer.prefix(n), encoding: .utf8) ?? ""
    }
}
