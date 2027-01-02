import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Which DagoDesk program opens a file.
enum DagoDeskFileProgram: String {
    case video = "Video"
    case audio = "Audio"
    case photo = "Photo"
    case pdf = "PDF"
    case documents = "Documents"
}

/// Routes files into Video, Audio, Photo, PDF, DagoDocs, or DagoDigits.
@MainActor
enum DagoDeskFileOpening {
    static let attachmentType = NSPasteboard.PasteboardType(UTType.dagomailAttachment.identifier)

    static let draggedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType("public.file-url"),
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        attachmentType,
        MessagesImageExport.markerType,
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "mpeg", "mpg", "webm",
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "wav", "aiff", "aif", "m4a", "aac", "caf", "flac", "ogg", "wma",
    ]

    /// The program that already opens this file, if DagoDesk has one.
    static func program(for url: URL) -> DagoDeskFileProgram? {
        guard url.isFileURL else { return nil }
        if PDFOpening.isPDFFile(url) { return .pdf }
        let ext = url.pathExtension.lowercased()
        if OfficeFileKind.sheetExtensions.contains(ext) { return .documents }
        if OfficeFileKind.wordExtensions.contains(ext) { return .documents }
        if ext == PhotoImageIO.projectExtension || MessagesImageCodec.isImageExtension(ext) || PlacedImageItem.isImageFile(url) {
            return .photo
        }
        if ext == VideoProjectFile.projectExtension || videoExtensions.contains(ext) { return .video }
        if ext == AudioProjectFile.projectExtension || audioExtensions.contains(ext) { return .audio }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) { return .video }
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .image) { return .photo }
            if type.conforms(to: .pdf) { return .pdf }
        }
        return nil
    }

    static func canOpen(_ url: URL, in program: DagoDeskFileProgram) -> Bool {
        self.program(for: url) == program
    }

    /// Opens the file in its matching program and switches to that tab.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let program = program(for: url) else { return false }
        return open(url, in: program)
    }

    /// Opens the file only when that program is the one that handles it.
    @discardableResult
    static func open(_ url: URL, in program: DagoDeskFileProgram) -> Bool {
        guard canOpen(url, in: program) else { return false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        switch program {
        case .video:
            guard VideoProjectStore.shared.openOrImport(url) else { return false }
            NotificationCenter.default.post(name: .dagoMailOpenVideoEditor, object: nil)
            return true
        case .audio:
            guard AudioProjectStore.shared.openOrImport(url) else { return false }
            NotificationCenter.default.post(name: .dagoMailOpenAudioEditor, object: nil)
            return true
        case .photo:
            let before = Set(PhotoSession.shared.documents.map(\.id))
            PhotoSession.shared.open(url)
            guard PhotoSession.shared.documents.contains(where: { !before.contains($0.id) }) else { return false }
            NotificationCenter.default.post(name: .dagoDeskOpenPhotoEditor, object: nil)
            return true
        case .pdf:
            return PDFOpening.open(url)
        case .documents:
            return OfficeOpening.open(url)
        }
    }

    static func isCalendarDrag(_ pasteboard: NSPasteboard) -> Bool {
        MessagesCalendarDrop.isCalendarDrag(pasteboard)
    }

    /// True when this drag carries a file a top tab might open.
    static func isFileDrag(_ pasteboard: NSPasteboard) -> Bool {
        if isCalendarDrag(pasteboard) { return false }
        if MailMessagesDrag.isMailDrag(pasteboard) { return false }
        if pasteboard.types?.contains(attachmentType) == true { return true }
        if MessagesImageExport.isExport(pasteboard) { return true }
        return !EmulatorROMDrop.fileURLs(from: pasteboard).isEmpty
    }

    /// True when at least one dragged file belongs on that program tab.
    static func canDrop(_ pasteboard: NSPasteboard, on program: DagoDeskFileProgram) -> Bool {
        guard isFileDrag(pasteboard) else { return false }
        return urls(from: pasteboard).contains { canOpen($0, in: program) }
    }

    /// Opens every matching file on that tab. Files of another type stay closed.
    @discardableResult
    static func openDropped(_ pasteboard: NSPasteboard, on program: DagoDeskFileProgram) -> Bool {
        let matching = urls(from: pasteboard).filter { canOpen($0, in: program) }
        guard !matching.isEmpty else { return false }
        var opened = false
        for url in matching {
            if open(url, in: program) { opened = true }
        }
        return opened
    }

    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        var urls = EmulatorROMDrop.fileURLs(from: pasteboard)
        if urls.isEmpty, let attachment = mailAttachment(from: pasteboard),
           let url = attachment.temporaryFileURL() {
            urls.append(url)
        }
        return urls
    }

    private static func mailAttachment(from pasteboard: NSPasteboard) -> MailAttachment? {
        guard let data = pasteboard.data(forType: attachmentType) else { return nil }
        if let attachment = try? JSONDecoder().decode(MailAttachment.self, from: data) {
            return attachment
        }
        return try? PropertyListDecoder().decode(MailAttachment.self, from: data)
    }
}

private struct DagoDeskFileTabDropTarget: ViewModifier {
    let program: DagoDeskFileProgram?
    let inset: CGFloat
    let onHoverMatch: () -> Void
    let onDrop: (NSPasteboard) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if let program {
                    MailMessagesDropCatcher(
                        accepts: { DagoDeskFileOpening.canDrop($0, on: program) },
                        types: DagoDeskFileOpening.draggedTypes,
                        onTargeted: { hovering in
                            targeted = hovering
                            if hovering { onHoverMatch() }
                        },
                        onDrop: onDrop
                    )
                    .padding(.horizontal, inset)
                }
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .background(Color.accentColor.opacity(0.1))
                        .padding(.horizontal, inset)
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// Opens a matching file dropped on a program top tab.
    func dagoDeskFileTabDrop(
        program: DagoDeskFileProgram?,
        inset: CGFloat = 0,
        onHoverMatch: @escaping () -> Void = {},
        onDrop: @escaping (NSPasteboard) -> Bool
    ) -> some View {
        modifier(
            DagoDeskFileTabDropTarget(
                program: program,
                inset: inset,
                onHoverMatch: onHoverMatch,
                onDrop: onDrop
            )
        )
    }
}
