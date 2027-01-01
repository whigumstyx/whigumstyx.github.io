import AppKit
import SwiftUI

// MARK: - Menu bar

struct PhotoMenuItem: Identifiable {
    let id = UUID()
    var title: String
    var shortcut = ""
    var enabled = true
    var checked = false
    var children: [PhotoMenuItem] = []
    var action: (() -> Void)?

    static var divider: PhotoMenuItem { PhotoMenuItem(title: "") }
}

struct PhotoMenuBar: View {
    @ObservedObject private var session = PhotoSession.shared
    @EnvironmentObject private var appearance: AppearanceSettings

    private static let names = ["File", "Edit", "Select", "View", "Image", "Layer", "Colors", "Tools", "Filters"]

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "photo")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)
                .padding(.leading, 10)
                .padding(.trailing, 6)
            Text("Photo")
                .font(photoTitleFont)
                .padding(.trailing, 8)
            ForEach(Self.names, id: \.self) { name in
                PhotoMenuButton(title: name) { PhotoCommands.items(name) }
            }
            Spacer(minLength: 4)
            sideToggle("sidebar.left", "Toolbox", session.showsToolbox) { session.showsToolbox.toggle() }
            sideToggle("sidebar.right", "Panels", session.showsPanels) { session.showsPanels.toggle() }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
        .contextMenu { PhotoMenuFontMenu(appearance: appearance) }
    }

    /// Keeps the previous headline until the Photo menu font is changed.
    private var photoTitleFont: Font {
        appearance.photoMenuFontUsesDefault
            ? appearance.uiFontHeadline
            : appearance.font(named: appearance.photoMenuFontName, size: appearance.photoMenuFontSize, weight: .semibold)
    }

    private func sideToggle(_ symbol: String, _ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

/// A flat title that opens a native menu built when it is clicked.
private struct PhotoMenuButton: View {
    let title: String
    let items: () -> [PhotoMenuItem]
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        Button {
            PhotoMenuPopUp.show(items())
        } label: {
            Text(title)
                .font(menuTitleFont)
                .padding(.horizontal, 7)
                .frame(height: menuTitleHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var menuTitleFont: Font {
        appearance.photoMenuFontUsesDefault ? .system(size: 12) : appearance.photoMenuFont
    }

    private var menuTitleHeight: CGFloat {
        max(24, CGFloat(appearance.photoMenuFontSize) + 12)
    }
}

/// Family and size for the Photo menu bar and the menus that open from it.
struct PhotoMenuFontMenu: View {
    @ObservedObject var appearance: AppearanceSettings

    var body: some View {
        Menu("Font") {
            Menu("Family") {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Toggle(name, isOn: familyBinding(name))
                }
            }
            Menu("Size") {
                ForEach(AppearanceSettings.photoMenuSizes, id: \.self) { value in
                    Toggle("\(Int(value)) pt", isOn: sizeBinding(value))
                }
            }
        }
    }

    private func familyBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { appearance.photoMenuFontName == name },
            set: { on in
                if on { appearance.photoMenuFontName = name }
            }
        )
    }

    private func sizeBinding(_ value: Double) -> Binding<Bool> {
        Binding(
            get: { appearance.photoMenuFontSize == value },
            set: { on in
                if on { appearance.photoMenuFontSize = value }
            }
        )
    }
}

/// Collapsible Fonts strip for the Photo menu bar and its menus.
struct PhotoMenuFontControls: View {
    @ObservedObject var appearance: AppearanceSettings
    @AppStorage("dagodesk.photo.menuFontControlsExpanded") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text("Fonts")
                        .font(appearance.uiFontHeadline)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse Photo menu fonts" : "Expand Photo menu fonts")

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Menu")
                        .font(appearance.fontControlHeaderFont)
                        .foregroundStyle(.secondary)
                    Picker("Photo menu family", selection: $appearance.photoMenuFontName) {
                        ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Picker("Photo menu size", selection: $appearance.photoMenuFontSize) {
                        ForEach(AppearanceSettings.photoMenuSizes, id: \.self) { value in
                            Text("\(Int(value)) pt").tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .innerLineShadow()
    }
}

private final class PhotoMenuTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }
}

