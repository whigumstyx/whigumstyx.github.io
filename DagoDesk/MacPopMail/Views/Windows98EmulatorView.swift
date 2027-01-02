import SwiftUI

/// Windows 98 workspace. The Systems page hosts this view.
struct Windows98EmulatorView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = Windows98EmulatorSession.shared
    @ObservedObject private var store = Windows98EmulatorSession.shared.store

    var body: some View {
        WorkspaceFilesLayout(kind: .windows98, isVisible: isWorkspaceVisible) {
            VStack(spacing: 0) {
                header
                mediaBar
                screen
            }
            .background(appearance.windowBackground)
        }
        .onAppear {
            session.refreshTools()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            session.setDisplayActive(visible && session.isRunning)
        }
        .alert("Windows 98", isPresented: $session.showsPrompt) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.promptMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Windows 98")
                .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))

            Text(session.isRunning ? "Running" : "Stopped")
                .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            if session.isStarting {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Choose Install Media…") {
                session.chooseMedia()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.isRunning)
            .help("Choose a Windows 98 ISO or disk image you already have")

            Button("Start") {
                session.start()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.isRunning || session.isStarting)
            .help("Start Windows 98")

            Button("Install from Media") {
                session.startInstall()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.isRunning || session.isStarting)
            .help("Boot the chosen install media onto the virtual disk")

            Button("Shut Down") {
                session.shutDown()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning)
            .help("Ask Windows 98 to shut down")

            Button("Stop") {
                session.stop()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning && !session.isStarting)
            .help("Stop the emulator")
        }
        .padding(.leading, 28)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
    }

    private var mediaBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(mediaLine)
                .font(appearance.uiFont)
            Text(diskLine)
                .font(appearance.uiFont)
                .foregroundStyle(.secondary)
            if let status = session.statusMessage ?? store.statusMessage {
                Text(status)
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
    }

    private var screen: some View {
        ZStack {
            Color.black
            if session.isRunning, session.frame != nil {
                Windows98ScreenView(
                    image: session.frame,
                    isActive: isWorkspaceVisible && session.isRunning,
                    onPointer: { x, y, buttons in
                        session.sendPointer(x: x, y: y, buttons: buttons)
                    },
                    onKey: { keysym, down in
                        session.sendKey(keysym: keysym, down: down)
                    }
                )
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, 36)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if let missing = session.missingToolMessage {
                Text(missing)
                    .font(appearance.uiFontHeadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
            } else if !store.hasMedia {
                Text(store.missingMediaMessage)
                    .font(appearance.uiFontHeadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
            } else if !store.hasDisk {
                Text(store.noDiskPrompt)
                    .font(appearance.uiFontHeadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
            } else {
                Text(session.statusMessage ?? "Press Start to boot Windows 98.")
                    .font(appearance.uiFontHeadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
            }
            Text("DagoDesk runs Windows 98 with QEMU. Supply your own install media.")
                .font(appearance.uiFont)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private var mediaLine: String {
        if let name = store.mediaName {
            return "Install media: \(name)"
        }
        return "Install media: none chosen"
    }

    private var diskLine: String {
        if store.hasDisk {
            return store.diskLooksInstalled
                ? "Virtual disk: \(store.diskURL.lastPathComponent) (installed)"
                : "Virtual disk: \(store.diskURL.lastPathComponent)"
        }
        return "Virtual disk: not created yet"
    }
}
