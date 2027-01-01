import SwiftUI

/// Paste a media link, choose audio or video, and save the file in the remembered folder.
struct MediaDownloadView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = MediaDownloadSession.shared
    @ObservedObject private var store = MediaDownloadStore.shared

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    linkField
                    kindPicker
                    if session.showsFormatChoices {
                        formatPickers
                    }
                    folderRow
                    actionRow
                    progressBlock
                    ytDlpNote
                    recentsList
                }
                .padding(20)
                .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .background(appearance.windowBackground)
        .onAppear {
            store.refreshListings()
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)
            Text("Download")
                .font(appearance.uiFontHeadline)
            Text("Audio and video")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Media link")
                .font(appearance.uiFontHeadline)
            TextField("Paste a media link", text: $session.link)
                .textFieldStyle(.roundedBorder)
                .font(appearance.uiFont)
                .disabled(session.isDownloading)
        }
    }

    private var kindPicker: some View {
        Picker("Save as", selection: $session.kind) {
            ForEach(MediaDownloadKind.downloadTabCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .disabled(session.isDownloading)
        .frame(maxWidth: 280)
    }

    private var formatPickers: some View {
        HStack(spacing: 16) {
            Picker("Format", selection: formatBinding) {
                ForEach(session.formatChoices, id: \.id) { choice in
                    Text(choice.title).tag(choice.id)
                }
            }
            .frame(maxWidth: 220)
            if session.kind == .video {
                Picker("Quality", selection: $session.videoQuality) {
                    ForEach(session.qualityChoices, id: \.id) { choice in
                        Text(choice.title).tag(choice.id)
                    }
                }
                .frame(maxWidth: 220)
            }
        }
        .disabled(session.isDownloading)
    }

    private var formatBinding: Binding<String> {
        Binding(
            get: { session.selectedFormat },
            set: { session.selectedFormat = $0 }
        )
    }

    private var folderRow: some View {
        let folder = store.folder(for: session.kind)
        return HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .foregroundStyle(appearance.mailboxIconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.kind == .audio ? "Audio folder" : "Video folder")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                Text(folder.path)
                    .font(appearance.uiFont)
                    .lineLimit(2)
                    .help(folder.path)
            }
            Spacer(minLength: 0)
            Button("Folder…") { store.chooseFolder(for: session.kind) }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.isDownloading)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button("Download") { session.start() }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.isDownloading)
            if session.isDownloading {
                Button("Cancel") { session.cancel() }
                    .buttonStyle(EmulatorBarButtonStyle())
            }
        }
    }

    private var progressBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.isDownloading {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    if let percent = session.percent {
                        ProgressView(value: percent)
                            .frame(maxWidth: 240)
                        Text(session.percentLabel ?? "")
                            .font(appearance.uiFont)
                            .monospacedDigit()
                    } else {
                        Text(session.statusMessage ?? "Downloading…")
                            .font(appearance.uiFont)
                    }
                }
            }
            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFont)
                    .foregroundStyle(session.lastError == nil ? Color.secondary : Color.red)
                    .textSelection(.enabled)
            }
            if let file = session.lastFile {
                Text(file.path)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var ytDlpNote: some View {
        Text("Page links use the official yt-dlp release, run with the Python and ffmpeg stored in DagoDesk. If yt-dlp is not ready yet, DagoDesk downloads it and shows progress while it is prepared, then reuses it on later downloads. If separate video and audio streams cannot be joined, a playable single-file format is saved and named on this page. Direct media files such as mp3, m4a, wav, mp4, and mov can be downloaded without yt-dlp. Copy-protected streams are not downloaded.")
            .font(appearance.uiFontCaption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var recentsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent downloads")
                .font(appearance.uiFontHeadline)
            if store.recents.isEmpty {
                Text("No downloads yet.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.recents) { record in
                    recentRow(record)
                }
            }
        }
    }

    private func recentRow(_ record: MediaDownloadRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: record.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(record.succeeded ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.succeeded ? record.fileName : (record.error ?? "Download failed"))
                    .font(appearance.uiFont)
                    .lineLimit(2)
                Text(record.source)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