@MainActor
enum PhotoMenuPopUp {
    static func show(_ items: [PhotoMenuItem]) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let content = window.contentView else { return }
        let menu = build(items, title: "")
        var point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        point.y += content.isFlipped ? 12 : -12
        point.x -= 10
        menu.popUp(positioning: nil, at: point, in: content)
    }

    private static func build(_ items: [PhotoMenuItem], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for item in items {
            if item.title.isEmpty {
                menu.addItem(.separator())
                continue
            }
            let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            applyTitle(item, to: entry)
            entry.isEnabled = item.enabled
            entry.state = item.checked ? .on : .off
            if !item.children.isEmpty {
                entry.submenu = build(item.children, title: item.title)
            } else if let action = item.action {
                let target = PhotoMenuTarget(action)
                entry.target = target
                entry.representedObject = target
                entry.action = #selector(PhotoMenuTarget.run(_:))
            }
            menu.addItem(entry)
        }
        return menu
    }

    /// Default keeps the native menu font. A chosen family or size is drawn on every item.
    private static func applyTitle(_ item: PhotoMenuItem, to entry: NSMenuItem) {
        let appearance = AppearanceSettings.shared
        let custom = !appearance.photoMenuFontUsesDefault
        guard custom || !item.shortcut.isEmpty else { return }
        let font = custom ? appearance.photoMenuNSFont : NSFont.menuFont(ofSize: 0)
        if item.shortcut.isEmpty {
            entry.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: font])
            return
        }
        let style = NSMutableParagraphStyle()
        let tab = max(260, CGFloat(appearance.photoMenuFontSize) * 22)
        style.tabStops = [NSTextTab(textAlignment: .right, location: tab)]
        entry.attributedTitle = NSAttributedString(string: item.title + "\t" + item.shortcut, attributes: [
            .paragraphStyle: style, .font: font
        ])
    }
}

@MainActor
enum PhotoCommands {
    private static var session: PhotoSession { .shared }

    static func items(_ menu: String) -> [PhotoMenuItem] {
        session.current?.finishText()
        switch menu {
        case "File": return file()
        case "Edit": return edit()
        case "Select": return select()
        case "View": return view()
        case "Image": return image()
        case "Layer": return layer()
        case "Colors": return adjustments(PhotoAdjustment.colors)
        case "Tools": return tools()
        case "Filters": return adjustments(PhotoAdjustment.filters)
        default: return []
        }
    }

    private static func doc(_ title: String, _ shortcut: String = "", enabled: Bool = true, checked: Bool = false,
                            _ action: @escaping (PhotoDocument) -> Void) -> PhotoMenuItem {
        PhotoMenuItem(title: title, shortcut: shortcut, enabled: session.current != nil && enabled, checked: checked) {
            if let current = PhotoSession.shared.current { action(current) }
        }
    }

    private static func app(_ title: String, _ shortcut: String = "", checked: Bool = false, _ action: @escaping (PhotoSession) -> Void) -> PhotoMenuItem {
        PhotoMenuItem(title: title, shortcut: shortcut, checked: checked) { action(PhotoSession.shared) }
    }

    private static func file() -> [PhotoMenuItem] {
        var items = [
            app("New…", "⌘N") { $0.showsNewImage = true },
            app("Create from Clipboard") { $0.paste(asNewImage: true) },
            app("Open…", "⌘O") { $0.openPanel() },
            doc("Open as Layer…") { _ in PhotoSession.shared.openPanel(asLayer: true) },
            .divider,
            doc("Save", "⌘S") { PhotoSession.shared.save($0) },
            doc("Save As…") { PhotoSession.shared.saveAs($0) },
            doc("Export As…", "⇧⌘S") { $0.present(.export) },
            doc("Export to PDF") { PhotoSession.shared.exportToPDF($0) }
        ]
        if session.current?.onApply != nil {
            items.append(doc("Update in DagoDesk") { _ in PhotoSession.shared.applyBack() })
        }
        items.append(.divider)
        items.append(doc("Close", "⌘W") { PhotoSession.shared.close($0) })
        return items
    }

    private static func edit() -> [PhotoMenuItem] {
        let d = session.current
        return [
            doc("Undo", "⌘Z", enabled: d?.canUndo == true) { $0.undo() },
            doc("Redo", "⇧⌘Z", enabled: d?.canRedo == true) { $0.redo() },
            .divider,
            doc("Cut", "⌘X") { $0.cut() },
            doc("Copy", "⌘C") { $0.copy() },
            doc("Copy Visible", "⇧⌘C") { $0.copy(merged: true) },
            app("Paste as New Layer", "⌘V") { $0.paste() },
            app("Paste as New Image", "⇧⌘V") { $0.paste(asNewImage: true) },
            doc("Clear", "⌫") { $0.clearSelection() },
            .divider,
            doc("Fill with Foreground Color") { $0.fill(PhotoSession.shared.foreground) },
            doc("Fill with Background Color") { $0.fill(PhotoSession.shared.background) }
        ]
    }

