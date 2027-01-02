import SwiftUI

/// Linux virtual machine that installs Ubuntu onto a DagoDesk virtual disk.
struct UbuntuEmulatorView: View {
    var isWorkspaceVisible: Bool

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = UbuntuEmulatorSession()

    var body: some View {
        WorkspaceFilesLayout(kind: .ubuntu, isVisible: isWorkspaceVisible) {
            VStack(spacing: 0) {
                toolbar
                if session.qemuMissing {
                    missingQEMU
                } else {
                    setupBar
                    screen
                }
            }
        }
        .background(appearance.windowBackground)
        .onAppear {
            session.refreshQEMUStatus()
            session.restore()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible {
                session.refreshQEMUStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ubuntuInstallImageChosen)) { note in
            guard let url = note.object as? URL else { return }
            session.adoptISO(url)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Ubuntu")
                .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))

            Text("Linux · \(session.architectureLabel)")
                .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                .foregroundStyle(.secondary)

            if !session.qemuSummary.isEmpty {
                Text(session.qemuSummary)
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if session.phase == .preparing || session.phase == .downloading {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Start") {
                session.start()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.qemuMissing || session.isRunning || session.phase == .downloading || session.phase == .preparing)
            .help(session.installed ? "Start the installed Ubuntu system" : "Start the Ubuntu installer")

            Button("Shut Down") {
                session.shutdown()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning)
            .help("Ask Ubuntu to shut down")

            Button("Stop") {
                session.stop()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.isRunning && session.phase != .stopping)
            .help("Stop the emulator immediately")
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

    private var setupBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Choose ISO…") {
                    session.chooseISO()
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.isRunning || session.phase == .downloading)
                .help("Choose an Ubuntu install image you already have (.iso or .img)")

                Button("Download Ubuntu ISO") {
                    session.downloadOfficialISO()
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.isRunning || session.phase == .downloading)

                if session.phase == .downloading {
                    Button("Cancel Download") {
                        session.cancelDownload()
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                }

                if session.installed {
                    Button("Boot Installed Ubuntu") {
                        session.start()
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.isRunning)

                    Button("Reinstall from ISO") {
                        session.bootInstallerAgain()
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.isRunning)
                } else if session.isRunning {
                    Button("Ubuntu Is Installed") {
                        session.markInstalled()
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                }

                Spacer(minLength: 0)
            }

            if let iso = session.isoName {
                Text("Install image: \(iso)")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No Ubuntu install image yet. Choose an .iso or .img you already have, or download the official desktop ISO.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }

            Text(session.statusMessage)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)

            if let error = session.errorMessage, !session.qemuMissing {
                Text(error)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            if let progress = session.downloadProgress {
                ProgressView(value: progress)
                Text("\(Int(progress * 100))%")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var missingQEMU: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text("QEMU is missing")
                .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 6, weight: .semibold))
            Text("DagoDesk needs QEMU to run the Ubuntu virtual machine. Install it with Homebrew, then return to this view.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            if let error = session.errorMessage {
                Text(error)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.red)
                    .frame(maxWidth: 520)
                    .textSelection(.enabled)
            }
            Text("brew install qemu")
                .font(.system(.body, design: .monospaced))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Button("Check Again") {
                session.refreshQEMUStatus()
                session.restore()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var screen: some View {
        ZStack {
            Color.black
            if session.isRunning || session.frame != nil {
                UbuntuVNCDisplay(
                    image: session.frame,
                    isRunning: session.isRunning,
                    isWorkspaceVisible: isWorkspaceVisible,
                    client: session.vnc
                )
            } else {
                VStack(spacing: 8) {
                    Text(session.installed ? "Installed Ubuntu is ready to start." : "The Ubuntu installer screen appears here.")
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Keyboard and mouse go to Ubuntu while the emulator is running.")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
