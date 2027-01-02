import AppKit
import SwiftUI

/// Windows 3.1 workspace. The user supplies install media. QEMU runs the guest and the screen is shown here.
struct Windows31EmulatorView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = Windows31Session()

    var body: some View {
        WorkspaceFilesLayout(
            kind: .windows31,
            isVisible: isWorkspaceVisible,
            onOpenFile: { url in
                session.selectMedia([url])
            }
        ) {
            VStack(spacing: 0) {
                toolbar
                statusRow
                screen
            }
            .background(appearance.windowBackground)
        }
        .onAppear {
            session.refreshTool()
            session.restoreRememberedMedia()
            session.updateIdlePrompt()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            session.setPaused(!visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            if session.isRunning {
                session.stop()
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Windows 3.1")
                .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))

            Text(session.tool?.displayName ?? "Emulator missing")
                .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Button("Choose Media…") {
                session.chooseMedia()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Choose floppy images or a CD image made from your Windows 3.1 disks")

            Button("DOS Disk…") {
                session.chooseDOSDisk()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Choose a DOS boot floppy you already have")

            Button("Start") {
                session.start()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.toolMissing || session.isRunning)
            .help("Start Windows 3.1")

            Button("Install") {
                session.start(installFromMedia: true)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.toolMissing || session.isRunning)
            .help("Boot from the chosen install media")

            if session.canChangeFloppy {
                Button("Next Disk") {
                    session.nextFloppy()
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .help("Insert the next floppy image")
            }

            Button("Shut Down") {
                session.shutDown()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning)
            .help("Ask Windows 3.1 to shut down")

            Button("Stop") {
                session.stop()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning)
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

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(mediaLabel)
                Text(diskLabel)
                if session.isRunning {
                    Text(session.isPaused ? "Paused" : "Running")
                }
                Spacer(minLength: 0)
            }
            if !session.statusMessage.isEmpty {
                Text(session.statusMessage)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(appearance.uiFont)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
    }

    private var screen: some View {
        Group {
            if session.toolMissing {
                messagePanel(session.promptMessage.isEmpty ? Windows31Support.missingToolMessage() : session.promptMessage)
            } else if session.isRunning, let port = session.vncPort {
                Windows31VNCView(port: port, isActive: isWorkspaceVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .padding(.leading, 36)
            } else {
                messagePanel(session.promptMessage)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messagePanel(_ text: String) -> some View {
        VStack(spacing: 12) {
            Text(text)
                .font(appearance.uiFont)
                .multilineTextAlignment(.center)
            if !session.toolMissing && session.media == nil && !session.diskInstalled {
                Button("Choose Media…") {
                    session.chooseMedia()
                }
                .buttonStyle(EmulatorBarButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var mediaLabel: String {
        if let media = session.media {
            return "Media: \(media.displayName)"
        }
        return "Media: none chosen"
    }

    private var diskLabel: String {
        "Disk: \(session.diskURL.lastPathComponent)"
    }
}
