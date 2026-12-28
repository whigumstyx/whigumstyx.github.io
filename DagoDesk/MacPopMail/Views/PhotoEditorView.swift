import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// Opens DagoDesk’s photo editor window for any picture.
@MainActor
enum PhotoEditor {
    private static var windows: [NSWindow] = []

    static func owns(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return windows.contains { $0 === window || $0 === window.sheetParent }
    }

    static func open(data: Data, name: String, onApply: ((Data) -> Void)? = nil) {
        guard let image = MessagesImageCodec.cgImage(data: data, maxPixels: 4096) else { return }
        windows.removeAll { !$0.isVisible && !$0.isMiniaturized }
        if let existing = windows.first(where: { $0.title == name }) {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = name
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 440)
        let close: () -> Void = { [weak window] in window?.close() }
        let small = max(image.width, image.height) > 1200 ? MessagesImageCodec.cgImage(data: data, maxPixels: 1200) : nil
        let editor = PhotoEditorView(original: image, previewSource: small ?? image, name: name, onApply: onApply, onClose: close)
        let controller = NSHostingController(rootView: editor)
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 760, height: 580))
        window.center()
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Notices a double-click on the same picture even when the first click changes its view.
@MainActor
enum PhotoEditorDoubleClick {
    private static var lastID: AnyHashable?
    private static var lastTime: TimeInterval = 0

    static func register(_ id: AnyHashable) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if lastID == id, now - lastTime <= NSEvent.doubleClickInterval {
            lastID = nil
            return true
        }
        lastID = id
        lastTime = now
        return false
    }
}

private struct PhotoEdits: Equatable {
    var quarterTurns = 0
    var flipHorizontal = false
    var flipVertical = false
    /// Part of the turned picture to keep, in unit coordinates from the top left.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0
}

private enum PhotoEditRenderer {
    private static let context = CIContext()

    static func render(_ original: CGImage, _ edits: PhotoEdits, cropped: Bool = true) -> CGImage? {
        var image = CIImage(cgImage: original)
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        image = image.oriented(orientations[((edits.quarterTurns % 4) + 4) % 4])
        if edits.flipHorizontal { image = image.oriented(.upMirrored) }
        if edits.flipVertical { image = image.oriented(.downMirrored) }
        if edits.brightness != 0 || edits.contrast != 1 || edits.saturation != 1 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: edits.brightness,
                kCIInputContrastKey: edits.contrast,
                kCIInputSaturationKey: edits.saturation
            ])
        }
        let extent = image.extent
        var area = extent
        if cropped {
            let crop = edits.crop
            area = CGRect(
                x: extent.minX + crop.minX * extent.width,
                y: extent.maxY - crop.maxY * extent.height,
                width: crop.width * extent.width,
                height: crop.height * extent.height
            ).integral.intersection(extent)
        }
        return context.createCGImage(image, from: area)
    }
}

struct PhotoEditorView: View {
    let original: CGImage
    let previewSource: CGImage
    let name: String
    var onApply: ((Data) -> Void)?
    var onClose: () -> Void

