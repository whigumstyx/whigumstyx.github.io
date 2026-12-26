import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Session for editing / replacing a contact photo inside a squircle mask.
struct ContactPhotoEditSession: Identifiable {
    let id = UUID()
    let contactID: UUID
    let image: NSImage
    let title: String
}

/// Shared loader for Finder / pasteboard images dropped onto contact avatars.
enum ContactImageDrop {
    static let contentTypes: [UTType] = [.fileURL, .image, .png, .jpeg, .tiff, .heic]

    static func loadImage(from providers: [NSItemProvider], completion: @escaping (NSImage?) -> Void) {
        guard let provider = providers.first else {
            completion(nil)
            return
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let image: NSImage?
                if let url = item as? URL {
                    image = imageFromFileURL(url)
                } else if let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) {
                    image = imageFromFileURL(url)
                } else {
                    image = nil
                }
                DispatchQueue.main.async { completion(image) }
            }
            return
        }

        if provider.canLoadObject(ofClass: NSImage.self) {
            provider.loadObject(ofClass: NSImage.self) { object, _ in
                let image = object as? NSImage
                DispatchQueue.main.async {
                    completion(image?.isValid == true ? image : nil)
                }
            }
            return
        }

        let imageTypes = [UTType.image, .png, .jpeg, .tiff, .heic].map(\.identifier)
        guard let type = imageTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
            completion(nil)
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            let image = data.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async {
                completion(image?.isValid == true ? image : nil)
            }
        }
    }

    static func imageFromFileURL(_ url: URL) -> NSImage? {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        guard let image = NSImage(contentsOf: url), image.isValid else { return nil }
        return image
    }
}

/// Drag to pan and scale to fit a photo into the rounded-square avatar mask, then save.
struct ContactPhotoEditorView: View {
    let sourceImage: NSImage
    var title: String = "Contact photo"
    var onSave: (NSImage) -> Void
    var onCancel: () -> Void

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragOrigin: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1

    private let maskSize: CGFloat = 240
    private let outputSize: CGFloat = 256
    private let minScale: CGFloat = 1
    private let maxScale: CGFloat = 4

    /// Matches `ContactAvatarView` continuous corner (~22% of side).
    private var maskShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: maskSize * 0.22, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text("Drag to reposition. Use the slider or pinch to resize into the rounded square.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: maskSize + 48, height: maskSize + 48)

                imageLayer
                    .frame(width: maskSize, height: maskSize)
                    .clipShape(maskShape)
                    .overlay(maskShape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                    .gesture(panGesture)
                    .gesture(magnificationGesture)
                    .contentShape(maskShape)
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                Text("Size")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { scale },
                        set: { scale = clampScale($0); clampOffset() }
                    ),
                    in: minScale...maxScale
                )
                Button("Reset") {
                    scale = 1
                    offset = .zero
                    dragOrigin = .zero
                }
                .controlSize(.small)
            }

            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button("Save Photo") {
                    if let cropped = ContactPhotoCrop.render(
                        image: sourceImage,
                        maskSize: maskSize,
                        scale: liveScale,
                        offset: offset,
                        outputSize: outputSize
                    ) {
                        onSave(cropped)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            scale = 1
            offset = .zero
            dragOrigin = .zero
        }
    }

    private var liveScale: CGFloat {
        clampScale(scale * pinchScale)
    }

    private var imageLayer: some View {
        let fitted = ContactPhotoCrop.fittedSize(for: sourceImage.size, maskSize: maskSize)
        let drawSize = CGSize(
            width: fitted.width * liveScale,
            height: fitted.height * liveScale
        )
        return Image(nsImage: sourceImage)
            .resizable()
            .interpolation(.high)
            .frame(width: drawSize.width, height: drawSize.height)
            .offset(offset)
            .frame(width: maskSize, height: maskSize)
            .clipped()
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: dragOrigin.width + value.translation.width,
                    height: dragOrigin.height + value.translation.height
                )
                clampOffset()
            }
            .onEnded { _ in
                dragOrigin = offset
                clampOffset()
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .updating($pinchScale) { value, state, _ in
                state = value
            }
            .onEnded { value in
                scale = clampScale(scale * value)
                clampOffset()
            }
    }

    private func clampScale(_ value: CGFloat) -> CGFloat {
        min(max(value, minScale), maxScale)
    }

    /// Keep the circle covered by the image as much as possible.
    private func clampOffset() {
        let fitted = ContactPhotoCrop.fittedSize(for: sourceImage.size, maskSize: maskSize)
        let drawWidth = fitted.width * liveScale
        let drawHeight = fitted.height * liveScale
        let maxX = max(0, (drawWidth - maskSize) / 2)
        let maxY = max(0, (drawHeight - maskSize) / 2)
        offset = CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
        dragOrigin = offset
    }
}

enum ContactPhotoCrop {
    /// Size that covers the circular mask (scaledToFill at scale 1).
    static func fittedSize(for imageSize: CGSize, maskSize: CGFloat) -> CGSize {
        let width = max(imageSize.width, 1)
        let height = max(imageSize.height, 1)
        let cover = max(maskSize / width, maskSize / height)
        return CGSize(width: width * cover, height: height * cover)
    }

    /// Renders the visible circular crop into a square bitmap.
    static func render(
        image: NSImage,
        maskSize: CGFloat,
        scale: CGFloat,
        offset: CGSize,
        outputSize: CGFloat
    ) -> NSImage? {
        let fitted = fittedSize(for: image.size, maskSize: maskSize)
        let drawWidth = fitted.width * scale
        let drawHeight = fitted.height * scale
        let pixel = max(1, Int(outputSize.rounded()))
        let factor = CGFloat(pixel) / maskSize

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixel,
            pixelsHigh: pixel,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        let rect = NSRect(x: 0, y: 0, width: pixel, height: pixel)
        // Square crop — ContactAvatarView clips to a continuous rounded square.
        NSColor.white.setFill()
        rect.fill()

        let dest = NSRect(
            x: ((maskSize - drawWidth) / 2 + offset.width) * factor,
            y: ((maskSize - drawHeight) / 2 + offset.height) * factor,
            width: drawWidth * factor,
            height: drawHeight * factor
        )
        image.draw(
            in: dest,
            from: NSRect(origin: .zero, size: image.size),
            operation: .copy,
            fraction: 1,
            respectFlipped: false,
            hints: [.interpolation: NSNumber(value: Int(NSImageInterpolation.high.rawValue))]
        )

        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: NSSize(width: pixel, height: pixel))
        result.addRepresentation(rep)
        return result
    }
}
