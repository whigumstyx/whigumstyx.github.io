import AppKit
import Combine
import Darwin
import Foundation

enum UbuntuSessionPhase: String {
    case idle
    case preparing
    case downloading
    case running
    case stopping
}

/// Owns the QEMU process, virtual disk, ISO, and VNC display for Ubuntu.
@MainActor
final class UbuntuEmulatorSession: ObservableObject {
    @Published var phase: UbuntuSessionPhase = .idle
    @Published var qemuMissing = false
    @Published var statusMessage = "Choose or download an Ubuntu ISO, then start the installer."
    @Published var errorMessage: String?
    @Published var frame: CGImage?
    @Published var downloadProgress: Double?
    @Published var isoName: String?
    @Published var installed = false
    @Published var usingInstaller = true
    @Published var qemuSummary = ""
    @Published var architectureLabel = UbuntuGuestArchitecture.current.displayName

    let vnc = UbuntuVNCClient()

    private var qemu: UbuntuQEMUInstallation?
    private var process: Process?
    private var vncPort: UInt16 = 0
    private var qmpPort: UInt16 = 0
    private var downloadTask: URLSessionDownloadTask?
    private var stderrPipe: Pipe?
    private var collectedError = ""

    var isRunning: Bool { phase == .running }

    init() {
        restore()
        vnc.onFrame = { [weak self] image in
            Task { @MainActor in
                self?.frame = image
            }
        }
        vnc.onStatus = { [weak self] message in
            Task { @MainActor in
                if self?.phase == .running {
                    self?.statusMessage = message
                }
            }
        }
        refreshQEMUStatus()
    }

    func restore() {
        let state = UbuntuISOStore.shared.load()
        installed = state.installed
        isoName = state.isoFileName
        usingInstaller = !state.installed
        if qemuMissing {
            statusMessage = UbuntuQEMURuntimeError.missingQEMU.localizedDescription
        } else if installed {
            statusMessage = "Ubuntu is installed on the virtual disk. Start boots that system."
        } else if isoName != nil {
            statusMessage = "Install image ready. Start boots the Ubuntu installer onto the virtual disk."
        }
    }