    @State private var edits = PhotoEdits()
    @State private var shown: NSImage?
    @State private var cropping = false
    @State private var cropStart: CGPoint?
    @State private var selectedCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var status = ""
    @State private var saveAsJPEG = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            canvas
            Divider()
            adjustments
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            let lower = name.lowercased()
            saveAsJPEG = [".jpg", ".jpeg", ".heic", ".heif"].contains { lower.hasSuffix($0) }
            refresh()
        }
        .onChange(of: edits) { _, _ in refresh() }
        .onChange(of: cropping) { _, _ in refresh() }
    }

    private func refresh() {
        guard let image = PhotoEditRenderer.render(previewSource, edits, cropped: !cropping) else { return }
        shown = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { turn(-1) } label: { Image(systemName: "rotate.left") }
                .help("Rotate left")
            Button { turn(1) } label: { Image(systemName: "rotate.right") }
                .help("Rotate right")
            Button { flip { $0.flipHorizontal.toggle() } } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                .help("Flip horizontally")
            Button { flip { $0.flipVertical.toggle() } } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
                .help("Flip vertically")
            Divider().frame(height: 18)
            if cropping {
                Button("Apply Crop") {
                    edits.crop = selectedCrop
                    cropping = false
                }
                Button("Cancel Crop") { cropping = false }
            } else {
                Button("Crop") {
                    selectedCrop = edits.crop
                    cropping = true
                }
            }
            Spacer(minLength: 0)
            Button("Reset") {
                cropping = false
                edits = PhotoEdits()
            }
            .disabled(edits == PhotoEdits() && !cropping)
        }
        .padding(10)
    }

    private func turn(_ amount: Int) {
        flip { $0.quarterTurns += amount }
    }

    private func flip(_ change: (inout PhotoEdits) -> Void) {
        var next = edits
        change(&next)
        edits = next
        edits.crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        selectedCrop = edits.crop
    }

    private var canvas: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.85)
                if let shown {
                    let box = fitted(shown.size, in: CGSize(width: geo.size.width - 24, height: geo.size.height - 24))
                    Image(nsImage: shown)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: box.width, height: box.height)
                        .overlay { if cropping { cropOverlay(box) } }
                }
            }
        }
    }

    private func fitted(_ size: CGSize, in space: CGSize) -> CGSize {
        let scale = max(0.001, min(space.width / max(size.width, 1), space.height / max(size.height, 1)))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func cropOverlay(_ box: CGSize) -> some View {
        let rect = CGRect(
            x: selectedCrop.minX * box.width,
            y: selectedCrop.minY * box.height,
            width: selectedCrop.width * box.width,
            height: selectedCrop.height * box.height
        )
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: box))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
            Color.clear
                .contentShape(Rectangle())
                .gesture(cropGesture(box))
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
    }

    private func cropGesture(_ box: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = cropStart ?? unitPoint(value.startLocation, box)
                cropStart = start
                let end = unitPoint(value.location, box)
                let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
                if rect.width > 0.02, rect.height > 0.02 { selectedCrop = rect }
            }
            .onEnded { _ in cropStart = nil }
    }

    private func unitPoint(_ point: CGPoint, _ box: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x / max(box.width, 1))), y: min(1, max(0, point.y / max(box.height, 1))))
    }

    private var adjustments: some View {
        HStack(spacing: 16) {
            slider("Brightness", $edits.brightness, -0.5...0.5)
            slider("Contrast", $edits.contrast, 0.5...1.5)
            slider("Saturation", $edits.saturation, 0...2)
        }
        .padding(10)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Slider(value: value, in: range)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(cropping ? "Drag across the picture to choose the part to keep." : status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Picker("Format", selection: $saveAsJPEG) {
                Text("PNG").tag(false)
                Text("JPEG").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
            if onApply != nil {
                Button("Update in DagoDesk", action: apply)
            }
            Button("Save As…", action: save)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
        }
        .padding(10)
    }

    private func opaque(_ image: CGImage) -> CGImage {
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    private func rendered() -> CGImage? {
        var current = edits
        if cropping { current.crop = selectedCrop }
        return PhotoEditRenderer.render(original, current)
    }

    private func apply() {
        guard let image = rendered(), let encoded = MessagesImageCodec.encode(image) else { return }
        onApply?(encoded.data)
        status = "Updated in DagoDesk."
    }

    private func save() {
        guard let image = rendered() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [saveAsJPEG ? UTType.jpeg : UTType.png]
        panel.nameFieldStringValue = MessagesImageCodec.fileName(name, extension: saveAsJPEG ? "jpg" : "png")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let source = saveAsJPEG ? opaque(image) : image
        guard let encoded = MessagesImageCodec.encode(source, lossy: saveAsJPEG) else {
            status = "The picture could not be saved."
            return
        }
        do {
            try encoded.data.write(to: url, options: .atomic)
            status = "Saved \(url.lastPathComponent)."
        } catch {
            status = error.localizedDescription
        }
    }
}
