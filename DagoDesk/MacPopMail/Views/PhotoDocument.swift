import AppKit
import CoreVideo
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Tools

enum PhotoTool: String, CaseIterable, Identifiable {
    case rectangleSelect = "Rectangle Select"
    case ellipseSelect = "Ellipse Select"
    case lasso = "Free Select"
    case fuzzySelect = "Fuzzy Select"
    case crop = "Crop"
    case move = "Move"
    case rotate = "Rotate"
    case scale = "Scale"
    case flip = "Flip"
    case bucket = "Bucket Fill"
    case gradient = "Gradient"
    case pencil = "Pencil"
    case brush = "Paintbrush"
    case eraser = "Eraser"
    case clone = "Clone"
    case picker = "Color Picker"
    case text = "Text"
    case zoom = "Zoom"
    case hand = "Pan"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .rectangleSelect: return "rectangle.dashed"
        case .ellipseSelect: return "circle.dashed"
        case .lasso: return "lasso"
        case .fuzzySelect: return "wand.and.stars"
        case .crop: return "crop"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: return "rotate.right"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .flip: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .bucket: return "drop.fill"
        case .gradient: return "square.filled.on.square"
        case .pencil: return "pencil"
        case .brush: return "paintbrush.pointed.fill"
        case .eraser: return "eraser.fill"
        case .clone: return "seal.fill"
        case .picker: return "eyedropper"
        case .text: return "textformat"
        case .zoom: return "magnifyingglass"
        case .hand: return "hand.raised.fill"
        }
    }

    var key: Character {
        switch self {
        case .rectangleSelect: return "r"
        case .ellipseSelect: return "e"
        case .lasso: return "f"
        case .fuzzySelect: return "u"
        case .crop: return "k"
        case .move: return "m"
        case .rotate: return "o"
        case .scale: return "s"
        case .flip: return "i"
        case .bucket: return "b"
        case .gradient: return "g"
        case .pencil: return "n"
        case .brush: return "p"
        case .eraser: return "a"
        case .clone: return "c"
        case .picker: return "j"
        case .text: return "t"
        case .zoom: return "z"
        case .hand: return "h"
        }
    }

    var isSelection: Bool { [.rectangleSelect, .ellipseSelect, .lasso, .fuzzySelect].contains(self) }
    var isPaint: Bool { [.pencil, .brush, .eraser, .clone].contains(self) }

    var hint: String {
        switch self {
        case .rectangleSelect, .ellipseSelect: return "Drag to select. Shift adds, Option subtracts."
        case .lasso: return "Drag around an area to select it. Shift adds, Option subtracts."
        case .fuzzySelect: return "Click to select a similar color. Shift adds, Option subtracts."
        case .crop: return "Drag a crop box, then press Return."
        case .move: return "Drag to move the selected layer. Drag a corner square to resize it or a curved arrow to rotate it."
        case .rotate: return "Drag to rotate the active layer, then press Return."
        case .scale: return "Drag to scale the active layer, then press Return."
        case .flip: return "Click to flip the active layer."
        case .bucket: return "Click to fill an area."
        case .gradient: return "Drag from the start to the end of the gradient."
        case .pencil, .brush, .eraser: return "Drag to paint. Shift-click draws a straight line."
        case .clone: return "Command-click to choose the source, then drag to paint."
        case .picker: return "Click to pick the foreground color. Option-click picks the background."
        case .text: return "Click to place a text box or edit existing text. Drag its top strip to move it and its squares to resize it."
        case .zoom: return "Click to zoom in. Option-click to zoom out."
        case .hand: return "Drag to pan, or scroll."
        }
    }
}

struct PhotoBrushPreset: Identifiable {
    let id = UUID()
    let name: String
    let size: Double
    let hardness: Double
    let square: Bool

    static let all: [PhotoBrushPreset] = [
        PhotoBrushPreset(name: "Hard 005", size: 5, hardness: 1, square: false),
        PhotoBrushPreset(name: "Hard 020", size: 20, hardness: 0.9, square: false),
        PhotoBrushPreset(name: "Hard 050", size: 50, hardness: 0.9, square: false),
        PhotoBrushPreset(name: "Soft 025", size: 25, hardness: 0.3, square: false),
        PhotoBrushPreset(name: "Soft 075", size: 75, hardness: 0.1, square: false),
        PhotoBrushPreset(name: "Soft 150", size: 150, hardness: 0, square: false),
        PhotoBrushPreset(name: "Block 010", size: 10, hardness: 1, square: true),
        PhotoBrushPreset(name: "Block 040", size: 40, hardness: 0.8, square: true)
    ]
}

struct PhotoToolOptions: Equatable {
    var selectionMode = PhotoSelectionMode.replace
    var feather = 0.0
    var threshold = 15.0
    var sampleMerged = true
    var fillWholeSelection = false
    var brushSize = 20.0
    var hardness = 0.8
    var squareBrush = false
    var opacity = 1.0
    var useBackground = false
    var radialGradient = false
    var gradientToTransparent = false
    var flipVertical = false
    var pickBackground = false
    var keepAspect = true
    var movePickedLayer = false
    var fontName = "Helvetica"
    var fontSize = 48.0
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
}

struct PhotoModifiers {
    var shift = false
    var option = false
    var command = false
}

// MARK: - Image conversion

enum PhotoImageIO {
    static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    static let maxImportSide = 4096
    static let projectExtension = "ddphoto"
    static let projectType = UTType(exportedAs: "com.whigumstyx.MacPopMail.photo-project", conformingTo: .data)

    static func cgImage(_ raster: PhotoRaster) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(raster.pixels) as CFData) else { return nil }
        return CGImage(width: raster.width, height: raster.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: raster.width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func raster(_ image: CGImage) -> PhotoRaster {
        var raster = PhotoRaster(width: image.width, height: image.height)
        draw(into: &raster) { context in
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return raster
    }

    static func draw(into raster: inout PhotoRaster, _ body: (CGContext) -> Void) {
        let w = raster.width, h = raster.height
        raster.pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: space, bitmapInfo: bitmapInfo) else { return }
            body(context)
        }
    }

    static func blendMode(_ mode: PhotoBlendMode) -> CGBlendMode {
        switch mode {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .darken: return .darken
        case .lighten: return .lighten
        case .difference: return .difference
        case .addition: return .plusLighter
        }
    }

    static func shows(_ layer: PhotoLayer) -> Bool {
        layer.visible && layer.opacity > 0 && (layer.fill > 0 || layer.effect.enabled)
    }

    /// Drop shadow or outer glow, padded around the layer. Nil when the effect is off.
    static func effectRaster(for layer: PhotoLayer) -> (raster: PhotoRaster, x: Int, y: Int)? {
        guard layer.effect.enabled, let image = cgImage(layer.raster) else { return nil }
        let effect = layer.effect
        let radius = max(0.5, effect.radius)
        let ox = effect.kind == .dropShadow ? effect.offsetX : 0
        let oy = effect.kind == .dropShadow ? effect.offsetY : 0
        let pad = Int(ceil(radius * 2.5 + max(abs(ox), abs(oy)))) + 2
        let w = layer.raster.width + pad * 2
        let h = layer.raster.height + pad * 2
        guard PhotoRaster.isValidSize(w, h) else { return nil }
        var out = PhotoRaster(width: w, height: h)
        let color = nsColor(effect.color).withAlphaComponent(CGFloat(PhotoMath.clamp(effect.opacity, 0, 1))).cgColor
        draw(into: &out) { context in
            let rect = CGRect(x: pad, y: pad, width: layer.raster.width, height: layer.raster.height)
            context.setShadow(offset: CGSize(width: ox, height: -oy), blur: CGFloat(radius), color: color)
            context.draw(image, in: rect)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setBlendMode(.destinationOut)
            context.draw(image, in: rect)
        }
        return (out, layer.x - pad, layer.y - pad)
    }

    /// Combines layers with the same blending the canvas shows.
    static func composite(_ layers: [PhotoLayer], width: Int, height: Int) -> PhotoRaster {
        let visible = layers.filter(shows)
        if visible.count == 1, let only = visible.first, only.x == 0, only.y == 0,
           only.raster.width == width, only.raster.height == height, only.opacity >= 1,
           only.fill >= 1, !only.effect.enabled {
            return only.raster
        }
        var out = PhotoRaster(width: width, height: height)
        draw(into: &out) { context in
            for layer in visible {
                if let effect = effectRaster(for: layer), let image = cgImage(effect.raster) {
                    context.setAlpha(CGFloat(layer.opacity))
                    context.setBlendMode(.normal)
                    let y = height - effect.y - effect.raster.height
                    context.draw(image, in: CGRect(x: effect.x, y: y, width: effect.raster.width, height: effect.raster.height))
                }
                guard layer.fill > 0, let image = cgImage(layer.raster) else { continue }
                context.setAlpha(CGFloat(layer.opacity * layer.fill))
                context.setBlendMode(blendMode(layer.blend))
                let y = height - layer.y - layer.raster.height
                context.draw(image, in: CGRect(x: layer.x, y: y, width: layer.raster.width, height: layer.raster.height))
            }
        }
        return out
    }

    /// One PDF page the size of the image, at one point per pixel.
    static func pdfData(_ raster: PhotoRaster) -> Data? {
        let opaque = raster.flattened(onto: .white)
        guard let jpeg = encode(opaque, type: .jpeg, quality: 0.92),
              let provider = CGDataProvider(data: jpeg as CFData),
              let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: raster.width, height: raster.height)
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return out.length > 0 ? out as Data : nil
    }

    static func encode(_ raster: PhotoRaster, type: UTType, quality: Double = 0.9) -> Data? {
        if type == .pdf { return pdfData(raster) }
        let source = type == .jpeg || type == .bmp ? raster.flattened(onto: .white) : raster
        guard let image = cgImage(source) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    static func decode(_ data: Data, maxSide: Int = maxImportSide) -> PhotoRaster? {
        MessagesImageCodec.cgImage(data: data, maxPixels: maxSide).map(raster)
    }

    static func color(_ color: Color) -> PhotoColor {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return PhotoColor(red: Double(ns.redComponent), green: Double(ns.greenComponent), blue: Double(ns.blueComponent))
    }

    static func swiftUI(_ color: PhotoColor) -> Color {
        Color(.sRGB, red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255, opacity: Double(color.a) / 255)
    }

    static func nsColor(_ color: PhotoColor) -> NSColor {
        NSColor(srgbRed: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255, blue: CGFloat(color.b) / 255, alpha: CGFloat(color.a) / 255)
    }
}

