import AppKit
import SwiftUI

/// Remembered folder for saving pictures and files from a Messages conversation.
@MainActor
final class MessagesAttachmentFolder: ObservableObject {
    static let shared = MessagesAttachmentFolder()

    @Published private(set) var folderURL: URL?

    private var accessedURL: URL?
    private let bookmarkKey = "dagodesk.messages.attachmentFolderBookmark"

    var folderName: String {
        folderURL?.lastPathComponent ?? "No folder chosen"
    }

    var folderPath: String {
        folderURL?.path ?? ""
    }

    private init() {}

    func restore() {
        guard folderURL == nil else { return }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        rememberFolder(url)
        if stale, let refreshed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
        }
    }

    @discardableResult
    func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder where conversation attachments are saved"
        if let folderURL {
            panel.directoryURL = folderURL
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        rememberFolder(url)
        return url
    }

    func rememberFolder(_ url: URL) {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let folder = (exists && isDirectory.boolValue) || url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        if folderURL?.standardizedFileURL == folder.standardizedFileURL { return }
        accessedURL?.stopAccessingSecurityScopedResource()
        if folder.startAccessingSecurityScopedResource() {
            accessedURL = folder
        } else {
            accessedURL = nil
        }
        folderURL = folder
        if let data = try? folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    @discardableResult
    func saveFile(url source: URL, name: String) -> URL? {
        guard let folder = ensureFolder() else { return nil }
        MessagesStore.beginMessagesFileAccess()
        let accessedSource = source.startAccessingSecurityScopedResource()
        defer { if accessedSource { source.stopAccessingSecurityScopedResource() } }
        let fileName = Self.sanitizedFileName(name, fallbackURL: source)
        let destination = Self.availableURL(in: folder, name: fileName)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            MessagesStore.shared.noteStatus("Saved \(destination.lastPathComponent) in \(folder.lastPathComponent).")
            return destination
        } catch {
            presentSaveError(fileName: fileName, folder: folder, error: error)
            return nil
        }
    }

    @discardableResult
    func saveImage(item: PlacedImageItem) -> URL? {
        let contents = MessagesThreadImages.shared.contents(of: item)
        return saveData(contents.data, name: contents.name)
    }

    @discardableResult
    func saveData(_ data: Data, name: String) -> URL? {
        guard let folder = ensureFolder() else { return nil }
        let fileName = Self.sanitizedFileName(name, fallbackURL: nil)
        let destination = Self.availableURL(in: folder, name: fileName)
        do {
            try data.write(to: destination, options: .withoutOverwriting)
            MessagesStore.shared.noteStatus("Saved \(destination.lastPathComponent) in \(folder.lastPathComponent).")
            return destination
        } catch {
            presentSaveError(fileName: fileName, folder: folder, error: error)
            return nil
        }
    }

    private func ensureFolder() -> URL? {
        if let folderURL { return folderURL }
        return chooseFolder()
    }

    private func presentSaveError(fileName: String, folder: URL, error: Error) {
        let alert = NSAlert()
        alert.messageText = "\(fileName) could not be saved in \(folder.lastPathComponent)."
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    static func sanitizedFileName(_ name: String, fallbackURL: URL?) -> String {
        var fileName = (name as NSString).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if fileName.isEmpty || fileName == "/" || fileName.hasPrefix("."), let fallbackURL {
            fileName = fallbackURL.lastPathComponent
        }
        if (fileName as NSString).pathExtension.isEmpty, let ext = fallbackURL?.pathExtension, !ext.isEmpty {
            fileName += ".\(ext)"
        }
        if fileName.isEmpty { fileName = "Attachment" }
        return fileName
    }

    static func availableURL(in folder: URL, name: String) -> URL {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            if ext.isEmpty {
                candidate = folder.appendingPathComponent("\(stem) \(number)")
            } else {
                candidate = folder.appendingPathComponent("\(stem) \(number).\(ext)")
            }
            number += 1
        }
        return candidate
    }
}