    private static func select() -> [PhotoMenuItem] {
        let has = session.current?.hasSelection == true
        return [
            doc("All", "⌘A") { $0.selectAll() },
            doc("None", "⇧⌘A", enabled: has) { $0.selectNone() },
            doc("Invert", "⌘I") { $0.invertSelection() },
            doc("From Layer Alpha") { $0.selectAlpha() },
            .divider,
            doc("Feather…", enabled: has) { $0.present(.featherSelection) },
            doc("Grow…", enabled: has) { $0.present(.selectionSize(grow: true)) },
            doc("Shrink…", enabled: has) { $0.present(.selectionSize(grow: false)) }
        ]
    }

    private static func view() -> [PhotoMenuItem] {
        let d = session.current
        return [
            doc("Zoom In", "+") { $0.setZoom($0.zoom * 1.25) },
            doc("Zoom Out", "-") { $0.setZoom($0.zoom / 1.25) },
            doc("Actual Size (100%)", "1") { $0.pan = .zero; $0.setZoom(1) },
            doc("Fit Image in Window", "0") { $0.fit() },
            .divider,
            doc("Show Rulers", checked: d?.showRulers == true) { $0.showRulers.toggle() },
            doc("Show Selection", checked: d?.showSelection == true) { $0.showSelection.toggle() },
            doc("Show Layer Boundary", checked: d?.showLayerBounds == true) { $0.showLayerBounds.toggle() },
            doc("Show Grid", checked: d?.showGrid == true) { $0.showGrid.toggle() },
            .divider,
            app("Show Toolbox", checked: session.showsToolbox) { $0.showsToolbox.toggle() },
            app("Show Panels", checked: session.showsPanels) { $0.showsPanels.toggle() }
        ]
    }

    private static func image() -> [PhotoMenuItem] {
        let transform = [
            doc("Flip Horizontally") { $0.flipImage(horizontal: true) },
            doc("Flip Vertically") { $0.flipImage(horizontal: false) },
            .divider,
            doc("Rotate 90° Clockwise") { $0.turnImage(1) },
            doc("Rotate 90° Counter-Clockwise") { $0.turnImage(3) },
            doc("Rotate 180°") { $0.turnImage(2) }
        ]
        return [
            doc("Duplicate") { current in
                PhotoSession.shared.add(PhotoDocument(name: "Copy of " + current.name, state: current.state))
            },
            PhotoMenuItem(title: "Transform", enabled: session.current != nil, children: transform),
            .divider,
            doc("Canvas Size…") { $0.present(.canvasSize) },
            doc("Scale Image…") { $0.present(.scaleImage) },
            doc("Crop to Selection", enabled: session.current?.hasSelection == true) { $0.cropToSelection() },
            .divider,
            doc("Flatten Image") { $0.flatten() }
        ]
    }

    private static func layer() -> [PhotoMenuItem] {
        let state = session.current?.state
        let count = state?.layers.count ?? 0
        let index = state?.activeIndex ?? 0
        let transform = [
            doc("Flip Horizontally") { $0.flipLayer(horizontal: true) },
            doc("Flip Vertically") { $0.flipLayer(horizontal: false) },
            .divider,
            doc("Rotate 90° Clockwise") { $0.turnLayer(1) },
            doc("Rotate 90° Counter-Clockwise") { $0.turnLayer(3) },
            doc("Rotate 180°") { $0.turnLayer(2) },
            doc("Arbitrary Rotation…") { $0.present(.rotateLayer) }
        ]
        return [
            doc("New Layer") { $0.addLayer() },
            doc("New Layer with Background Color") { $0.addLayer(fill: PhotoSession.shared.background) },
            doc("New from Visible") { $0.newLayerFromVisible() },
            doc("Duplicate Layer") { $0.duplicateLayer() },
            doc("Delete Layer", enabled: count > 1) { $0.deleteLayer() },
            .divider,
            doc("Raise Layer", enabled: index < count - 1) { $0.moveLayer(by: 1) },
            doc("Lower Layer", enabled: index > 0) { $0.moveLayer(by: -1) },
            doc("Layer to Top", enabled: index < count - 1) { $0.moveLayer(by: count) },
            doc("Layer to Bottom", enabled: index > 0) { $0.moveLayer(by: -count) },
            doc("Merge Down", enabled: index > 0) { $0.mergeDown() },
            .divider,
            PhotoMenuItem(title: "Transform", enabled: state != nil, children: transform),
            doc("Scale Layer…") { $0.present(.scaleLayer) },
            doc("Layer to Image Size") { $0.layerToImageSize() },
            doc("Crop to Content") { $0.trimLayer() },
            .divider,
            doc("Show Layer", checked: state?.active.visible == true) { $0.toggleVisibility($0.state.activeID) }
        ]
    }