// MARK: - Layers and history

enum PhotoLayerEffectKind: String, Codable, CaseIterable, Identifiable {
    case dropShadow = "Drop Shadow"
    case outerGlow = "Outer Glow"
    var id: String { rawValue }
}

struct PhotoLayerEffect: Equatable, Codable {
    var enabled = false
    var kind = PhotoLayerEffectKind.dropShadow
    var color = PhotoColor.black
    var opacity = 0.75
    var radius = 8.0
    var offsetX = 6.0
    var offsetY = 6.0
}

struct PhotoLayer: Identifiable {
    var id = UUID()
    var name: String
    var raster: PhotoRaster
    var x = 0
    var y = 0
    var visible = true
    var opacity = 1.0
    var fill = 1.0
    var locked = false
    var blend = PhotoBlendMode.normal
    var effect = PhotoLayerEffect()
    var shape: PhotoLayerShape?

    var frame: PhotoRect { PhotoRect(x: x, y: y, width: raster.width, height: raster.height) }
    var center: PhotoPoint { PhotoPoint(Double(x) + Double(raster.width) / 2, Double(y) + Double(raster.height) / 2) }

    func local(_ point: PhotoPoint) -> PhotoPoint { PhotoPoint(point.x - Double(x), point.y - Double(y)) }

    mutating func replaceKeepingCenter(_ next: PhotoRaster) {
        let c = center
        raster = next
        x = Int((c.x - Double(next.width) / 2).rounded())
        y = Int((c.y - Double(next.height) / 2).rounded())
    }
}

struct PhotoState {
    var width: Int
    var height: Int
    /// Bottom layer first.
    var layers: [PhotoLayer]
    var activeID: UUID
    var selection: PhotoMask?

    var bounds: PhotoRect { PhotoRect(x: 0, y: 0, width: width, height: height) }
    var activeIndex: Int { layers.firstIndex { $0.id == activeID } ?? layers.count - 1 }
    var active: PhotoLayer { layers[activeIndex] }
    var composited: PhotoRaster { PhotoImageIO.composite(layers, width: width, height: height) }

    /// Selection moved into the active layer’s pixels. Nil when nothing is selected.
    func layerMask(_ layer: PhotoLayer) -> PhotoMask? {
        selection?.cropped(layer.frame)
    }

    mutating func addLayer(_ layer: PhotoLayer) {
        layers.insert(layer, at: min(layers.count, activeIndex + 1))
        activeID = layer.id
    }

    /// Grows the active layer to cover the whole image so paint can land anywhere.
    mutating func coverCanvasWithActiveLayer() {
        let index = activeIndex
        let layer = layers[index]
        let grown = layer.frame.union(bounds)
        guard grown != layer.frame, PhotoRaster.isValidSize(grown.width, grown.height) else { return }
        layers[index].raster = layer.raster.cropped(grown.offset(-layer.x, -layer.y))
        layers[index].x = grown.x
        layers[index].y = grown.y
    }
}

struct PhotoHistoryEntry: Identifiable {
    var id = UUID()
    let title: String
    let state: PhotoState
}

private struct PhotoProject: Codable {
    struct Layer: Codable {
        var name: String
        var x: Int
        var y: Int
        var visible: Bool
        var opacity: Double
        var blend: PhotoBlendMode
        var png: Data
        var text: PhotoText?
        var rotation: Double?
        var fill: Double?
        var locked: Bool?
        var effect: PhotoLayerEffect?
    }
    var version = 1
    var width: Int
    var height: Int
    var active: Int
    var layers: [Layer]
}

enum PhotoDialog: Equatable {
    case newImage
    case scaleImage
    case canvasSize
    case scaleLayer
    case rotateLayer
    case export
    case selectionSize(grow: Bool)
    case featherSelection
    case adjustment(PhotoAdjustment)
}

/// An interactive transform waiting for Return.
struct PhotoPendingTransform {
    var rotate = 0.0
    var scaleX = 1.0
    var scaleY = 1.0
    var isScale = false
}

struct PhotoOverlay {
    var rect: PhotoRect?
    var ellipse = false
    var path: [PhotoPoint] = []
    var line: (PhotoPoint, PhotoPoint)?
}

// MARK: - Document

@MainActor
final class PhotoDocument: ObservableObject, Identifiable {
    let id = UUID()
    @Published var name: String
    @Published private(set) var history: [PhotoHistoryEntry] = []
    @Published private(set) var position = 0
    @Published var zoom = 1.0
    @Published var showRulers = true
    @Published var showSelection = true
    @Published var showLayerBounds = true
    @Published var showGrid = false
    @Published var dialog: PhotoDialog?
    @Published var cropRect: PhotoRect?
    @Published var pending: PhotoPendingTransform?
    @Published var cloneSource: PhotoPoint?

    var onApply: ((Data) -> Void)?
    var projectURL: URL?
    var sourceName: String
    var pan = CGSize.zero
    var needsFit = true
    var overlay = PhotoOverlay()
    var hover: PhotoPoint?
    var redraw: (() -> Void)?
    /// The text box open on the canvas.
    var textDraft: PhotoTextDraft?
    var syncTextEditor: (() -> Void)?
    /// Shows the corner handles after a layer was picked while another tool is active.
    var handlesPinned = false
    private(set) var selectionOutline: [PhotoEdge] = []
    private var savedEntry: UUID?

    /// Working state. Pushed into history by `commit`.
    private(set) var state: PhotoState
    @Published private(set) var revision = 0

    private var gesture: Gesture?
    private var lastPaintPoint: PhotoPoint?
    private var cloneOffset: (Int, Int)?
    private var opacityBase: PhotoState?
    private var fillBase: PhotoState?
    private var effectBase: PhotoState?
    private var previewBase: PhotoState?
    private var previewGeneration = 0
    private var layerImages: [UUID: (raster: PhotoRaster, image: CGImage)] = [:]
    private var thumbnails: [UUID: (raster: PhotoRaster, image: NSImage)] = [:]
    private var effectImages: [UUID: (source: PhotoRaster, effect: PhotoLayerEffect, image: CGImage, x: Int, y: Int, width: Int, height: Int)] = [:]
    private var removingBackground = false

    private struct Gesture {
        var tool: PhotoTool
        var start: PhotoPoint
        var last: PhotoPoint
        var modifiers: PhotoModifiers
        var base: PhotoState
        var coverage: PhotoMask?
        var limit: PhotoMask?
        var path: [PhotoPoint] = []
        var color = PhotoColor.black
        var carry = 0.0
    }

    init(name: String, raster: PhotoRaster) {
        let layer = PhotoLayer(name: "Background", raster: raster)
        self.name = name
        sourceName = name
        state = PhotoState(width: raster.width, height: raster.height, layers: [layer], activeID: layer.id, selection: nil)
        begin("Open " + name)
    }

