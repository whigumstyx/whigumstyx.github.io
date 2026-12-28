import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Reads, shrinks, and converts pictures used by Messages.
enum MessagesImageCodec {
    struct Encoded {
        var data: Data
        var ext: String
    }

    struct Thumbnail {
        var data: Data
        var size: CGSize
    }

    static func isImageExtension(_ ext: String) -> Bool {
        let lower = ext.lowercased()
        guard !lower.isEmpty else { return false }
        if ["png", "jpg", "jpeg", "jfif", "gif", "tif", "tiff", "heic", "heif", "heics", "bmp", "webp", "avif"].contains(lower) {
            return true
        }
        return UTType(filenameExtension: lower)?.conforms(to: .image) == true
    }

    static func isImage(at url: URL) -> Bool {
        isImageExtension(url.pathExtension)
    }

    static func type(of data: Data) -> UTType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier),
              type.conforms(to: .image) else { return nil }
        return type
    }

    /// Keeps common formats as they are and turns the rest into PNG or JPEG.
    static func outgoing(_ data: Data) -> Encoded? {
        guard let type = type(of: data) else { return nil }
        if type == .gif { return Encoded(data: data, ext: "gif") }
        if type == .png { return Encoded(data: data, ext: "png") }
        if type == .jpeg { return Encoded(data: data, ext: "jpg") }
        if type == .heic || type == .heif { return Encoded(data: data, ext: type.preferredFilenameExtension ?? "heic") }
        guard let image = cgImage(data: data, maxPixels: 8192) else { return nil }
        return encode(image, lossy: type == .webP)
    }

    static func encode(_ image: CGImage, lossy: Bool = false) -> Encoded? {
        let type: UTType = lossy ? .jpeg : .png
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Encoded(data: out as Data, ext: lossy ? "jpg" : "png")
    }

    static func cgImage(data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return cgImage(source: source, maxPixels: maxPixels)
    }

    static func cgImage(url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return cgImage(source: source, maxPixels: maxPixels)
    }

    private static func cgImage(source: CGImageSource, maxPixels: Int) -> CGImage? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        return image
    }

    static func thumbnail(data: Data, maxPixels: Int) -> Thumbnail? {
        cgImage(data: data, maxPixels: maxPixels).flatMap(thumbnail(from:))
    }

    static func thumbnail(url: URL, maxPixels: Int) -> Thumbnail? {
        cgImage(url: url, maxPixels: maxPixels).flatMap(thumbnail(from:))
    }

    private static func thumbnail(from image: CGImage) -> Thumbnail? {
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = true
        default: opaque = false
        }
        guard let encoded = encode(image, lossy: opaque) else { return nil }
        return Thumbnail(data: encoded.data, size: CGSize(width: image.width, height: image.height))
    }

    static func fileName(_ name: String?, extension ext: String) -> String {
        let base = ((name ?? "") as NSString).lastPathComponent
        var stem = (base as NSString).deletingPathExtension
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.isEmpty || stem.hasPrefix(".") { stem = "Image" }
        return String(stem.prefix(80)) + "." + ext
    }
}

/// Thread pictures decoded once and remembered with the file they came from.
final class MessagesThreadImages: @unchecked Sendable {
    static let shared = MessagesThreadImages()

    private struct Entry {
        var item: PlacedImageItem
        var url: URL
        var name: String
        var modified: Date
        var edited: Data? = nil
    }

    private let lock = NSLock()
    private var byPath: [String: Entry] = [:]
    private var byID: [UUID: Entry] = [:]
    private var decoded: [UUID: (data: Data, image: NSImage)] = [:]

    func displayImage(for item: PlacedImageItem) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = decoded[item.id], hit.data == item.imageData { return hit.image }
        guard let image = NSImage(data: item.imageData) else { return nil }
        if decoded.count > 400 { decoded = [:] }
        decoded[item.id] = (item.imageData, image)
        return image
    }

    func item(for url: URL, name: String, requireImageType: Bool) -> PlacedImageItem? {
        let path = url.path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let modified = attributes?[.modificationDate] as? Date ?? .distantPast
        lock.lock()
        let cached = byPath[path]
        lock.unlock()
        if let cached, cached.modified == modified { return cached.item }

        if requireImageType {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let identifier = CGImageSourceGetType(source) as String?,
                  UTType(identifier)?.conforms(to: .image) == true else { return nil }
        }
        guard let thumbnail = MessagesImageCodec.thumbnail(url: url, maxPixels: 800) else { return nil }
        let scale = min(180 / thumbnail.size.width, 240 / thumbnail.size.height, 1)
        let item = PlacedImageItem(
            id: cached?.item.id ?? UUID(),
            imageData: thumbnail.data,
            x: 0,
            y: 0,
            width: Double(max(28, thumbnail.size.width * scale)),
            height: Double(max(28, thumbnail.size.height * scale)),
            rotation: 0
        )
        let entry = Entry(item: item, url: url, name: name.isEmpty ? url.lastPathComponent : name, modified: modified)
        lock.lock()
        if byPath.count > 1000 {
            byPath = [:]
            byID = [:]
        }
        byPath[path] = entry
        byID[item.id] = entry
        lock.unlock()
        return item
    }

    /// Remembers the full-size result of an edit whose thumbnail is now shown.
    func recordEdit(_ data: Data, for item: PlacedImageItem) {
        lock.lock()
        defer { lock.unlock() }
        var entry = byID[item.id] ?? Entry(item: item, url: URL(fileURLWithPath: "/"), name: "Image", modified: .distantPast)
        entry.item = item
        entry.edited = data
        byID[item.id] = entry
    }

    /// The original file when the picture is unchanged, otherwise the edited picture.
    func contents(of item: PlacedImageItem) -> (data: Data, name: String) {
        lock.lock()
        let entry = byID[item.id]
        lock.unlock()
        let fallback = entry?.name ?? "Image"
        if let entry, entry.item.imageData == item.imageData, let edited = entry.edited,
           let encoded = MessagesImageCodec.outgoing(edited) {
            return (encoded.data, MessagesImageCodec.fileName(fallback, extension: encoded.ext))
        }
        if let entry, entry.edited == nil, entry.item.imageData == item.imageData, let data = try? Data(contentsOf: entry.url) {
            let ext = entry.url.pathExtension.isEmpty
                ? (MessagesImageCodec.type(of: data)?.preferredFilenameExtension ?? "png")
                : entry.url.pathExtension
            return (data, MessagesImageCodec.fileName(fallback, extension: ext))
        }
        guard let encoded = MessagesImageCodec.outgoing(item.imageData) else {
            return (item.imageData, MessagesImageCodec.fileName(fallback, extension: "tiff"))
        }
        return (encoded.data, MessagesImageCodec.fileName(fallback, extension: encoded.ext))
    }
}