    private static func adjustments(_ kinds: [PhotoAdjustment]) -> [PhotoMenuItem] {
        kinds.map { kind in
            let instant = kind.parameters.isEmpty
            return doc(instant ? kind.rawValue : kind.rawValue + "…") { document in
                if instant { document.apply(kind, []) } else { document.present(.adjustment(kind)) }
            }
        }
    }

    private static func tools() -> [PhotoMenuItem] {
        func group(_ title: String, _ list: [PhotoTool]) -> PhotoMenuItem {
            PhotoMenuItem(title: title, children: list.map { tool in
                app(tool.rawValue, tool.key.uppercased(), checked: session.tool == tool) { $0.tool = tool }
            })
        }
        return [
            group("Selection Tools", [.rectangleSelect, .ellipseSelect, .lasso, .fuzzySelect]),
            group("Paint Tools", [.bucket, .gradient, .pencil, .brush, .eraser, .clone]),
            group("Transform Tools", [.move, .crop, .rotate, .scale, .flip]),
            .divider,
            app("Text", "T", checked: session.tool == .text) { $0.tool = .text },
            app("Color Picker", "J", checked: session.tool == .picker) { $0.tool = .picker },
            app("Zoom", "Z", checked: session.tool == .zoom) { $0.tool = .zoom },
            app("Pan", "H", checked: session.tool == .hand) { $0.tool = .hand },
            .divider,
            app("Swap Colors", "X") { $0.swapColors() },
            app("Default Colors", "D") { $0.resetColors() }
        ]
    }
}

// MARK: - Dialogs

struct PhotoDialogFrame<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            .padding(10)
            .background(PhotoTheme.raised)
            content().padding(12)
        }
        .frame(width: 300)
        .background(PhotoTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(PhotoTheme.line))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
    }
}

struct PhotoDialogButtons: View {
    var confirm = "OK"
    var usesReturn = true
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Cancel", action: onCancel)
            if usesReturn {
                Button(confirm, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(confirm, action: onConfirm).buttonStyle(.borderedProminent)
            }
        }
        .padding(.top, 4)
    }
}

private struct PhotoSizeFields: View {
    @Binding var width: Int
    @Binding var height: Int
    @Binding var linked: Bool
    let ratio: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Width", Binding(get: { width }, set: { value in
                width = clamp(value)
                if linked { height = clamp(Int((Double(width) / ratio).rounded())) }
            }))
            row("Height", Binding(get: { height }, set: { value in
                height = clamp(value)
                if linked { width = clamp(Int((Double(height) * ratio).rounded())) }
            }))
            Toggle("Keep proportions", isOn: $linked)
        }
    }

    private func clamp(_ value: Int) -> Int { min(max(value, 1), PhotoRaster.maxSide) }

    private func row(_ title: String, _ value: Binding<Int>) -> some View {
        HStack {
            Text(title).frame(width: 50, alignment: .leading)
            TextField(title, value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
            Text("px").foregroundStyle(PhotoTheme.dim)
        }
    }
}

struct PhotoNewImageForm: View {
    @State private var width = 1600
    @State private var height = 1000
    @State private var linked = false
    @State private var fill = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotoSizeFields(width: $width, height: $height, linked: $linked, ratio: Double(width) / Double(max(height, 1)))
            Picker("Fill with", selection: $fill) {
                Text("White").tag(0)
                Text("Background color").tag(1)
                Text("Foreground color").tag(2)
                Text("Transparency").tag(3)
            }
            PhotoDialogButtons(confirm: "Create", onCancel: { PhotoSession.shared.showsNewImage = false }, onConfirm: create)
        }
    }

    private func create() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let session = PhotoSession.shared
        let colors: [PhotoColor?] = [.white, session.background, session.foreground, nil]
        session.newImage(width: width, height: height, fill: colors[fill])
    }
}

