import Foundation
import UniformTypeIdentifiers
import CoreTransferable

/// A file attached to a mail message (non-inline preferred for viewing).
struct MailAttachment: Identifiable, Codable, Hashable, Transferable {
    var id: UUID
    var filename: String
    var mimeType: String
    var byteCount: Int
    var isInline: Bool
    /// Base64 payload for opening / saving locally.
    var contentBase64: String

    init(
        id: UUID = UUID(),
        filename: String,
        mimeType: String,
        byteCount: Int? = nil,
        isInline: Bool = false,
        contentBase64: String
    ) {
        self.id = id
        self.filename = filename.isEmpty ? "attachment" : filename
        self.mimeType = mimeType.isEmpty ? "application/octet-stream" : mimeType
        self.byteCount = byteCount ?? Data(base64Encoded: contentBase64)?.count ?? 0
        self.isInline = isInline
        self.contentBase64 = contentBase64
    }

    var data: Data? {
        Data(base64Encoded: contentBase64, options: [.ignoreUnknownCharacters])
    }

    var displaySize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(byteCount))
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .dagomailAttachment)
    }

    /// Writes payload to a temp file for open / save / Finder-style drops.
    func temporaryFileURL() -> URL? {
        guard let data else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoMailAttachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = filename.replacingOccurrences(of: "/", with: "_")
        let url = dir.appendingPathComponent("\(id.uuidString)-\(safeName)")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
