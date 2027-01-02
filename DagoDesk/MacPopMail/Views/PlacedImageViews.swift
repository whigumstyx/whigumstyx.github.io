import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An image placed on a page, sheet, or message. Position is the unrotated frame.
struct PlacedImageItem: Identifiable, Equatable, Hashable, Codable {
    var id: UUID
    var imageData: Data
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Clockwise rotation in degrees.
    var rotation: Double
    var caption: String = ""
    var wrap: String = "Optimal"
    var anchor: String = "To Paragraph"
    var protectPosition = false
    var protectSize = false
    var flippedHorizontally = false
    var flippedVertically = false

    var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    enum CodingKeys: String, CodingKey {
        case id, imageData, x, y, width, height, rotation
        case caption, wrap, anchor, protectPosition, protectSize
        case flippedHorizontally, flippedVertically
    }

    init(
        id: UUID,
        imageData: Data,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        rotation: Double,
        caption: String = "",
        wrap: String = "Optimal",
        anchor: String = "To Paragraph",
        protectPosition: Bool = false,
        protectSize: Bool = false,
        flippedHorizontally: Bool = false,
        flippedVertically: Bool = false
    ) {
        self.id = id
        self.imageData = imageData
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotation = rotation
        self.caption = caption
        self.wrap = wrap
        self.anchor = anchor
        self.protectPosition = protectPosition
        self.protectSize = protectSize
        self.flippedHorizontally = flippedHorizontally
        self.flippedVertically = flippedVertically
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        imageData = try container.decode(Data.self, forKey: .imageData)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        width = try container.decode(Double.self, forKey: .width)
        height = try container.decode(Double.self, forKey: .height)
        rotation = try container.decode(Double.self, forKey: .rotation)
        caption = try container.decodeIfPresent(String.self, forKey: .caption) ?? ""
        wrap = try container.decodeIfPresent(String.self, forKey: .wrap) ?? "Optimal"
        anchor = try container.decodeIfPresent(String.self, forKey: .anchor) ?? "To Paragraph"
        protectPosition = try container.decodeIfPresent(Bool.self, forKey: .protectPosition) ?? false
        protectSize = try container.decodeIfPresent(Bool.self, forKey: .protectSize) ?? false
        flippedHorizontally = try container.decodeIfPresent(Bool.self, forKey: .flippedHorizontally) ?? false
        flippedVertically = try container.decodeIfPresent(Bool.self, forKey: .flippedVertically) ?? false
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
        let drawn = NSImage(size: box)
        drawn.lockFocus()
        let flip = NSAffineTransform()
        flip.translateX(by: flippedHorizontally ? box.width : 0, yBy: flippedVertically ? box.height : 0)
        flip.scaleX(by: flippedHorizontally ? -1 : 1, yBy: flippedVertically ? -1 : 1)
        flip.concat()
        source.draw(in: NSRect(origin: .zero, size: box), from: .zero, operation: .sourceOver, fraction: 1)
        drawn.unlockFocus()
        drawn.draw(in: NSRect(origin: .zero, size: box), from: .zero, operation: .sourceOver, fraction: 1)
        out.unlockFocus()
        return out
    }

    mutating func crop(to unit: CGRect) {
        guard let source = NSImage(data: imageData) else { return }
        let size = source.size
        let crop = CGRect(
            x: unit.minX * size.width,
            y: (1 - unit.maxY) * size.height,
            width: max(1, unit.width * size.width),
            height: max(1, unit.height * size.height)
        )
        let cropped = NSImage(size: crop.size)
        cropped.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: crop.size), from: crop, operation: .copy, fraction: 1)
        cropped.unlockFocus()
        guard let data = cropped.tiffRepresentation else { return }
        imageData = data
        width = max(28, unit.width * width)
        height = max(28, unit.height * height)
    }

    mutating func compress() {
        guard let image = NSImage(data: imageData),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.55]) else { return }
        imageData = data
    }
}

private extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/// Image copied from a right-click Cut or Copy.
enum PlacedImageClipboard {
    static var item: PlacedImageItem?
}

/// Shows placed images. Drag the picture to move it, drag an edge or corner to resize, and drag the top handle to rotate.
struct PlacedImageBoard: View {
    @Binding var images: [PlacedImageItem]
    @Binding var selectedID: UUID?
    /// Word keeps the picture’s size ratio and resizes only from a corner.
    var cornerResizeOnly: Bool = false
    var onChange: () -> Void = {}
    /// Messages pictures can be dragged out as files and double-clicked into the photo editor.
    var isFileExportable = false

    @State private var canvasSize: CGSize = .zero

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(images) { image in
                        PlacedImageEditor(
                            image: binding(for: image.id),
                            selected: selectedID == image.id,
                            cornerResizeOnly: cornerResizeOnly,
                            canvasSize: canvasSize,
                            onSelect: { selectedID = image.id },
                            onChange: onChange,
                            onCut: { cut(image.id) },
                            onCopy: { copy(image.id) },
                            onPaste: { paste() },
                            onDelete: { delete(image.id) },
                            onArrange: { arrange(image.id, $0) },
                            isFileExportable: isFileExportable,
                            onDeselect: { selectedID = nil }
                        )
                    }
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .allowsHitTesting(false)
                        .onAppear { canvasSize = geo.size }
                        .onChange(of: geo.size) { _, size in canvasSize = size }
                }
                .allowsHitTesting(false)
            }
    }

    private func copy(_ id: UUID) {
        PlacedImageClipboard.item = images.first(where: { $0.id == id })
        if isFileExportable, let item = PlacedImageClipboard.item { MessagesImageExport.copy(item) }
    }

    private func cut(_ id: UUID) {
        copy(id)
        delete(id)
    }

    private func delete(_ id: UUID) {
        images.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        onChange()
    }

    private func paste() {
        guard var item = PlacedImageClipboard.item else { return }
        item.id = UUID()
        item.x += 16
        item.y += 16
        images.append(item)
        selectedID = item.id
        onChange()
    }

    private func arrange(_ id: UUID, _ command: String) {
        guard let index = images.firstIndex(where: { $0.id == id }) else { return }
        let item = images.remove(at: index)
        switch command {
        case "Bring to Front":
            images.append(item)
        case "Bring Forward":
            images.insert(item, at: min(index + 1, images.count))
        case "Send Backward":
            images.insert(item, at: max(index - 1, 0))
        default:
            images.insert(item, at: 0)
        }
        onChange()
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
    var cornerResizeOnly: Bool
    var canvasSize: CGSize
    var onSelect: () -> Void
    var onChange: () -> Void
    var onCut: () -> Void
    var onCopy: () -> Void
    var onPaste: () -> Void
    var onDelete: () -> Void
    var onArrange: (String) -> Void
    var isFileExportable = false
    var onDeselect: () -> Void = {}

    @State private var dragStart: PlacedImageItem?
    @State private var cornerArrowShowing = false
    @State private var cropping = false
    @State private var cropStart: CGPoint?
    @State private var cropRect: CGRect?

    var body: some View {
        let frame = image.frame
        VStack(spacing: 2) {
            ZStack {
                if let nsImage = isFileExportable ? MessagesThreadImages.shared.displayImage(for: image) : NSImage(data: image.imageData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaleEffect(x: image.flippedHorizontally ? -1 : 1, y: image.flippedVertically ? -1 : 1)
                        .frame(width: frame.width, height: frame.height)
                        .opacity(image.wrap == "In Background" ? 0.45 : 1)
                }
                if selected {
                    Rectangle()
                        .strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 2)
                    handles
                } else if cornerResizeOnly {
                    cornerHoverTargets
                }
                if let cropRect {
                    Rectangle()
                        .strokeBorder(Color.white, lineWidth: 1)
                        .background(Color.black.opacity(0.15))
                        .frame(width: cropRect.width, height: cropRect.height)
                        .position(x: cropRect.midX, y: cropRect.midY)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .overlay {
                if cropping {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(cropGesture)
                }
            }
            .overlay { if isFileExportable { exportOverlay } }
            if !image.caption.isEmpty {
                Text(image.caption)
                    .font(.caption)
                    .foregroundStyle(.black)
            }
        }
        .rotationEffect(.degrees(image.rotation))
        .position(x: frame.midX, y: frame.midY)
        .gesture(moveGesture, including: cropping ? .none : .all)
        .onTapGesture { tapped() }
        .contextMenu {
            imageMenu
        }
        .onDisappear {
            if cornerArrowShowing {
                NSCursor.arrow.set()
                cornerArrowShowing = false
            }
        }
    }

    private func tapped() {
        guard isFileExportable else {
            onSelect()
            return
        }
        // The export overlay and the tap gesture can both report one click.
        guard MessagesImageExport.isNewClick() else { return }
        if PhotoEditorDoubleClick.register(image.id) {
            onSelect()
            openPhotoEditor()
        } else if selected {
            onDeselect()
        } else {
            onSelect()
        }
    }

    private func openPhotoEditor() {
        let contents = MessagesThreadImages.shared.contents(of: image)
        let binding = $image
        PhotoEditor.open(data: contents.data, name: contents.name) { data in
            guard let thumbnail = MessagesImageCodec.thumbnail(data: data, maxPixels: 800) else { return }
            var next = binding.wrappedValue
            next.imageData = thumbnail.data
            next.height = Double(CGFloat(next.width) * thumbnail.size.height / max(thumbnail.size.width, 1))
            MessagesThreadImages.shared.recordEdit(data, for: next)
            binding.wrappedValue = next
        }
    }

    private static let exportHelp = "Drag to copy this picture to a folder or the Desktop. Click to select and move it. Double-click to edit."

    @ViewBuilder
    private var exportOverlay: some View {
        if !selected {
            MessagesImageDragSource(item: image, toolTip: Self.exportHelp, onClick: { tapped() })
                .allowsHitTesting(!cropping)
                .help(Self.exportHelp)
        } else if !cropping, image.width >= 60, image.height >= 60 {
            exportGrip
        }
    }

    private var exportGrip: some View {
        Image(systemName: "arrow.up.forward.app.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.white, Color.black.opacity(0.65))
            .frame(width: 24, height: 24)
            .overlay {
                MessagesImageDragSource(
                    item: image,
                    toolTip: "Drag this picture out to a folder or the Desktop",
                    onClick: {}
                )
            }
            .help("Drag this picture out to a folder or the Desktop")
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var imageMenu: some View {
        if isFileExportable {
            Button("Open") { openPhotoEditor() }
            Button("Open in Photo Editor…") { openPhotoEditor() }
            Button("Save to Folder") {
                MessagesAttachmentFolder.shared.saveImage(item: image)
            }
            Divider()
        }
        Button("Cut", action: onCut)
        Button("Copy", action: onCopy)
        Button("Paste", action: onPaste)
            .disabled(PlacedImageClipboard.item == nil)
        Button("Delete", role: .destructive) {
            onDelete()
        }
        Divider()
        Button("Crop") {
            onSelect()
            cropping = true
        }
        Button("Edit with External Tool") { openExternally() }
        Button("Replace...") { replace() }
        Button("Compress...") {
            image.compress()
            onChange()
        }
        Menu("Protect") {
            Button(image.protectPosition ? "Position ✓" : "Position") {
                image.protectPosition.toggle()
                onChange()
            }
            Button(image.protectSize ? "Size ✓" : "Size") {
                image.protectSize.toggle()
                onChange()
            }
        }
        Button("Save...") { save() }
        Divider()
        Menu("Anchor") {
            ForEach(["To Page", "To Paragraph", "To Character", "As Character"], id: \.self) { choice in
                Button(image.anchor == choice ? "\(choice) ✓" : choice) {
                    image.anchor = choice
                    onChange()
                }
            }
        }
        Menu("Wrap") {
            ForEach(["None", "Parallel", "Optimal", "Before", "After"], id: \.self) { choice in
                Button(image.wrap == choice ? "\(choice) ✓" : choice) {
                    image.wrap = choice
                    onChange()
                }
            }
            Divider()
            ForEach(["Through", "In Background"], id: \.self) { choice in
                Button(image.wrap == choice ? "\(choice) ✓" : choice) {
                    image.wrap = choice
                    onChange()
                }
            }
            Divider()
            Button(image.wrap == "Contour" ? "Contour ✓" : "Contour") {
                image.wrap = "Contour"
                onChange()
            }
            Button("Edit Contour...") {
                image.wrap = "Contour"
                onChange()
            }
        }
        Menu("Align Objects") {
            Button("Left") { align(horizontal: 0) }
            Button("Centered") { align(horizontal: 0.5) }
            Button("Right") { align(horizontal: 1) }
            Divider()
            Button("Top") { align(vertical: 0) }
            Button("Center") { align(vertical: 0.5) }
            Button("Bottom") { align(vertical: 1) }
        }
        Menu("Arrange") {
            Button("Bring to Front") { onArrange("Bring to Front") }
            Button("Bring Forward") { onArrange("Bring Forward") }
            Button("Send Backward") { onArrange("Send Backward") }
            Button("Send to Back") { onArrange("Send to Back") }
        }
        Menu("Rotate or Flip") {
            Button("Rotate 90° Left") {
                image.rotation -= 90
                onChange()
            }
            Button("Rotate 90° Right") {
                image.rotation += 90
                onChange()
            }
            Divider()
            Button("Flip Horizontally") {
                image.flippedHorizontally.toggle()
                onChange()
            }
            Button("Flip Vertically") {
                image.flippedVertically.toggle()
                onChange()
            }
        }
        Divider()
        Button("Insert Caption...") { insertCaption() }
        Button("Properties...") { showProperties() }
    }

    private var cropGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if cropStart == nil { cropStart = value.startLocation }
                guard let cropStart else { return }
                cropRect = CGRect(
                    x: min(cropStart.x, value.location.x),
                    y: min(cropStart.y, value.location.y),
                    width: abs(value.location.x - cropStart.x),
                    height: abs(value.location.y - cropStart.y)
                )
            }
            .onEnded { _ in
                defer {
                    cropping = false
                    cropStart = nil
                    cropRect = nil
                }
                guard let cropRect, cropRect.width > 4, cropRect.height > 4, image.width > 0, image.height > 0 else { return }
                let unit = CGRect(
                    x: cropRect.minX / image.width,
                    y: cropRect.minY / image.height,
                    width: cropRect.width / image.width,
                    height: cropRect.height / image.height
                )
                let originX = image.x
                let originY = image.y
                let startWidth = image.width
                let startHeight = image.height
                image.crop(to: unit)
                image.x = originX + unit.minX * startWidth
                image.y = originY + unit.minY * startHeight
                onChange()
            }
    }

    private func align(horizontal: CGFloat? = nil, vertical: CGFloat? = nil) {
        guard !image.protectPosition else { return }
        if let horizontal {
            image.x = (canvasSize.width - image.width) * horizontal
        }
        if let vertical {
            image.y = (canvasSize.height - image.height) * vertical
        }
        onChange()
    }

    private func openExternally() {
        guard let rendered = image.renderedImage(), let data = rendered.tiffRepresentation else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DagoDesk-image-\(image.id.uuidString).tiff")
        try? data.write(to: url)
        NSWorkspace.shared.open(url)
    }

    private func replace() {
        guard let url = PlacedImagePicker.choose(), let replacement = PlacedImageItem.load(url: url, at: CGPoint(x: image.x, y: image.y)) else { return }
        image.imageData = replacement.imageData
        onChange()
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Image.png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url, let rendered = image.renderedImage() else { return }
        guard let tiff = rendered.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    private func insertCaption() {
        let alert = NSAlert()
        alert.messageText = "Insert Caption"
        let field = NSTextField(string: image.caption)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        image.caption = field.stringValue
        onChange()
    }

    private func showProperties() {
        let alert = NSAlert()
        alert.messageText = "Image Properties"
        alert.informativeText = "Width \(Int(image.width)), height \(Int(image.height)), rotation \(Int(image.rotation))°. Wrap: \(image.wrap). Anchor: \(image.anchor)."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private var handles: some View {
        ZStack(alignment: cornerResizeOnly ? .topLeading : .center) {
            if cornerResizeOnly {
                cornerHandle(.topLeading, x: 0, y: 0)
                cornerHandle(.topTrailing, x: 1, y: 0)
                cornerHandle(.bottomLeading, x: 0, y: 1)
                cornerHandle(.bottomTrailing, x: 1, y: 1)
            } else {
                handle(.topLeading, x: 0, y: 0)
                handle(.top, x: 0.5, y: 0)
                handle(.topTrailing, x: 1, y: 0)
                handle(.leading, x: 0, y: 0.5)
                handle(.trailing, x: 1, y: 0.5)
                handle(.bottomLeading, x: 0, y: 1)
                handle(.bottom, x: 0.5, y: 1)
                handle(.bottomTrailing, x: 1, y: 1)
            }
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 2))
                .frame(width: 12, height: 12)
                .position(x: image.width / 2, y: -16)
                .gesture(rotateGesture)
                .help("Drag to rotate")
        }
        .frame(width: image.width, height: image.height)
    }

    /// Corner targets stay available before the image is selected, so the resize arrow can appear on hover.
    private var cornerHoverTargets: some View {
        ZStack(alignment: .topLeading) {
            cornerHandle(.topLeading, x: 0, y: 0, showsHandle: false)
            cornerHandle(.topTrailing, x: 1, y: 0, showsHandle: false)
            cornerHandle(.bottomLeading, x: 0, y: 1, showsHandle: false)
            cornerHandle(.bottomTrailing, x: 1, y: 1, showsHandle: false)
        }
        .frame(width: image.width, height: image.height)
    }

    private func handle(_ edge: ResizeEdge, x: CGFloat, y: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 1.5))
            .frame(width: 10, height: 10)
            .position(x: image.width * x, y: image.height * y)
            .gesture(resizeGesture(edge))
    }

    private func cornerHandle(_ edge: ResizeEdge, x: CGFloat, y: CGFloat, showsHandle: Bool = true) -> some View {
        ZStack {
            Color.clear
                .frame(width: 18, height: 18)
            if showsHandle {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255), lineWidth: 1.5))
                    .frame(width: 10, height: 10)
            }
        }
        .contentShape(Rectangle())
        .offset(x: image.width * x - 9, y: image.height * y - 9)
        .onHover { hovering in
            showCornerArrow(hovering, edge: edge)
        }
        .gesture(resizeGesture(edge))
        .help("Drag the corner to resize")
    }

    private func showCornerArrow(_ hovering: Bool, edge: ResizeEdge) {
        if hovering {
            cornerArrowShowing = true
            WordImageResizeCursor.cursor(for: edge, rotation: image.rotation).set()
        } else if dragStart == nil {
            cornerArrowShowing = false
            NSCursor.arrow.set()
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                // An unselected Messages picture, or its export grip, is dragged out as a file.
                if isFileExportable, (!selected || MessagesImageDragSourceView.isPressed) { return }
                onSelect()
                if dragStart == nil { dragStart = image }
                guard let start = dragStart, !start.protectPosition else { return }
                image.x = start.x + value.translation.width
                image.y = start.y + value.translation.height
            }
            .onEnded { _ in
                let changed = dragStart.map { $0 != image } ?? false
                dragStart = nil
                if changed { onChange() }
            }
    }

    private func resizeGesture(_ edge: ResizeEdge) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if cornerResizeOnly, !cornerArrowShowing, dragStart == nil { return }
                onSelect()
                if dragStart == nil { dragStart = image }
                guard let start = dragStart, !start.protectSize else { return }
                if cornerResizeOnly {
                    WordImageResizeCursor.cursor(for: edge, rotation: start.rotation).set()
                    image = start.resizedKeepingRatio(edge: edge, translation: value.translation)
                } else {
                    image = start.resized(edge: edge, translation: value.translation)
                }
            }
            .onEnded { _ in
                let changed = dragStart.map { $0 != image } ?? false
                dragStart = nil
                if changed { onChange() }
                if cornerResizeOnly, !cornerArrowShowing {
                    NSCursor.arrow.set()
                }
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
                let changed = dragStart.map { $0 != image } ?? false
                dragStart = nil
                if changed { onChange() }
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

    /// Scales the picture from one corner and keeps the starting width-to-height ratio.
    func resizedKeepingRatio(edge: ResizeEdge, translation: CGSize) -> PlacedImageItem {
        var next = self
        guard width > 0, height > 0 else { return next }
        var proposedWidth = width
        var proposedHeight = height
        switch edge {
        case .leading, .topLeading, .bottomLeading:
            proposedWidth -= translation.width
        case .trailing, .topTrailing, .bottomTrailing:
            proposedWidth += translation.width
        default:
            break
        }
        switch edge {
        case .top, .topLeading, .topTrailing:
            proposedHeight -= translation.height
        case .bottom, .bottomLeading, .bottomTrailing:
            proposedHeight += translation.height
        default:
            break
        }
        let scaleW = proposedWidth / width
        let scaleH = proposedHeight / height
        var scale = abs(proposedWidth - width) >= abs(proposedHeight - height) ? scaleW : scaleH
        let minimum = 28 / min(width, height)
        if scale < minimum { scale = minimum }
        next.width = width * scale
        next.height = height * scale
        switch edge {
        case .leading, .topLeading, .bottomLeading:
            next.x = x + width - next.width
        default:
            next.x = x
        }
        switch edge {
        case .top, .topLeading, .topTrailing:
            next.y = y + height - next.height
        default:
            next.y = y
        }
        return next
    }
}