    init(name: String, state: PhotoState) {
        self.name = name
        sourceName = name
        self.state = state
        begin("Open " + name)
    }

    private func begin(_ title: String) {
        let entry = PhotoHistoryEntry(title: title, state: state)
        history = [entry]
        position = 0
        savedEntry = entry.id
    }

    var isDirty: Bool { history.indices.contains(position) && history[position].id != savedEntry }
    var canUndo: Bool { position > 0 }
    var canRedo: Bool { position < history.count - 1 }
    var width: Int { state.width }
    var height: Int { state.height }
    var activeLayer: PhotoLayer { state.active }
    var hasSelection: Bool { state.selection != nil }

    func markSaved() {
        savedEntry = history[position].id
        objectWillChange.send()
    }

    // MARK: History

    func commit(_ title: String) {
        if let selection = state.selection, selection.isEmpty { state.selection = nil }
        for index in state.layers.indices where state.layers[index].shape != nil && state.layers[index].liveShape == nil {
            state.layers[index].shape = nil
        }
        if position < history.count - 1 { history.removeSubrange((position + 1)...) }
        history.append(PhotoHistoryEntry(title: title, state: state))
        position = history.count - 1
        trimHistory()
        refresh()
    }

    func edit(_ title: String, _ change: (inout PhotoState) -> Void) {
        if previewBase != nil {
            cancelPreview()
            dialog = nil
        }
        finishTransient()
        change(&state)
        commit(title)
    }

    private func trimHistory() {
        var bytes = 0
        var previous: PhotoState?
        for entry in history {
            for (index, layer) in entry.state.layers.enumerated() {
                if let previous, index < previous.layers.count, previous.layers[index].raster.sharesStorage(with: layer.raster) { continue }
                bytes += layer.raster.byteCount
                if let shape = layer.shape, !shape.source.sharesStorage(with: layer.raster) {
                    let kept = previous?.layers.contains { $0.shape?.source.sharesStorage(with: shape.source) == true } ?? false
                    if !kept { bytes += shape.source.byteCount }
                }
            }
            previous = entry.state
        }
        while (history.count > 80 || bytes > 1_200_000_000) && history.count > 2 {
            if let first = history.first {
                bytes -= first.state.layers.reduce(0) { $0 + $1.raster.byteCount }
            }
            history.removeFirst()
            position -= 1
        }
    }

    func undo() {
        finishText()
        if canUndo { jump(to: position - 1) }
    }
    func redo() {
        finishText()
        if canRedo { jump(to: position + 1) }
    }

    func jump(to index: Int) {
        finishText()
        guard history.indices.contains(index) else { return }
        if previewBase != nil { closeDialog() }
        cancelTransient()
        let resized = history[index].state.width != state.width || history[index].state.height != state.height
        position = index
        state = history[index].state
        if resized { needsFit = true }
        refresh()
    }

    private func refresh() {
        selectionOutline = state.selection?.outline() ?? []
        let live = Set(state.layers.map(\.id))
        layerImages = layerImages.filter { live.contains($0.key) }
        thumbnails = thumbnails.filter { live.contains($0.key) }
        effectImages = effectImages.filter { live.contains($0.key) }
        revision += 1
        redraw?()
    }

    // MARK: Display

    func image(for layer: PhotoLayer) -> CGImage? {
        if let cached = layerImages[layer.id], cached.raster.sharesStorage(with: layer.raster) { return cached.image }
        guard let image = PhotoImageIO.cgImage(layer.raster) else { return nil }
        layerImages[layer.id] = (layer.raster, image)
        return image
    }

    func effectImage(for layer: PhotoLayer) -> (image: CGImage, x: Int, y: Int, width: Int, height: Int)? {
        guard layer.effect.enabled else { return nil }
        if let cached = effectImages[layer.id], cached.effect == layer.effect,
           cached.source.sharesStorage(with: layer.raster),
           cached.x == layer.x - (cached.width - layer.raster.width) / 2,
           cached.y == layer.y - (cached.height - layer.raster.height) / 2 {
            return (cached.image, cached.x, cached.y, cached.width, cached.height)
        }
        guard let made = PhotoImageIO.effectRaster(for: layer), let image = PhotoImageIO.cgImage(made.raster) else { return nil }
        effectImages[layer.id] = (layer.raster, layer.effect, image, made.x, made.y, made.raster.width, made.raster.height)
        return (image, made.x, made.y, made.raster.width, made.raster.height)
    }