    func refreshQEMUStatus() {
        Task.detached {
            let result = Result { try UbuntuQEMURuntime.locate() }
            await MainActor.run {
                switch result {
                case .success(let found):
                    self.qemu = found
                    self.qemuMissing = false
                    let accel = found.usedHypervisor ? "Hypervisor" : "software emulation"
                    self.qemuSummary = "\(found.systemBinary.lastPathComponent) · \(accel)"
                    if self.errorMessage == UbuntuQEMURuntimeError.missingQEMU.localizedDescription {
                        self.errorMessage = nil
                    }
                    self.restore()
                case .failure(let error):
                    self.qemu = nil
                    self.qemuMissing = true
                    self.qemuSummary = ""
                    self.errorMessage = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    func chooseISO() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedFileTypes = ["iso", "ISO", "img", "IMG"]
        panel.message = "Choose an Ubuntu install image (.iso or .img)"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.adoptISO(url)
            }
        }
    }

    func adoptISO(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext == "iso" || ext == "img" else {
            errorMessage = "Choose an Ubuntu install image ending in .iso or .img."
            return
        }
        statusMessage = "Copying \(url.lastPathComponent)…"
        Task.detached {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let result = Result { try UbuntuISOStore.shared.rememberISO(copiedFrom: url) }
            await MainActor.run {
                switch result {
                case .success(let state):
                    self.isoName = state.isoFileName
                    self.errorMessage = nil
                    self.statusMessage = "Using \(url.lastPathComponent). Start boots the Ubuntu installer."
                case .failure(let error):
                    self.errorMessage = "Could not copy the Ubuntu install image into DagoDesk. \(error.localizedDescription)"
                }
            }
        }
    }

    func downloadOfficialISO() {
        let arch = UbuntuGuestArchitecture.current
        let url = arch.ubuntuISOURL
        guard UbuntuOfficialISO.isOfficial(url) else {
            errorMessage = "The Ubuntu download address is not an official Ubuntu host."
            return
        }
        phase = .downloading
        downloadProgress = 0
        statusMessage = "Downloading the official Ubuntu \(arch.displayName) desktop ISO…"
        errorMessage = nil
        let task = URLSession.shared.downloadTask(with: url) { [weak self] temp, response, error in
            let kept: URL?
            if let temp {
                let hold = FileManager.default.temporaryDirectory.appendingPathComponent("ubuntu-iso-\(UUID().uuidString).iso")
                try? FileManager.default.copyItem(at: temp, to: hold)
                kept = hold
            } else {
                kept = nil
            }
            Task { @MainActor in
                self?.finishDownload(temp: kept, response: response, error: error, expectedName: arch.ubuntuISOFileName, checksum: arch.ubuntuISOSHA256)
            }
        }
        downloadTask = task
        task.resume()
        observeDownload(task)
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadProgress = nil
        phase = .idle
        statusMessage = "Ubuntu ISO download cancelled."
    }

    func start(forceInstaller: Bool = false) {
        guard phase == .idle || phase == .preparing else { return }
        phase = .preparing
        errorMessage = nil
        statusMessage = "Preparing the Ubuntu virtual machine…"
        let existing = qemu
        Task.detached {
            do {
                let found = try existing ?? UbuntuQEMURuntime.locate()
                try UbuntuISOStore.shared.ensureDisk(using: found)
                try UbuntuISOStore.shared.ensureFirmwareVars(from: found)
                let state = UbuntuISOStore.shared.load()
                let bootInstaller = forceInstaller || !state.installed
                let iso = UbuntuISOStore.shared.isoURL(from: state)
                await MainActor.run {
                    self.qemu = found
                    self.qemuMissing = false
                    if bootInstaller && iso == nil {
                        self.phase = .idle
                        self.errorMessage = "Choose or download an Ubuntu install image before installing."
                        self.statusMessage = self.errorMessage ?? ""
                        return
                    }
                    self.usingInstaller = bootInstaller
                    do {
                        try self.launch(qemu: found, bootInstaller: bootInstaller, iso: iso)
                    } catch {
                        self.phase = .idle
                        self.errorMessage = error.localizedDescription
                        self.statusMessage = "The Ubuntu emulator did not start."
                    }
                }
            } catch {
                await MainActor.run {
                    self.phase = .idle
                    self.qemuMissing = (error as? UbuntuQEMURuntimeError).map {
                        if case .missingQEMU = $0 { return true }
                        return false
                    } ?? false
                    self.errorMessage = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    func shutdown() {
        guard phase == .running || process != nil else { return }
        phase = .stopping
        statusMessage = "Shutting down Ubuntu…"
        sendQMP("{\"execute\":\"system_powerdown\"}\n")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.forceStopIfNeeded()
        }
    }

    func stop() {
        guard process != nil || phase == .running else { return }
        phase = .stopping
        statusMessage = "Stopping the emulator…"
        sendQMP("{\"execute\":\"quit\"}\n")
        process?.terminate()
        finishStop()
    }

    func markInstalled() {
        UbuntuISOStore.shared.setInstalled(true)
        installed = true
        usingInstaller = false
        statusMessage = "Ubuntu is marked installed. The next start boots the virtual disk."
    }

    func bootInstallerAgain() {
        UbuntuISOStore.shared.setInstalled(false)
        installed = false
        start(forceInstaller: true)
    }

    private func launch(qemu: UbuntuQEMUInstallation, bootInstaller: Bool, iso: URL?) throws {
        guard let vncPort = Self.freePort(), let qmpPort = Self.freePort() else {
            throw UbuntuQEMURuntimeError.launchFailed("Could not reserve local ports for the emulator display.")
        }
        self.vncPort = vncPort
        self.qmpPort = qmpPort
        let display = Int(vncPort) - 5900
        let accel = qemu.usedHypervisor ? "hvf" : "tcg"
        let cpu = qemu.usedHypervisor ? "host" : (UbuntuGuestArchitecture.current == .arm64 ? "max" : "qemu64")
        let memory = guestMemoryMegabytes()
        var arguments: [String] = [
            "-L", qemu.dataDirectory.path,
            "-name", "DagoDesk Ubuntu",
            "-machine", UbuntuGuestArchitecture.current == .arm64 ? "virt,accel=\(accel)" : "q35,accel=\(accel)",
            "-cpu", cpu,
            "-smp", "4",
            "-m", "\(memory)",
            "-drive", "if=pflash,format=raw,unit=0,readonly=on,file=\(qemu.firmwareCode.path)",
            "-drive", "if=pflash,format=raw,unit=1,file=\(UbuntuISOStore.shared.firmwareVarsURL.path)",
            "-device", "virtio-gpu-pci",
            "-device", "qemu-xhci,id=xhci",
            "-device", "usb-kbd,bus=xhci.0",
            "-device", "usb-tablet,bus=xhci.0",
            "-netdev", "user,id=net0",
            "-device", "virtio-net-pci,netdev=net0",
            "-drive", "if=none,id=drive0,file=\(UbuntuISOStore.shared.diskURL.path),format=qcow2",
            "-device", "virtio-blk-pci,drive=drive0,bootindex=\(bootInstaller ? 1 : 0)",
            "-display", "none",
            "-vnc", "127.0.0.1:\(display)",
            "-qmp", "tcp:127.0.0.1:\(qmpPort),server,nowait",
            "-monitor", "none",
            "-k", "en-us"
        ]
        if bootInstaller, let iso {
            arguments += [
                "-drive", "if=none,id=cd0,file=\(iso.path),media=cdrom,readonly=on",
                "-device", "virtio-scsi-pci,id=scsi0",
                "-device", "scsi-cd,bus=scsi0.0,drive=cd0,bootindex=0"
            ]
        }
        if UbuntuGuestArchitecture.current == .x86_64 {
            arguments += ["-device", "virtio-rng-pci"]
        }

        let process = Process()
        process.executableURL = qemu.systemBinary
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["QEMU_AUDIO_DRV"] = "none"
        if qemu.stagedForSandbox {
            let lib = qemu.systemBinary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib")
            environment["DYLD_LIBRARY_PATH"] = lib.path
            environment["DYLD_FALLBACK_LIBRARY_PATH"] = lib.path
        }
        process.environment = environment
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        stderrPipe = err
        collectedError = ""
        err.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in
                self?.collectedError.append(text)
            }
        }
        process.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                self?.handleExit(finished)
            }
        }
        do {
            try process.run()
        } catch {
            throw UbuntuQEMURuntimeError.launchFailed("QEMU could not start. \(error.localizedDescription)")
        }
        self.process = process
        phase = .running
        statusMessage = bootInstaller
            ? "Ubuntu installer is starting. Click the screen to use the keyboard and mouse."
            : "Ubuntu is starting from the virtual disk."
        vnc.connect(port: vncPort)
        sendQMP("{\"execute\":\"qmp_capabilities\"}\n")
    }