/// A 45-degree arrow that points away from the image corner under the pointer.
private enum WordImageResizeCursor {
    static func cursor(for edge: ResizeEdge, rotation: Double) -> NSCursor {
        let outward = outwardVector(edge)
        let radians = rotation * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        let screenX = outward.x * cosine - outward.y * sine
        let screenY = outward.x * sine + outward.y * cosine
        let angle = atan2(screenY, screenX)
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size, flipped: false) { rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            // AppKit draws with y pointing up, and the hover angle uses y pointing down.
            let drawAngle = -angle
            let tip = CGPoint(x: center.x + cos(drawAngle) * 11, y: center.y + sin(drawAngle) * 11)
            let tail = CGPoint(x: center.x - cos(drawAngle) * 7, y: center.y - sin(drawAngle) * 7)
            let left = CGPoint(
                x: tip.x - cos(drawAngle - 0.55) * 7,
                y: tip.y - sin(drawAngle - 0.55) * 7
            )
            let right = CGPoint(
                x: tip.x - cos(drawAngle + 0.55) * 7,
                y: tip.y - sin(drawAngle + 0.55) * 7
            )
            let path = NSBezierPath()
            path.move(to: tail)
            path.line(to: tip)
            path.move(to: left)
            path.line(to: tip)
            path.line(to: right)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.lineWidth = 4
            path.stroke()
            NSColor.black.setStroke()
            path.lineWidth = 2
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 14, y: 14))
    }

    private static func outwardVector(_ edge: ResizeEdge) -> CGPoint {
        switch edge {
        case .topLeading: return CGPoint(x: -1, y: -1)
        case .topTrailing: return CGPoint(x: 1, y: -1)
        case .bottomLeading: return CGPoint(x: -1, y: 1)
        case .bottomTrailing: return CGPoint(x: 1, y: 1)
        default: return CGPoint(x: 1, y: 1)
        }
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
