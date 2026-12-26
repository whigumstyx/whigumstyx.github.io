import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An image placed on a page, sheet, or message. Position is the unrotated frame.
struct PlacedImageItem: Identifiable, Equatable, Codable {
    var id: UUID
    var imageData: Data
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Clockwise rotation in degrees.
    var rotation: Double

    var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    static func make(from image: NSImage, at origin: CGPoint, maxSide: CGFloat = 220) -> PlacedImageItem? {
        guard let data = image.tiffRepresentation ?? image.pngData() else { return nil }
        let size = image.size
        let longest = max(size.width, size.height, 1)
        let scale = min(1, maxSide / longest)
        return PlacedImageItem(
            id: UUID(),
            imageData: data,
            x: origin.x,
            y: origin.y,
            width: max(28, size.width * scale),
            height: max(28, size.height * scale),
            rotation: 0
        )
    }

    static func load(url: URL, at origin: CGPoint) -> PlacedImageItem? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let image = NSImage(contentsOf: url) else { return nil }
        return make(from: image, at: origin)
    }

    static func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "heif", "bmp", "webp"].contains(ext) {
            return true
        }
        return UTType(filenameExtension: ext)?.conforms(to: .image) == true
    }

    /// Writes a rotated and resized copy for sending or stamping.
    func renderedImage() -> NSImage? {
        guard let source = NSImage(data: imageData) else { return nil }
        let radians = CGFloat(rotation) * .pi / 180
        let box = CGSize(width: width, height: height)
        let out = NSImage(size: box)
        out.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: box).fill()
        let transform = NSAffineTransform()
        transform.translateX(by: box.width / 2, yBy: box.height / 2)
        transform.rotate(byRadians: radians)
        transform.translateX(by: -box.width / 2, yBy: -box.height / 2)
        transform.concat()
        source.draw(in: NSRect(origin: .zero, size: box), from: .zero, operation: .sourceOver, fraction: 1)
        out.unlockFocus()
        return out
    }
}

private extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/// Shows placed images. Drag the picture to move it, drag an edge or corner to resize, and drag the top handle to rotate.
struct PlacedImageBoard: View {
    @Binding var images: [PlacedImageItem]
    @Binding var selectedID: UUID?
    var onChange: () -> Void = {}

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(images) { image in
                PlacedImageEditor(
                    image: binding(for: image.id),
                    selected: selectedID == image.id,
                    onSelect: { selectedID = image.id },
                    onChange: onChange
                )
            }
        }
    }

    private func binding(for id: UUID) -> Binding<PlacedImageItem> {
        Binding(
            get: { images.first(where: { $0.id == id }) ?? PlacedImageItem(id: id, imageData: Data(), x: 0, y: 0, width: 28, height: 28, rotation: 0) },
            set: { next in
                guard let index = images.firstIndex(where: { $0.id == id }) else { return }
                images[index] = next
            }
        )
    }
}

private struct PlacedImageEditor: View {
    @Binding var image: PlacedImageItem
    var selected: Bool
    var onSelect: () -> Void
    var onChange: () -> Void

    @State private var dragStart: PlacedImageItem?

    var body: some View {
        let frame = image.frame
        ZStack {
            if let nsImage = NSImage(data: image.imageData) {
                Image(nsImage: nsImage)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
            }
            if selected {
                Rectangle()
                    .strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 2)
                handles
            }
        }
        .frame(width: frame.width, height: frame.height)
        .rotationEffect(.degrees(image.rotation))
        .position(x: frame.midX, y: frame.midY)
        .gesture(moveGesture)
        .onTapGesture { onSelect() }
    }

    private var handles: some View {
        ZStack {
            handle(.topLeading, x: 0, y: 0)
            handle(.top, x: 0.5, y: 0)
            handle(.topTrailing, x: 1, y: 0)
            handle(.leading, x: 0, y: 0.5)
            handle(.trailing, x: 1, y: 0.5)
            handle(.bottomLeading, x: 0, y: 1)
            handle(.bottom, x: 0.5, y: 1)
            handle(.bottomTrailing, x: 1, y: 1)
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 2))
                .frame(width: 12, height: 12)
                .position(x: image.width / 2, y: -16)
                .gesture(rotateGesture)
                .help("Drag to rotate")
        }
    }

    private func handle(_ edge: ResizeEdge, x: CGFloat, y: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 1.5))
            .frame(width: 10, height: 10)
            .position(x: image.width * x, y: image.height * y)
            .gesture(resizeGesture(edge))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                onSelect()
                if dragStart == nil { dragStart = image }
                guard let start = dragStart else { return }
                image.x = start.x + value.translation.width
                image.y = start.y + value.translation.height
            }
            .onEnded { _ in
                dragStart = nil
                onChange()
            }
    }

    private func resizeGesture(_ edge: ResizeEdge) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                onSelect()
                if dragStart == nil { dragStart = image }
                guard let start = dragStart else { return }
                image = start.resized(edge: edge, translation: value.translation)
            }
            .onEnded { _ in
                dragStart = nil
                onChange()
            }
    }

    private var rotateGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                onSelect()
                if dragStart == nil { dragStart = image }
                guard let start = dragStart else { return }
                let center = CGPoint(x: start.frame.midX, y: start.frame.midY)
                let point = CGPoint(
                    x: start.frame.midX + value.translation.width,
                    y: start.frame.minY - 16 + value.translation.height
                )
                let angle = atan2(point.x - center.x, center.y - point.y) * 180 / .pi
                image.rotation = angle
            }
            .onEnded { _ in
                dragStart = nil
                onChange()
            }
    }
}

enum ResizeEdge {
    case topLeading, top, topTrailing, leading, trailing, bottomLeading, bottom, bottomTrailing
}

private extension PlacedImageItem {
    func resized(edge: ResizeEdge, translation: CGSize) -> PlacedImageItem {
        var next = self
        let dx = translation.width
        let dy = translation.height
        switch edge {
        case .leading, .topLeading, .bottomLeading:
            next.x += dx
            next.width -= dx
        case .trailing, .topTrailing, .bottomTrailing:
            next.width += dx
        default:
            break
        }
        switch edge {
        case .top, .topLeading, .topTrailing:
            next.y += dy
            next.height -= dy
        case .bottom, .bottomLeading, .bottomTrailing:
            next.height += dy
        default:
            break
        }
        if next.width < 28 {
            if edge == .leading || edge == .topLeading || edge == .bottomLeading {
                next.x -= 28 - next.width
            }
            next.width = 28
        }
        if next.height < 28 {
            if edge == .top || edge == .topLeading || edge == .topTrailing {
                next.y -= 28 - next.height
            }
            next.height = 28
        }
        return next
    }
}

/// Chooses one image file.
enum PlacedImagePicker {
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .gif, .heic, .bmp, .webP]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an image"
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