    private func handleExit(_ finished: Process) {
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        vnc.disconnect()
        process = nil
        frame = nil
        UbuntuISOStore.shared.markInstalledIfDiskGrew()
        let state = UbuntuISOStore.shared.load()
        installed = state.installed
        if phase != .stopping, finished.terminationStatus != 0 {
            let detail = collectedError.trimmingCharacters(in: .whitespacesAndNewlines)
            errorMessage = detail.isEmpty ? "QEMU exited with status \(finished.terminationStatus)." : detail
        }
        phase = .idle
        if installed {
            statusMessage = "Ubuntu stopped. Start boots the installed system from the virtual disk."
        } else if isoName != nil {
            statusMessage = "Emulator stopped. Start boots the Ubuntu installer again."
        }
    }

    private func forceStopIfNeeded() {
        guard phase == .stopping else { return }
        sendQMP("{\"execute\":\"quit\"}\n")
        process?.terminate()
        finishStop()
    }

    private func finishStop() {
        vnc.disconnect()
        if process?.isRunning == true {
            process?.terminate()
        }
    }

    private func sendQMP(_ command: String) {
        guard qmpPort != 0 else { return }
        let port = qmpPort
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<25 {
                if Self.writeQMP(command, port: port) { return }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    private static func writeQMP(_ command: String, port: UInt16) -> Bool {
        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, "127.0.0.1" as CFString, UInt32(port), &readStream, &writeStream)
        guard let write = writeStream?.takeRetainedValue() else { return false }
        let output = write as OutputStream
        output.open()
        let deadline = Date().addingTimeInterval(0.4)
        while output.streamStatus == .opening || output.streamStatus == .notOpen {
            if Date() > deadline {
                output.close()
                readStream?.takeRetainedValue()
                return false
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard output.streamStatus == .open else {
            output.close()
            readStream?.takeRetainedValue()
            return false
        }
        let data = Data(command.utf8)
        let wrote = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return output.write(base, maxLength: data.count)
        }
        output.close()
        readStream?.takeRetainedValue()
        return wrote == data.count
    }

    private func finishDownload(temp: URL?, response: URLResponse?, error: Error?, expectedName: String, checksum: String) {
        downloadTask = nil
        downloadProgress = nil
        phase = .idle
        if let error {
            if (error as NSError).code == NSURLErrorCancelled { return }
            errorMessage = "The Ubuntu ISO download failed. \(error.localizedDescription)"
            statusMessage = errorMessage ?? ""
            return
        }
        if let http = response as? HTTPURLResponse, let host = http.url?.host, !UbuntuOfficialISO.isOfficial(http.url ?? URL(fileURLWithPath: "/")) {
            errorMessage = "The download redirected away from official Ubuntu hosts (\(host))."
            return
        }
        guard let temp else {
            errorMessage = "The Ubuntu ISO download did not produce a file."
            return
        }
        let destination = UbuntuISOStore.shared.isoFolder.appendingPathComponent(expectedName)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: temp, to: destination)
            try UbuntuISOStore.shared.verifyOfficialChecksum(of: destination, expected: checksum)
            var state = UbuntuISOStore.shared.load()
            state.isoFileName = expectedName
            state.isoOriginalPath = destination.path
            UbuntuISOStore.shared.save(state)
            isoName = expectedName
            statusMessage = "Downloaded the official Ubuntu desktop ISO."
        } catch {
            errorMessage = error.localizedDescription
            try? FileManager.default.removeItem(at: destination)
        }
    }

    private func observeDownload(_ task: URLSessionDownloadTask) {
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, self.downloadTask === task else {
                    timer.invalidate()
                    return
                }
                if task.countOfBytesExpectedToReceive > 0 {
                    self.downloadProgress = Double(task.countOfBytesReceived) / Double(task.countOfBytesExpectedToReceive)
                }
            }
        }
    }

    private func guestMemoryMegabytes() -> Int {
        let host = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)
        return min(4096, max(2048, host / 3))
    }

    private static func freePort() -> UInt16? {
        let socketFD = socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else { return nil }
        defer { close(socketFD) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(socketFD, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return nil }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(socketFD, sockaddrPointer, &len)
            }
        }
        guard nameResult == 0 else { return nil }
        return UInt16(bigEndian: addr.sin_port)
    }
}