struct PhotoDialogView: View {
    @ObservedObject var document: PhotoDocument
    let dialog: PhotoDialog

    var body: some View {
        PhotoDialogFrame(title: title, onClose: { document.closeDialog() }) { form }
    }

    private var title: String {
        switch dialog {
        case .newImage: return "Create a New Image"
        case .scaleImage: return "Scale Image"
        case .canvasSize: return "Set Image Canvas Size"
        case .scaleLayer: return "Scale Layer"
        case .rotateLayer: return "Rotate Layer"
        case .export: return "Export Image"
        case .selectionSize(let grow): return grow ? "Grow Selection" : "Shrink Selection"
        case .featherSelection: return "Feather Selection"
        case .adjustment(let kind): return kind.rawValue
        }
    }

    @ViewBuilder
    private var form: some View {
        switch dialog {
        case .newImage: PhotoNewImageForm()
        case .scaleImage:
            PhotoSizeForm(document: document, width: document.width, height: document.height) { document.scaleImage(width: $0, height: $1) }
        case .canvasSize:
            PhotoSizeForm(document: document, width: document.width, height: document.height, linked: false) { document.resizeCanvas(width: $0, height: $1) }
        case .scaleLayer:
            PhotoSizeForm(document: document, width: document.activeLayer.raster.width, height: document.activeLayer.raster.height) {
                document.scaleLayer(width: $0, height: $1)
            }
        case .rotateLayer:
            PhotoNumberForm(document: document, title: "Angle", range: -180...180, initial: 0, unit: "°") { document.rotateLayer($0) }
        case .export: PhotoExportForm(document: document)
        case .selectionSize(let grow):
            PhotoNumberForm(document: document, title: "Amount", range: 1...100, initial: 5, unit: "px") {
                document.growSelection(grow ? Int($0) : -Int($0))
            }
        case .featherSelection:
            PhotoNumberForm(document: document, title: "Radius", range: 1...100, initial: 8, unit: "px") { document.featherSelection(Int($0)) }
        case .adjustment(let kind):
            PhotoAdjustmentForm(document: document, kind: kind)
        }
    }
}

private struct PhotoSizeForm: View {
    let document: PhotoDocument
    let ratio: Double
    let apply: (Int, Int) -> Void
    @State private var width: Int
    @State private var height: Int
    @State private var linked: Bool

    init(document: PhotoDocument, width: Int, height: Int, linked: Bool = true, apply: @escaping (Int, Int) -> Void) {
        self.document = document
        ratio = Double(width) / Double(max(height, 1))
        self.apply = apply
        _width = State(initialValue: width)
        _height = State(initialValue: height)
        _linked = State(initialValue: linked)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotoSizeFields(width: $width, height: $height, linked: $linked, ratio: ratio)
            PhotoDialogButtons(onCancel: { document.closeDialog() }) {
                NSApp.keyWindow?.makeFirstResponder(nil)
                document.closeDialog()
                apply(width, height)
            }
        }
    }
}

private struct PhotoNumberForm: View {
    let document: PhotoDocument
    let title: String
    let range: ClosedRange<Double>
    let unit: String
    let apply: (Double) -> Void
    @State private var value: Double

    init(document: PhotoDocument, title: String, range: ClosedRange<Double>, initial: Double, unit: String, apply: @escaping (Double) -> Void) {
        self.document = document
        self.title = title
        self.range = range
        self.unit = unit
        self.apply = apply
        _value = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotoSlider(title: title, value: $value, range: range, suffix: unit)
            PhotoDialogButtons(onCancel: { document.closeDialog() }) {
                document.closeDialog()
                apply(value)
            }
        }
    }
}

private struct PhotoExportForm: View {
    let document: PhotoDocument
    @ObservedObject private var session = PhotoSession.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Format", selection: $session.exportFormat) {
                ForEach(PhotoExportFormat.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if session.exportFormat == .jpeg {
                PhotoSlider(title: "Quality", value: $session.exportQuality, range: 0.1...1, scale: 100, suffix: "%")
            }
            if session.exportFormat == .pdf {
                Button("Send to PDF Tab") { PhotoSession.shared.exportToPDF(document) }
            }
            PhotoDialogButtons(confirm: "Export…", onCancel: { document.closeDialog() }) {
                PhotoSession.shared.export(document)
            }
        }
    }
}