    func thumbnail(for layer: PhotoLayer) -> NSImage? {
        if let cached = thumbnails[layer.id], cached.raster.sharesStorage(with: layer.raster) { return cached.image }
        let scale = min(1, 64 / Double(max(layer.raster.width, layer.raster.height)))
        let small = layer.raster.scaled(width: max(1, Int(Double(layer.raster.width) * scale)),
                                        height: max(1, Int(Double(layer.raster.height) * scale)))
        guard let cg = PhotoImageIO.cgImage(small) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: small.width, height: small.height))
        thumbnails[layer.id] = (layer.raster, image)
        return image
    }

    func setZoom(_ value: Double) {
        zoom = PhotoMath.clamp(value, 0.02, 32)
        redraw?()
    }

    func fit() {
        needsFit = true
        redraw?()
    }

    // MARK: Layers

    /// Picks a layer from the Layers panel and shows its corner handles.
    func chooseLayer(_ id: UUID) {
        finishText()
        selectLayer(id)
        handlesPinned = true
        redraw?()
    }

    func selectLayer(_ id: UUID) {
        finishText()
        guard id != state.activeID else { return }
        finishTransient()
        state.activeID = id
        history[position] = PhotoHistoryEntry(copying: history[position], state: state)
        refresh()
    }

    func addLayer(fill: PhotoColor? = nil, name: String? = nil) {
        let title = name ?? "Layer \(state.layers.count + 1)"
        edit("New Layer") { state in
            let raster = fill.map { PhotoRaster(width: state.width, height: state.height, fill: $0) }
                ?? PhotoRaster(width: state.width, height: state.height)
            state.addLayer(PhotoLayer(name: title, raster: raster))
        }
    }

    func insertLayer(_ raster: PhotoRaster, name: String, at origin: (Int, Int)? = nil) {
        edit("Add \(name)") { state in
            let x = origin?.0 ?? (state.width - raster.width) / 2
            let y = origin?.1 ?? (state.height - raster.height) / 2
            state.addLayer(PhotoLayer(name: name, raster: raster, x: x, y: y))
        }
        handlesPinned = true
        redraw?()
    }

    func duplicateLayer() {
        edit("Duplicate Layer") { state in
            var copy = state.active
            copy.id = UUID()
            copy.name += " copy"
            state.addLayer(copy)
        }
    }

    func refuseIfLocked() -> Bool {
        guard state.active.locked else { return false }
        PhotoSession.shared.status = "The active layer is locked."
        return true
    }

    func deleteLayer() {
        if refuseIfLocked() { return }
        guard state.layers.count > 1 else {
            PhotoSession.shared.status = "An image needs at least one layer."
            return
        }
        edit("Delete Layer") { state in
            let index = state.activeIndex
            state.layers.remove(at: index)
            state.activeID = state.layers[max(0, index - 1)].id
        }
    }

    func moveLayer(by delta: Int) {
        let index = state.activeIndex
        let target = min(max(index + delta, 0), state.layers.count - 1)
        guard target != index else { return }
        edit(delta > 0 ? "Raise Layer" : "Lower Layer") { state in
            let layer = state.layers.remove(at: index)
            state.layers.insert(layer, at: target)
        }
    }

    func moveLayer(_ id: UUID, to target: UUID) {
        guard id != target, let from = state.layers.firstIndex(where: { $0.id == id }),
              let to = state.layers.firstIndex(where: { $0.id == target }) else { return }
        edit("Reorder Layers") { state in
            let layer = state.layers.remove(at: from)
            state.layers.insert(layer, at: to)
        }
    }

    func toggleVisibility(_ id: UUID) {
        guard let index = state.layers.firstIndex(where: { $0.id == id }) else { return }
        edit("Layer Visibility") { $0.layers[index].visible.toggle() }
    }

    func renameLayer(_ id: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let index = state.layers.firstIndex(where: { $0.id == id }),
              state.layers[index].name != trimmed else { return }
        edit("Rename Layer") { $0.layers[index].name = trimmed }
    }

    func setBlend(_ mode: PhotoBlendMode) {
        edit("Layer Mode") { state in
            let index = state.activeIndex
            state.layers[index].blend = mode
        }
    }

    func setOpacity(_ value: Double) {
        if opacityBase == nil {
            finishTransient()
            opacityBase = state
        }
        state.layers[state.activeIndex].opacity = PhotoMath.clamp(value, 0, 1)
        revision += 1
        redraw?()
    }

    func endOpacity() {
        guard let base = opacityBase else { return }
        opacityBase = nil
        if base.layers[min(base.activeIndex, base.layers.count - 1)].opacity != state.active.opacity {
            commit("Layer Opacity")
        }
    }

    func setFill(_ value: Double) {
        if fillBase == nil {
            finishTransient()
            fillBase = state
        }
        state.layers[state.activeIndex].fill = PhotoMath.clamp(value, 0, 1)
        revision += 1
        redraw?()
    }

    func endFill() {
        guard let base = fillBase else { return }
        fillBase = nil
        if base.layers[min(base.activeIndex, base.layers.count - 1)].fill != state.active.fill {
            commit("Layer Fill")
        }
    }

    func toggleLock(_ id: UUID? = nil) {
        let target = id ?? state.activeID
        guard let index = state.layers.firstIndex(where: { $0.id == target }) else { return }
        edit(state.layers[index].locked ? "Unlock Layer" : "Lock Layer") { $0.layers[index].locked.toggle() }
    }

    func setEffect(_ change: (inout PhotoLayerEffect) -> Void, commitNow: Bool = false) {
        if effectBase == nil {
            finishTransient()
            effectBase = state
        }
        change(&state.layers[state.activeIndex].effect)
        revision += 1
        redraw?()
        if commitNow { endEffect() }
    }

    func endEffect() {
        guard let base = effectBase else { return }
        effectBase = nil
        if base.layers[min(base.activeIndex, base.layers.count - 1)].effect != state.active.effect {
            commit("Layer Effect")
        }
    }

    func mergeDown() {
        if refuseIfLocked() { return }
        let index = state.activeIndex
        guard index > 0 else { return }
        if state.layers[index - 1].locked {
            PhotoSession.shared.status = "The layer below is locked."
            return
        }
        edit("Merge Down") { state in
            var lower = state.layers[index - 1]
            let upper = state.layers[index]
            let frame = lower.frame.union(upper.frame)
            guard PhotoRaster.isValidSize(frame.width, frame.height) else { return }
            var base = lower
            base.x -= frame.x; base.y -= frame.y; base.visible = true
            var top = upper
            top.x -= frame.x; top.y -= frame.y; top.visible = true
            lower.raster = PhotoImageIO.composite([base, top], width: frame.width, height: frame.height)
            lower.x = frame.x
            lower.y = frame.y
            lower.opacity = 1
            lower.fill = 1
            lower.effect = PhotoLayerEffect()
            lower.blend = .normal
            state.layers[index - 1] = lower
            state.layers.remove(at: index)
            state.activeID = lower.id
        }
    }

    func flatten() {
        edit("Flatten Image") { state in
            let layer = PhotoLayer(name: "Background", raster: state.composited.flattened(onto: PhotoSession.shared.background))
            state.layers = [layer]
            state.activeID = layer.id
        }
    }

    func newLayerFromVisible() {
        insertLayer(state.composited, name: "Visible", at: (0, 0))
    }

    func layerToImageSize() {
        if refuseIfLocked() { return }
        edit("Layer to Image Size") { state in
            let index = state.activeIndex
            let layer = state.layers[index]
            state.layers[index].raster = layer.raster.cropped(state.bounds.offset(-layer.x, -layer.y))
            state.layers[index].x = 0
            state.layers[index].y = 0
        }
    }

    func trimLayer() {
        if refuseIfLocked() { return }
        let box = state.active.raster.opaqueBounds()
        guard !box.isEmpty else { return }
        edit("Crop Layer to Content") { state in
            let index = state.activeIndex
            state.layers[index].raster = state.layers[index].raster.cropped(box)
            state.layers[index].x += box.x
            state.layers[index].y += box.y
        }
    }

    // MARK: Selection

    func selectAll() {
        edit("Select All") { $0.selection = PhotoMask(width: $0.width, height: $0.height, filled: true) }
    }

    func selectNone() {
        guard state.selection != nil else { return }
        edit("Select None") { $0.selection = nil }
    }

    func invertSelection() {
        edit("Invert Selection") { state in
            guard var mask = state.selection else {
                state.selection = PhotoMask(width: state.width, height: state.height, filled: true)
                return
            }
            mask.invert()
            state.selection = mask
        }
    }

    func selectAlpha() {
        edit("Alpha to Selection") { state in
            let layer = state.active
            var alpha = PhotoMask(width: layer.raster.width, height: layer.raster.height)
            for i in 0..<alpha.values.count { alpha.values[i] = layer.raster.pixels[i * 4 + 3] }
            alpha.updateExtent()
            state.selection = alpha.cropped(state.bounds.offset(-layer.x, -layer.y))
        }
    }

    func featherSelection(_ radius: Int) {
        guard state.selection != nil else { return }
        edit("Feather Selection") { $0.selection = $0.selection?.feathered(radius) }
    }

    func growSelection(_ amount: Int) {
        guard state.selection != nil else { return }
        edit(amount > 0 ? "Grow Selection" : "Shrink Selection") { $0.selection = $0.selection?.grown(amount) }
    }

    private func applySelection(_ mask: PhotoMask, _ modifiers: PhotoModifiers, title: String) {
        let options = PhotoSession.shared.options
        var mode = options.selectionMode
        if modifiers.shift && modifiers.option { mode = .intersect } else if modifiers.shift { mode = .add } else if modifiers.option { mode = .subtract }
        var shape = mask
        if options.feather >= 1 { shape = shape.feathered(Int(options.feather)) }
        if mode == .replace || state.selection == nil {
            if mode == .subtract { return }
            if shape.isEmpty {
                selectNone()
                return
            }
            state.selection = shape
        } else {
            var current = state.selection!
            current.combine(shape, mode)
            state.selection = current
        }
        commit(title)
    }

    // MARK: Pixels

    func fill(_ color: PhotoColor) {
        if refuseIfLocked() { return }
        edit("Fill") { state in
            state.coverCanvasWithActiveLayer()
            let index = state.activeIndex
            let mask = state.layerMask(state.layers[index])
            state.layers[index].raster.paint(color, mask: mask)
        }
    }

    func clearSelection() {
        if refuseIfLocked() { return }
        edit("Clear") { state in
            let index = state.activeIndex
            let mask = state.layerMask(state.layers[index])
            state.layers[index].raster.paint(.black, mask: mask, erase: true)
        }
    }

    func copiedPixels(merged: Bool = false) -> (PhotoRaster, Int, Int)? {
        let area = state.selection?.extent ?? state.bounds
        guard !area.isEmpty else { return nil }
        let source: PhotoRaster
        if merged {
            source = state.composited.cropped(area)
        } else {
            let layer = state.active
            source = layer.raster.cropped(area.offset(-layer.x, -layer.y))
        }
        guard let selection = state.selection else { return (source, area.x, area.y) }
        return (source.masked(selection.cropped(area)), area.x, area.y)
    }

    func copy(merged: Bool = false) {
        finishText()
        guard let (raster, x, y) = copiedPixels(merged: merged), let png = PhotoImageIO.encode(raster, type: .png) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        PhotoSession.shared.clipboard = (raster, x, y, pasteboard.changeCount)
    }

    func cut() {
        copy()
        clearSelection()
    }

    // MARK: Transforms

    func crop(to area: PhotoRect) {
        let rect = area.intersection(state.bounds)
        guard !rect.isEmpty else { return }
        cropRect = nil
        edit("Crop Image") { state in
            for index in state.layers.indices {
                let layer = state.layers[index]
                let kept = layer.frame.intersection(rect)
                if kept.isEmpty {
                    state.layers[index].raster = PhotoRaster(width: rect.width, height: rect.height)
                    state.layers[index].x = 0
                    state.layers[index].y = 0
                    continue
                }
                if kept != layer.frame { state.layers[index].raster = layer.raster.cropped(kept.offset(-layer.x, -layer.y)) }
                state.layers[index].x = kept.x - rect.x
                state.layers[index].y = kept.y - rect.y
            }
            state.selection = state.selection?.cropped(rect)
            state.width = rect.width
            state.height = rect.height
        }
        fit()
    }

    func cropToSelection() {
        guard let extent = state.selection?.extent else { return }
        crop(to: extent)
    }

    func turnImage(_ quarters: Int) {
        edit("Rotate Image") { state in
            let w = state.width, h = state.height
            let q = ((quarters % 4) + 4) % 4
            for index in state.layers.indices {
                let f = state.layers[index].frame
                state.layers[index].raster = state.layers[index].raster.turned(q)
                switch q {
                case 1: state.layers[index].x = h - f.maxY; state.layers[index].y = f.x
                case 2: state.layers[index].x = w - f.maxX; state.layers[index].y = h - f.maxY
                case 3: state.layers[index].x = f.y; state.layers[index].y = w - f.maxX
                default: break
                }
            }
            if q % 2 == 1 { state.width = h; state.height = w }
            state.selection = nil
        }
        fit()
    }

    func flipImage(horizontal: Bool) {
        edit("Flip Image") { state in
            for index in state.layers.indices {
                let f = state.layers[index].frame
                state.layers[index].raster = state.layers[index].raster.flipped(horizontal: horizontal)
                if horizontal { state.layers[index].x = state.width - f.maxX } else { state.layers[index].y = state.height - f.maxY }
            }
            state.selection = nil
        }
    }

    func scaleImage(width: Int, height: Int) {
        guard PhotoRaster.isValidSize(width, height) else { PhotoSession.shared.status = "That size is too large."; return }
        edit("Scale Image") { state in
            let sx = Double(width) / Double(state.width), sy = Double(height) / Double(state.height)
            for index in state.layers.indices {
                let layer = state.layers[index]
                let nw = max(1, Int((Double(layer.raster.width) * sx).rounded()))
                let nh = max(1, Int((Double(layer.raster.height) * sy).rounded()))
                state.layers[index].x = Int((Double(layer.x) * sx).rounded())
                state.layers[index].y = Int((Double(layer.y) * sy).rounded())
                state.layers[index].raster = layer.raster.scaled(width: nw, height: nh)
            }
            state.width = width
            state.height = height
            state.selection = nil
        }
        fit()
    }

    func resizeCanvas(width: Int, height: Int) {
        guard PhotoRaster.isValidSize(width, height) else { PhotoSession.shared.status = "That size is too large."; return }
        edit("Canvas Size") { state in
            let dx = (width - state.width) / 2, dy = (height - state.height) / 2
            for index in state.layers.indices {
                state.layers[index].x += dx
                state.layers[index].y += dy
            }
            state.width = width
            state.height = height
            state.selection = nil
        }
        fit()
    }

    func flipLayer(horizontal: Bool) {
        if refuseIfLocked() { return }
        edit(horizontal ? "Flip Layer Horizontally" : "Flip Layer Vertically") { state in
            let index = state.activeIndex
            state.layers[index].raster = state.layers[index].raster.flipped(horizontal: horizontal)
        }
    }

    func turnLayer(_ quarters: Int) {
        if refuseIfLocked() { return }
        edit("Rotate Layer") { state in
            let index = state.activeIndex
            let next = state.layers[index].raster.turned(quarters)
            state.layers[index].replaceKeepingCenter(next)
        }
    }

    func rotateLayer(_ degrees: Double) {
        if refuseIfLocked() { return }
        guard abs(degrees.truncatingRemainder(dividingBy: 360)) > 0.01 else { return }
        let layer = state.active
        let r = degrees * .pi / 180
        let nw = Int(abs(Double(layer.raster.width) * cos(r)) + abs(Double(layer.raster.height) * sin(r))) + 1
        let nh = Int(abs(Double(layer.raster.width) * sin(r)) + abs(Double(layer.raster.height) * cos(r))) + 1
        guard PhotoRaster.isValidSize(nw, nh) else { PhotoSession.shared.status = "That layer is too large to rotate."; return }
        edit("Rotate Layer") { state in
            let index = state.activeIndex
            state.layers[index].replaceKeepingCenter(state.layers[index].raster.rotated(degrees: degrees))
        }
    }

    func scaleLayer(width: Int, height: Int) {
        if refuseIfLocked() { return }
        guard PhotoRaster.isValidSize(width, height) else { PhotoSession.shared.status = "That size is too large."; return }
        edit("Scale Layer") { state in
            let index = state.activeIndex
            state.layers[index].replaceKeepingCenter(state.layers[index].raster.scaled(width: width, height: height))
        }
    }

    func nudge(_ dx: Int, _ dy: Int) {
        if refuseIfLocked() { return }
        edit("Move Layer") { state in
            let index = state.activeIndex
            state.layers[index].x += dx
            state.layers[index].y += dy
        }
    }

    /// Sets the active layer’s box from the Transform panel. Width and height keep the center.
    func setActiveTransform(width: Int? = nil, height: Int? = nil, x: Int? = nil, y: Int? = nil,
                            rotation: Double? = nil, keepAspect: Bool) {
        if refuseIfLocked() { return }
        var layer = state.active
        var box = layer.box
        let oldW = max(1, box.width), oldH = max(1, box.height)
        var geometry = false
        if let width {
            box.width = Double(max(1, width))
            if keepAspect { box.height = max(1, (oldH * box.width / oldW).rounded()) }
            geometry = true
        }
        if let height, width == nil {
            box.height = Double(max(1, height))
            if keepAspect { box.width = max(1, (oldW * box.height / oldH).rounded()) }
            geometry = true
        } else if let height {
            box.height = Double(max(1, height))
            geometry = true
        }
        if let rotation {
            box.rotation = PhotoBox.normalized(rotation)
            geometry = true
        }
        if geometry {
            guard layer.reshape(to: box) else {
                PhotoSession.shared.status = "That size is too large."
                return
            }
        }
        if let x { layer.x = x }
        if let y { layer.y = y }
        let next = layer
        let title: String
        if rotation != nil { title = "Rotate Layer" }
        else if width != nil || height != nil { title = "Scale Layer" }
        else { title = "Move Layer" }
        edit(title) { $0.layers[$0.activeIndex] = next }
    }

    /// The topmost editable text layer under `point`.
    func textLayer(at point: PhotoPoint) -> PhotoLayer? {
        state.layers.last { $0.visible && $0.text != nil && $0.box.contains(point) }
    }

    /// Opens a new text box at `point`, or the text layer already there.
    func beginText(at point: PhotoPoint, editing existing: PhotoLayer? = nil) {
        finishText()
        finishTransient()
        let session = PhotoSession.shared
        if let layer = existing ?? textLayer(at: point), let text = layer.text {
            if layer.locked {
                session.status = "The active layer is locked."
                return
            }
            selectLayer(layer.id)
            let box = layer.box
            let origin = PhotoPoint(box.center.x - box.width / 2, box.center.y - box.height / 2)
            session.options.fontName = text.fontName
            session.options.fontSize = text.fontSize
            session.options.bold = text.bold
            session.options.italic = text.italic
            session.options.underline = text.underline
            session.options.strikethrough = text.strikethrough
            session.foreground = text.color
            textDraft = PhotoTextDraft(layerID: layer.id, text: text, x: origin.x, y: origin.y, rotation: box.rotation,
                                       chosenHeight: text.height, original: text, originalOrigin: origin)
        } else {
            var text = PhotoText(string: "", fontName: session.options.fontName, fontSize: session.options.fontSize,
                                 color: session.foreground, width: 1, height: 1,
                                 bold: session.options.bold, italic: session.options.italic,
                                 underline: session.options.underline, strikethrough: session.options.strikethrough)
            let left = min(max(0, point.pixelX), max(0, state.width - PhotoTextLayout.minimumWidth(text)))
            let wanted = Int(text.fontSize * 10)
            text.width = max(PhotoTextLayout.minimumWidth(text), min(wanted, state.width - left, PhotoRaster.maxSide))
            text.height = PhotoTextLayout.lineHeight(text)
            let top = min(max(0, point.pixelY), max(0, state.height - text.height))
            textDraft = PhotoTextDraft(layerID: nil, text: text, x: Double(left), y: Double(top), rotation: 0, chosenHeight: 0)
        }
        handlesPinned = false
        syncTextEditor?()
        redraw?()
    }

    func updateText(_ change: (inout PhotoTextDraft) -> Void) {
        guard var draft = textDraft else { return }
        change(&draft)
        draft.fitHeight()
        textDraft = draft
        syncTextEditor?()
    }

    func restyleText(fontName: String? = nil, fontSize: Double? = nil, color: PhotoColor? = nil,
                     bold: Bool? = nil, italic: Bool? = nil, underline: Bool? = nil, strikethrough: Bool? = nil) {
        guard textDraft != nil else { return }
        updateText { draft in
            if let fontName { draft.text.fontName = fontName }
            if let fontSize { draft.text.fontSize = fontSize }
            if let color { draft.text.color = color }
            if let bold { draft.text.bold = bold }
            if let italic { draft.text.italic = italic }
            if let underline { draft.text.underline = underline }
            if let strikethrough { draft.text.strikethrough = strikethrough }
            draft.text.width = max(draft.text.width, PhotoTextLayout.minimumWidth(draft.text))
        }
    }

    /// Puts the open text box into its layer.
    func finishText() {
        guard let draft = textDraft else { return }
        textDraft = nil
        syncTextEditor?()
        defer { redraw?() }
        let text = draft.text
        let center = PhotoPoint(draft.x + Double(text.width) / 2, draft.y + Double(text.height) / 2)
        if let id = draft.layerID {
            guard let index = state.layers.firstIndex(where: { $0.id == id }) else { return }
            if text.isEmpty {
                guard state.layers.count > 1 else { return }
                state.layers.remove(at: index)
                state.activeID = state.layers[max(0, index - 1)].id
                commit("Delete Text")
                return
            }
            if text == draft.original, let origin = draft.originalOrigin,
               abs(origin.x - draft.x) < 0.5, abs(origin.y - draft.y) < 0.5 { return }
            var layer = state.layers[index]
            if layer.name == draft.original?.layerName { layer.name = text.layerName }
            guard layer.placeText(text, center: center, rotation: draft.rotation) else {
                PhotoSession.shared.status = "That text box is too large."
                return
            }
            state.layers[index] = layer
            commit(text == draft.original ? "Move Text" : "Edit Text")
            return
        }
        guard !text.isEmpty else { return }
        var layer = PhotoLayer(name: text.layerName, raster: PhotoRaster(width: 1, height: 1))
        guard layer.placeText(text, center: center, rotation: draft.rotation) else {
            PhotoSession.shared.status = "That text box is too large."
            return
        }
        state.addLayer(layer)
        commit("Text")
    }

    /// Resizes or turns the active layer from its corner handles.
    func reshapeActiveLayer(to box: PhotoBox, title: String) {
        if refuseIfLocked() { return }
        var layer = state.active
        guard layer.reshape(to: box) else {
            PhotoSession.shared.status = "That size is too large."
            return
        }
        let next = layer
        edit(title) { state in state.layers[state.activeIndex] = next }
    }

    // MARK: Color and filters

    func apply(_ kind: PhotoAdjustment, _ values: [Double]) {
        if refuseIfLocked() { return }
        cancelPreview()
        edit(kind.rawValue) { state in
            let index = state.activeIndex
            state.layers[index].raster = PhotoDocument.adjusted(state.layers[index], mask: state.layerMask(state.layers[index]), kind, values)
        }
    }

    nonisolated static func adjusted(_ layer: PhotoLayer, mask: PhotoMask?, _ kind: PhotoAdjustment, _ values: [Double]) -> PhotoRaster {
        guard let mask else { return PhotoFilters.apply(kind, values, to: layer.raster) }
        guard !mask.isEmpty else { return layer.raster }
        var result = layer.raster
        if kind == .vignette {
            result.blend(toward: PhotoFilters.apply(kind, values, to: layer.raster), mask: mask)
            return result
        }
        let padding = PhotoAdjustment.filters.contains(kind) ? 100 : 0
        let area = mask.extent.inset(-padding).intersection(layer.raster.bounds)
        let part = PhotoFilters.apply(kind, values, to: layer.raster.cropped(area))
        var full = layer.raster
        full.blit(part, x: area.x, y: area.y)
        result.blend(toward: full, mask: mask)
        return result
    }

    func beginPreview() {
        finishTransient()
        previewBase = state
    }

    func preview(_ kind: PhotoAdjustment, _ values: [Double], enabled: Bool) {
        guard let base = previewBase else { return }
        previewGeneration += 1
        let generation = previewGeneration
        if !enabled {
            state = base
            redraw?()
            return
        }
        let layer = base.active
        let mask = base.layerMask(layer)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let self, self.previewGeneration == generation else { return }
            let raster = await Task.detached(priority: .userInitiated) {
                PhotoDocument.adjusted(layer, mask: mask, kind, values)
            }.value
            guard self.previewGeneration == generation, self.previewBase != nil else { return }
            self.state.layers[base.activeIndex].raster = raster
            self.redraw?()
        }
    }

    func cancelPreview() {
        previewGeneration += 1
        guard let base = previewBase else { return }
        previewBase = nil
        state = base
        redraw?()
    }

    var isPreviewing: Bool { previewBase != nil }

    func present(_ next: PhotoDialog) {
        finishTransient()
        cancelPreview()
        dialog = next
    }

    func closeDialog() {
        cancelPreview()
        dialog = nil
    }

    // MARK: Transient tools

    func applyTransient() {
        if let cropRect {
            crop(to: cropRect)
            return
        }
        if let pending {
            self.pending = nil
            if pending.isScale {
                let layer = state.active
                scaleLayer(width: max(1, Int((Double(layer.raster.width) * pending.scaleX).rounded())),
                           height: max(1, Int((Double(layer.raster.height) * pending.scaleY).rounded())))
            } else {
                rotateLayer(pending.rotate)
            }
            redraw?()
        }
    }

    func cancelTransient() {
        if cropRect != nil { cropRect = nil }
        if pending != nil { pending = nil }
        overlay = PhotoOverlay()
        redraw?()
    }

    /// Turns off the previous tool's marching lines when another tool is chosen.
    func clearToolOutline() {
        overlay = PhotoOverlay()
        cloneSource = nil
        cloneOffset = nil
        if state.selection != nil {
            state.selection = nil
            refresh()
        } else {
            redraw?()
        }
    }

    func finishTransient() {
        finishText()
        endOpacity()
        endFill()
        endEffect()
        if pending != nil { applyTransient() }
        if cropRect != nil { cropRect = nil }
    }

    // MARK: Pointer

    private var session: PhotoSession { .shared }

    func pointerDown(_ point: PhotoPoint, _ modifiers: PhotoModifiers, clickCount: Int) {
        if dialog != nil { return }
        endOpacity()
        endFill()
        endEffect()
        let tool = session.tool
        let options = session.options
        session.status = ""
        if tool == .crop, clickCount == 2, let cropRect, cropRect.contains(point.pixelX, point.pixelY) {
            crop(to: cropRect)
            return
        }
        if (tool == .rotate || tool == .scale) && clickCount == 2 && pending != nil {
            applyTransient()
            return
        }
        switch tool {
        case .text:
            beginText(at: point)
            return
        case .flip:
            flipLayer(horizontal: !options.flipVertical)
            return
        case .fuzzySelect:
            let source = options.sampleMerged ? state.composited : activeOnCanvas()
            let region = source.similarRegion(x: point.pixelX, y: point.pixelY, threshold: Int(options.threshold), contiguous: true)
            guard !region.isEmpty else { return }
            applySelection(region, modifiers, title: "Fuzzy Select")
            return
        case .bucket:
            bucketFill(point)
            return
        case .picker:
            pick(point, background: modifiers.option || options.pickBackground)
            gesture = Gesture(tool: tool, start: point, last: point, modifiers: modifiers, base: state)
            return
        case .zoom, .hand:
            return
        default:
            break
        }

        if tool == .clone && modifiers.command {
            cloneSource = point
            cloneOffset = nil
            redraw?()
            return
        }
        if tool == .clone && cloneSource == nil {
            session.status = "Command-click to set the clone source first."
            return
        }
        if (tool.isPaint || tool == .gradient || tool == .move || tool == .bucket) && !state.active.visible {
            session.status = "The active layer is hidden."
            return
        }
        if (tool.isPaint || tool == .gradient || tool == .move || tool == .rotate || tool == .scale || tool == .flip || tool == .bucket)
            && state.active.locked {
            session.status = "The active layer is locked."
            return
        }

        if tool == .move, let hit = layer(at: point), hit.id != state.activeID {
            let above = (state.layers.firstIndex { $0.id == hit.id } ?? 0) > state.activeIndex
            let outside = !state.active.box.contains(point)
            let separate = hit.liveShape != nil || hit.frame != state.bounds
            if options.movePickedLayer || outside || (above && separate) {
                state.activeID = hit.id
                selectLayerAfterPick()
            }
        }
        if tool.isPaint || tool == .gradient { state.coverCanvasWithActiveLayer() }
        var next = Gesture(tool: tool, start: point, last: point, modifiers: modifiers, base: state)
        if tool.isPaint {
            let layer = state.active
            next.coverage = PhotoMask(width: layer.raster.width, height: layer.raster.height)
            next.limit = state.layerMask(layer)
            next.color = options.useBackground ? session.background : session.foreground
            if tool == .clone, let source = cloneSource {
                cloneOffset = (source.pixelX - point.pixelX, source.pixelY - point.pixelY)
            }
            gesture = next
            if modifiers.shift, let previous = lastPaintPoint, tool != .clone {
                stampLine(from: previous, to: point)
            } else {
                dab(point)
            }
            return
        }
        if tool == .lasso { next.path = [point] }
        if tool == .crop { cropRect = nil }
        if tool == .rotate || tool == .scale {
            if pending == nil { pending = PhotoPendingTransform(isScale: tool == .scale) }
            transformStart = pending
        }
        gesture = next
    }

    private var transformStart: PhotoPendingTransform?

    /// The topmost layer that shows something at `point`. Text counts across its whole box.
    func layer(at point: PhotoPoint) -> PhotoLayer? {
        state.layers.last { layer in
            guard layer.visible, layer.opacity > 0 else { return false }
            if layer.text != nil { return layer.box.contains(point) }
            return (layer.raster.color(x: point.pixelX - layer.x, y: point.pixelY - layer.y)?.a ?? 0) > 0
        }
    }

    private func activeOnCanvas() -> PhotoRaster {
        let layer = state.active
        return layer.raster.cropped(state.bounds.offset(-layer.x, -layer.y))
    }

    func pointerDragged(_ point: PhotoPoint, _ modifiers: PhotoModifiers) {
        guard var current = gesture else { return }
        let previous = current.last
        current.last = point
        gesture = current
        switch current.tool {
        case .pencil, .brush, .eraser, .clone:
            stampLine(from: previous, to: point)
        case .rectangleSelect, .ellipseSelect, .crop:
            let rect = span(current.start, point, square: modifiers.shift && current.tool == .crop)
            if current.tool == .crop {
                let clipped = rect.intersection(state.bounds)
                cropRect = clipped.isEmpty ? nil : clipped
            } else {
                overlay = PhotoOverlay(rect: rect, ellipse: current.tool == .ellipseSelect)
            }
            redraw?()
        case .lasso:
            if let tail = current.path.last, tail.distance(to: point) * zoom >= 2 {
                gesture?.path.append(point)
                overlay = PhotoOverlay(path: gesture?.path ?? [])
                redraw?()
            }
        case .move:
            let index = state.activeIndex
            let origin = current.base.layers[index]
            var dx = Int((point.x - current.start.x).rounded())
            var dy = Int((point.y - current.start.y).rounded())
            if modifiers.shift { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            state.layers[index].x = origin.x + dx
            state.layers[index].y = origin.y + dy
            redraw?()
        case .rotate:
            guard var transform = transformStart else { return }
            let c = state.active.center
            let a = atan2(current.start.y - c.y, current.start.x - c.x)
            let b = atan2(point.y - c.y, point.x - c.x)
            var angle = transform.rotate + (b - a) * 180 / .pi
            if modifiers.shift { angle = (angle / 15).rounded() * 15 }
            transform.rotate = angle
            pending = transform
            redraw?()
        case .scale:
            guard var transform = transformStart else { return }
            let c = state.active.center
            let startX = max(4, abs(current.start.x - c.x)), startY = max(4, abs(current.start.y - c.y))
            if session.options.keepAspect {
                let factor = point.distance(to: c) / max(4, current.start.distance(to: c))
                transform.scaleX = PhotoMath.clamp(transform.scaleX * factor, 0.05, 8)
                transform.scaleY = transform.scaleX
            } else {
                transform.scaleX = PhotoMath.clamp(transform.scaleX * abs(point.x - c.x) / startX, 0.05, 8)
                transform.scaleY = PhotoMath.clamp(transform.scaleY * abs(point.y - c.y) / startY, 0.05, 8)
            }
            pending = transform
            redraw?()
        case .gradient:
            var end = point
            if modifiers.shift {
                let dx = point.x - current.start.x, dy = point.y - current.start.y
                if abs(dx) > abs(dy) { end.y = current.start.y } else { end.x = current.start.x }
            }
            overlay = PhotoOverlay(line: (current.start, end))
            redraw?()
        case .picker:
            pick(point, background: current.modifiers.option || session.options.pickBackground)
        default:
            break
        }
    }

    private func span(_ a: PhotoPoint, _ b: PhotoPoint, square: Bool) -> PhotoRect {
        var end = b
        if square {
            let side = max(abs(b.x - a.x), abs(b.y - a.y))
            end = PhotoPoint(a.x + (b.x < a.x ? -side : side), a.y + (b.y < a.y ? -side : side))
        }
        return PhotoRect.spanning(a, end)
    }

    func pointerUp(_ point: PhotoPoint, _ modifiers: PhotoModifiers) {
        guard let current = gesture else { return }
        gesture = nil
        let shown = overlay
        overlay = PhotoOverlay()
        switch current.tool {
        case .pencil, .brush, .eraser, .clone:
            lastPaintPoint = point
            commit(current.tool.rawValue)
        case .rectangleSelect, .ellipseSelect:
            let rect = PhotoRect.spanning(current.start, point)
            let mask = current.tool == .ellipseSelect
                ? PhotoMask.ellipse(width: state.width, height: state.height, rect)
                : PhotoMask.rectangle(width: state.width, height: state.height, rect)
            if rect.isEmpty {
                if !current.modifiers.shift && !current.modifiers.option && session.options.selectionMode == .replace { selectNone() }
            } else {
                applySelection(mask, current.modifiers, title: current.tool.rawValue)
            }
        case .lasso:
            let mask = PhotoMask.polygon(width: state.width, height: state.height, current.path)
            if current.path.count < 3 {
                if !current.modifiers.shift && !current.modifiers.option { selectNone() }
            } else {
                applySelection(mask, current.modifiers, title: "Free Select")
            }
        case .move:
            let moved = state.active.x != current.base.layers[state.activeIndex].x || state.active.y != current.base.layers[state.activeIndex].y
            if moved { commit("Move Layer") } else { selectLayerAfterPick() }
        case .gradient:
            guard let (from, to) = shown.line, from.distance(to: to) >= 1 else { break }
            let options = session.options
            let first = options.useBackground ? session.background : session.foreground
            var second = options.useBackground ? session.foreground : session.background
            if options.gradientToTransparent { second = first; second.a = 0 }
            let index = state.activeIndex
            let layer = state.layers[index]
            state.layers[index].raster.gradient(from: layer.local(from), to: layer.local(to), first: first, second: second,
                                                radial: options.radialGradient, mask: state.layerMask(layer),
                                                amount: Int(options.opacity * 255))
            commit("Gradient")
        default:
            break
        }
        redraw?()
    }

    private func selectLayerAfterPick() {
        if history[position].state.activeID != state.activeID {
            history[position] = PhotoHistoryEntry(copying: history[position], state: state)
            refresh()
        }
    }

    private func dab(_ point: PhotoPoint) {
        guard gesture != nil else { return }
        let area = stamp(point)
        renderStroke(area)
    }

    private func stampLine(from a: PhotoPoint, to b: PhotoPoint) {
        guard var current = gesture else { return }
        let spacing = max(0.5, session.options.brushSize * (current.tool == .pencil ? 0.15 : 0.12))
        let length = a.distance(to: b)
        var travelled = spacing - current.carry
        var touched: [PhotoPoint] = []
        while travelled <= length {
            let t = length == 0 ? 0 : travelled / length
            touched.append(PhotoPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
            travelled += spacing
        }
        current.carry = length - (travelled - spacing)
        gesture = current
        var area = PhotoRect.zero
        for point in touched { area = area.union(stamp(point)) }
        renderStroke(area)
    }

    private func stamp(_ point: PhotoPoint) -> PhotoRect {
        guard let tool = gesture?.tool else { return .zero }
        let options = session.options
        let local = state.active.local(point)
        let hardness = tool == .pencil ? 1 : options.hardness
        return gesture?.coverage?.stamp(at: local, radius: options.brushSize / 2, hardness: hardness,
                                        square: options.squareBrush) ?? .zero
    }

    private func renderStroke(_ area: PhotoRect) {
        guard let current = gesture, let coverage = current.coverage, !area.isEmpty else { return }
        let index = state.activeIndex
        let base = current.base.layers[index].raster
        let amount = Int((session.options.opacity * 255).rounded())
        if current.tool == .clone, let (dx, dy) = cloneOffset {
            state.layers[index].raster.clone(from: base, dx: dx, dy: dy, coverage: coverage, limit: current.limit,
                                             amount: amount, base: base, area: area)
        } else {
            state.layers[index].raster.stroke(base: base, coverage: coverage, limit: current.limit, color: current.color,
                                              amount: amount, erase: current.tool == .eraser, area: area)
        }
        redraw?()
    }

    private func bucketFill(_ point: PhotoPoint) {
        if refuseIfLocked() { return }
        guard state.active.visible else { session.status = "The active layer is hidden."; return }
        guard state.bounds.contains(point.pixelX, point.pixelY) else { return }
        let options = session.options
        let color = options.useBackground ? session.background : session.foreground
        let threshold = Int(options.threshold)
        edit("Bucket Fill") { state in
            state.coverCanvasWithActiveLayer()
            let index = state.activeIndex
            let layer = state.layers[index]
            let limit = state.layerMask(layer)
            var region: PhotoMask?
            if !options.fillWholeSelection {
                let local = layer.local(point)
                if options.sampleMerged {
                    let whole = state.composited.similarRegion(x: point.pixelX, y: point.pixelY, threshold: threshold, contiguous: true)
                    region = whole.cropped(layer.frame)
                } else {
                    region = layer.raster.similarRegion(x: local.pixelX, y: local.pixelY, threshold: threshold, contiguous: true)
                }
                if let limit, var clipped = region {
                    clipped.combine(limit, .intersect)
                    region = clipped
                }
            } else {
                region = limit
            }
            if let region, region.isEmpty { return }
            state.layers[index].raster.paint(color, mask: region, amount: Int(options.opacity * 255))
        }
    }

    private func pick(_ point: PhotoPoint, background: Bool) {
        guard state.bounds.contains(point.pixelX, point.pixelY) else { return }
        let one = PhotoRect(x: point.pixelX, y: point.pixelY, width: 1, height: 1)
        let sampled: PhotoRaster
        if session.options.sampleMerged {
            let shifted = state.layers.map { layer -> PhotoLayer in
                var copy = layer
                copy.raster = layer.raster.cropped(one.offset(-layer.x, -layer.y))
                copy.x = 0
                copy.y = 0
                return copy
            }
            sampled = PhotoImageIO.composite(shifted, width: 1, height: 1)
        } else {
            let layer = state.active
            sampled = layer.raster.cropped(one.offset(-layer.x, -layer.y))
        }
        guard var color = sampled.color(x: 0, y: 0), color.a > 0 else { return }
        color.a = 255
        if background { session.background = color } else { session.foreground = color }
    }

    // MARK: Subject

    func removeBackground() {
        if refuseIfLocked() { return }
        finishText()
        finishTransient()
        guard !removingBackground else { return }
        removingBackground = true
        PhotoSession.shared.status = "Removing background…"
        let source = state.active.raster
        let layerID = state.active.id
        Task.detached(priority: .userInitiated) {
            let mask = PhotoVision.foregroundMask(from: source)
            await MainActor.run {
                self.removingBackground = false
                guard let mask else {
                    PhotoSession.shared.status = "No subject was found."
                    return
                }
                var cut = source
                cut.applyCoverage(mask)
                guard self.state.layers.contains(where: { $0.id == layerID }) else { return }
                self.edit("Remove Background") { state in
                    guard let index = state.layers.firstIndex(where: { $0.id == layerID }) else { return }
                    state.layers[index].raster = cut
                    state.layers[index].shape = nil
                    state.selection = nil
                }
                PhotoSession.shared.status = ""
            }
        }
    }

    func selectSubject() {
        finishText()
        finishTransient()
        PhotoSession.shared.status = "Finding subject…"
        let layer = state.active
        let source = layer.raster
        let frame = layer.frame
        let canvasW = state.width, canvasH = state.height
        Task.detached(priority: .userInitiated) {
            let mask = PhotoVision.foregroundMask(from: source)
            await MainActor.run {
                guard let mask else {
                    PhotoSession.shared.status = "No subject was found."
                    return
                }
                var canvas = PhotoMask(width: canvasW, height: canvasH)
                let rect = frame.intersection(PhotoRect(x: 0, y: 0, width: canvasW, height: canvasH))
                if !rect.isEmpty {
                    for y in rect.y..<rect.maxY {
                        for x in rect.x..<rect.maxX {
                            canvas.values[y * canvasW + x] = mask.value(x - frame.x, y - frame.y)
                        }
                    }
                    canvas.updateExtent()
                }
                if canvas.isEmpty {
                    PhotoSession.shared.status = "No subject was found."
                    return
                }
                self.edit("Select Subject") { $0.selection = canvas }
                PhotoSession.shared.status = ""
            }
        }
    }

    // MARK: Files

    func flattenedImage() -> PhotoRaster {
        finishText()
        if gesture == nil, pending != nil { applyTransient() }
        endOpacity()
        endFill()
        endEffect()
        return (previewBase ?? state).composited
    }

    func projectData() -> Data? {
        finishText()
        var layers: [PhotoProject.Layer] = []
        for layer in state.layers {
            guard let png = PhotoImageIO.encode(layer.raster, type: .png) else { return nil }
            layers.append(.init(name: layer.name, x: layer.x, y: layer.y, visible: layer.visible,
                                opacity: layer.opacity, blend: layer.blend, png: png,
                                text: layer.text, rotation: layer.text == nil ? nil : layer.box.rotation,
                                fill: layer.fill, locked: layer.locked, effect: layer.effect))
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try? encoder.encode(PhotoProject(width: state.width, height: state.height, active: state.activeIndex, layers: layers))
    }

    static func projectState(_ data: Data) -> PhotoState? {
        guard let project = try? PropertyListDecoder().decode(PhotoProject.self, from: data),
              PhotoRaster.isValidSize(project.width, project.height), !project.layers.isEmpty else { return nil }
        var layers: [PhotoLayer] = []
        for saved in project.layers {
            guard let raster = PhotoImageIO.decode(saved.png, maxSide: PhotoRaster.maxSide) else { return nil }
            var layer = PhotoLayer(name: saved.name, raster: raster, x: saved.x, y: saved.y, visible: saved.visible,
                                   opacity: PhotoMath.clamp(saved.opacity, 0, 1),
                                   fill: PhotoMath.clamp(saved.fill ?? 1, 0, 1),
                                   locked: saved.locked ?? false, blend: saved.blend,
                                   effect: saved.effect ?? PhotoLayerEffect())
            if let text = saved.text, text.fontSize.isFinite, text.fontSize > 0, text.fontSize <= 8192,
               let source = PhotoTextLayout.raster(text) {
                let rotation = saved.rotation.flatMap { $0.isFinite ? PhotoBox.normalized($0) : nil } ?? 0
                layer.shape = PhotoLayerShape(source: source, width: Double(text.width), height: Double(text.height),
                                              rotation: rotation, text: text, rendered: raster)
            }
            layers.append(layer)
        }
        let active = layers[min(max(project.active, 0), layers.count - 1)].id
        return PhotoState(width: project.width, height: project.height, layers: layers, activeID: active, selection: nil)
    }
}

extension PhotoHistoryEntry {
    init(copying entry: PhotoHistoryEntry, state: PhotoState) {
        id = entry.id
        title = entry.title
        self.state = state
    }
}

/// System subject segmentation used by Remove Background and Select Subject.
enum PhotoVision {
    static func foregroundMask(from raster: PhotoRaster) -> PhotoMask? {
        guard let image = PhotoImageIO.cgImage(raster) else { return nil }
        if let mask = instanceMask(image, width: raster.width, height: raster.height), !mask.isEmpty { return mask }
        return personMask(image, width: raster.width, height: raster.height)
    }

    private static func instanceMask(_ image: CGImage, width: Int, height: Int) -> PhotoMask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        guard let buffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) else { return nil }
        return mask(from: buffer, width: width, height: height)
    }

    private static func personMask(_ image: CGImage, width: Int, height: Int) -> PhotoMask? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }
        return mask(from: buffer, width: width, height: height)
    }

    private static func mask(from buffer: CVPixelBuffer, width: Int, height: Int) -> PhotoMask? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var out = PhotoMask(width: width, height: height)
        for y in 0..<height {
            let sy = min(bh - 1, y * bh / max(1, height))
            for x in 0..<width {
                let sx = min(bw - 1, x * bw / max(1, width))
                let value: UInt8
                if format == kCVPixelFormatType_OneComponent32Float {
                    let row = base.advanced(by: sy * stride).assumingMemoryBound(to: Float.self)
                    value = PhotoMath.byte(Double(row[sx]) * 255)
                } else {
                    let row = base.advanced(by: sy * stride).assumingMemoryBound(to: UInt8.self)
                    value = row[sx]
                }
                out.values[y * width + x] = value
            }
        }
        out.updateExtent()
        return out.isEmpty ? nil : out
    }
}
