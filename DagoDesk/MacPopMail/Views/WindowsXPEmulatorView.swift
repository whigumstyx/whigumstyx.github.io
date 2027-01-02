import SwiftUI

/// Windows XP guest hosted by QEMU. The Systems page supplies this view.
struct WindowsXPEmulatorView: View {
    var isWorkspaceVisible: Bool

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = WindowsXPEmulatorSession()

    var body: some View {
        WorkspaceFilesLayout(kind: .windowsXP, isVisible: isWorkspaceVisible) {
            VStack(spacing: 0) {
                toolbar
                Divider()
                screen
                Divider()
                statusBar
            }
        }
        .background(appearance.windowBackground)
        .preferredColorScheme(appearance.preferredColorScheme)
        .onAppear { session.refresh() }
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible { session.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .windowsXPInstallImageChosen)) { note in
            guard let url = note.object as? URL else { return }
            session.selectInstallImage(url)
        }
        .alert("Windows XP", isPresented: promptPresented) {
            Button("OK", role: .cancel) { session.prompt = nil }
        } message: {
            Text(session.prompt ?? "")
        }
    }

    private var promptPresented: Binding<Bool> {
        Binding(
            get: { session.prompt != nil },
            set: { if !$0 { session.prompt = nil } }
        )
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Windows XP")
                    .font(appearance.uiFontHeadline)

                if session.toolsMissing {
                    Text("QEMU missing")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.red)
                } else if let name = session.tools?.displayName {
                    Text(name)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button("Choose Image…") { session.chooseISO() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.isRunning)
                    .help("Choose a Windows XP install image you already have (.iso, .img, .cdr, or .toast)")

                Button("Create Disk") { session.createDisk() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.isRunning || session.diskReady)
                    .help("Create a virtual disk in DagoDesk’s application support folder")

                Button("Start") { session.start() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.isRunning || session.toolsMissing)
                    .help("Start Windows XP")

                Button("Shut Down") { session.shutDown() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(!session.isRunning)
                    .help("Ask Windows XP to shut down")

                Button("Stop") { session.stop() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(!session.isRunning)
                    .help("Stop the emulator")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var screen: some View {
        ZStack {
            Color.black
            if session.frame != nil {
                WindowsXPEmulatorScreen(
                    frame: session.frame,
                    isActive: isWorkspaceVisible && session.phase == .running,
                    onPointer: { x, y, buttons in
                        session.sendPointer(x: x, y: y, buttons: buttons)
                    },
                    onKey: { down, keysym in
                        session.sendKey(down: down, keysym: keysym)
                    }
                )
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            if session.toolsMissing {
                Text("QEMU is not installed")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text(WindowsXPToolLocator.missingMessage)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: 520)
            } else if session.isoName == nil {
                Text("No Windows XP install media")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Choose a Windows XP install image you already have (.iso, .img, .cdr, or .toast). DagoDesk does not download Windows, install disks, or product keys.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: 520)
            } else if !session.diskReady {
                Text("No virtual disk yet")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Create a virtual disk, then start the emulator to install Windows XP onto it.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: 520)
            } else {
                Text(session.diskInstalled ? "Windows XP is installed" : "Ready to install Windows XP")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text(session.status)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: 520)
            }
        }
        .padding(24)
    }

    private var statusBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(session.status)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Text(mediaSummary)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var mediaSummary: String {
        let iso = session.isoName.map { "Image: \($0)" } ?? "Image: none"
        let disk: String
        if session.diskInstalled {
            disk = "Disk: installed"
        } else if session.diskReady {
            disk = "Disk: ready"
        } else {
            disk = "Disk: none"
        }
        return "\(iso)  ·  \(disk)"
    }
}