private struct PhotoAdjustmentForm: View {
    let document: PhotoDocument
    let kind: PhotoAdjustment
    @State private var values: [Double]
    @State private var previewing = true
    @State private var histogram: [Int] = []

    init(document: PhotoDocument, kind: PhotoAdjustment) {
        self.document = document
        self.kind = kind
        _values = State(initialValue: kind.parameters.map(\.initial))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            graph
            ForEach(Array(kind.parameters.enumerated()), id: \.offset) { index, parameter in
                PhotoSlider(title: parameter.title, value: $values[index], range: parameter.low...parameter.high, decimals: parameter.decimals)
            }
            HStack {
                Toggle("Preview", isOn: $previewing)
                Spacer()
                Button("Reset") { values = kind.parameters.map(\.initial) }
            }
            PhotoDialogButtons(onCancel: { document.closeDialog() }) {
                let chosen = values
                document.closeDialog()
                document.apply(kind, chosen)
            }
        }
        .onAppear(perform: start)
        .onChange(of: values) { _, _ in update() }
        .onChange(of: previewing) { _, _ in update() }
    }

    @ViewBuilder
    private var graph: some View {
        if kind == .levels || kind == .curves {
            PhotoToneGraph(
                histogram: histogram,
                curve: kind == .curves ? PhotoFilters.curveTable(shadows: values[0], midtones: values[1], highlights: values[2]) : nil,
                onDrag: kind == .curves ? { index, value in values[index] = value } : nil
            )
            .frame(height: kind == .curves ? 180 : 70)
        }
    }

    private func start() {
        document.beginPreview()
        if kind == .levels || kind == .curves {
            let layer = document.state.active
            histogram = layer.raster.histogram(mask: document.state.layerMask(layer))
        }
        update()
    }

    private func update() {
        guard document.isPreviewing else { return }
        document.preview(kind, values, enabled: previewing)
    }
}

private struct PhotoToneGraph: View {
    let histogram: [Int]
    let curve: [UInt8]?
    let onDrag: ((Int, Double) -> Void)?

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                drawHistogram(context, size)
                if let curve { drawCurve(context, size, curve) }
            }
            .background(PhotoTheme.well)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in drag(value, geo.size) })
        }
    }

    private func drag(_ value: DragGesture.Value, _ size: CGSize) {
        guard let onDrag, size.width > 0, size.height > 0 else { return }
        let index = min(2, max(0, Int((value.startLocation.x / size.width * 4).rounded()) - 1))
        let level = (1 - Double(value.location.y / size.height)) * 255
        onDrag(index, PhotoMath.clamp(level.rounded(), 0, 255))
    }

    private func drawHistogram(_ context: GraphicsContext, _ size: CGSize) {
        guard let peak = histogram.max(), peak > 0 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (i, count) in histogram.enumerated() {
            let x = CGFloat(i) / 255 * size.width
            let y = size.height * (1 - CGFloat(sqrt(Double(count) / Double(peak))))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(Color(white: 0.45)))
    }

    private func drawCurve(_ context: GraphicsContext, _ size: CGSize, _ curve: [UInt8]) {
        var grid = Path()
        for i in 1...3 {
            let t = CGFloat(i) / 4
            grid.move(to: CGPoint(x: size.width * t, y: 0)); grid.addLine(to: CGPoint(x: size.width * t, y: size.height))
            grid.move(to: CGPoint(x: 0, y: size.height * t)); grid.addLine(to: CGPoint(x: size.width, y: size.height * t))
        }
        context.stroke(grid, with: .color(Color.white.opacity(0.12)), lineWidth: 1)
        var line = Path()
        for i in 0..<256 {
            let point = CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(curve[i]) / 255))
            if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
        }
        context.stroke(line, with: .color(.white), lineWidth: 1.5)
        for i in [64, 128, 192] {
            let point = CGPoint(x: CGFloat(i) / 255 * size.width, y: size.height * (1 - CGFloat(curve[i]) / 255))
            context.fill(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(PhotoTheme.accent))
        }
    }
}
