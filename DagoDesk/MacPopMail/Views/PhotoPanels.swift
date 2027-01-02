import AppKit
import SwiftUI

// MARK: - Shared pieces

struct PhotoPanelHeader: View {
    let title: String
    @EnvironmentObject private var appearance: AppearanceSettings
    var body: some View {
        Text(title)
            .font(appearance.uiFontHeadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(PhotoTheme.chrome)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(PhotoTheme.line)
                    .frame(height: 1)
            }
    }
}

struct PhotoSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var decimals = 0
    var scale = 1.0
    var suffix = ""
    var onEnd: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                Text(readout).monospacedDigit().foregroundStyle(PhotoTheme.dim)
            }
            Slider(value: $value, in: range) { editing in
                if !editing { onEnd() }
            }
            .labelsHidden()
        }
    }

    private var readout: String { String(format: "%.\(decimals)f", value * scale) + suffix }
}

private struct PhotoIconButton: View {
    let symbol: String
    let help: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
    }
}

private struct PhotoDockTabs: View {
    let titles: [String]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(titles.indices, id: \.self) { index in
                Button { selection = index } label: {
                    Text(titles[index])
                        .font(.system(size: 11, weight: selection == index ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                        .background(selection == index ? PhotoTheme.raised : PhotoTheme.chrome)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Toolbox

struct PhotoToolbox: View {
    @ObservedObject private var session = PhotoSession.shared
    @ObservedObject private var appearance = AppearanceSettings.shared
    private let columns = [GridItem(.adaptive(minimum: 30, maximum: 36), spacing: 2)]

    var body: some View {
        VStack(spacing: 0) {
            PhotoPanelHeader(title: "Tools")
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(PhotoTool.allCases) { tool in toolButton(tool) }
            }
            .padding(6)
            PhotoColorWells().padding(.bottom, 8)
            PhotoTheme.line.frame(height: 1)
            PhotoPanelHeader(title: "Tool Options — " + session.tool.rawValue)
            ScrollView {
                PhotoToolOptionsView()
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(PhotoTheme.panel)
            PhotoMenuFontControls(appearance: appearance)
        }
        .background(PhotoTheme.panel)
    }

    private func toolButton(_ tool: PhotoTool) -> some View {
        let active = session.tool == tool
        return Button { session.tool = tool } label: {
            Image(systemName: tool.symbol)
                .font(.system(size: 13))
                .foregroundStyle(active ? Color.white : PhotoTheme.text)
                .frame(width: 32, height: 28)
                .background(active ? PhotoTheme.accent : PhotoTheme.panel, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.rawValue) (\(tool.key.uppercased()))")
    }
}

private struct PhotoColorWells: View {
    @ObservedObject private var session = PhotoSession.shared

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                well("Background color", $session.background).offset(x: 18, y: 16)
                well("Foreground color", $session.foreground)
            }
            .frame(width: 52, height: 44, alignment: .topLeading)
            VStack(spacing: 2) {
                PhotoIconButton(symbol: "arrow.left.arrow.right", help: "Swap colors (X)") { session.swapColors() }
                PhotoIconButton(symbol: "square.on.square.dashed", help: "Default colors (D)") { session.resetColors() }
            }
        }
    }

    private func well(_ title: String, _ color: Binding<PhotoColor>) -> some View {
        ZStack {
            ColorPicker(title, selection: photoColorBinding(color), supportsOpacity: false)
                .labelsHidden()
            Rectangle()
                .fill(PhotoImageIO.swiftUI(color.wrappedValue))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.7)))
                .allowsHitTesting(false)
        }
        .frame(width: 32, height: 26)
        .clipped()
        .help(title)
    }
}

func photoColorBinding(_ color: Binding<PhotoColor>) -> Binding<Color> {
    Binding(get: { PhotoImageIO.swiftUI(color.wrappedValue) }, set: { color.wrappedValue = PhotoImageIO.color($0) })
}

struct PhotoFontOptions: View {
    @ObservedObject private var session = PhotoSession.shared
    private static let fonts = ["Helvetica", "Helvetica Neue", "Arial", "Avenir Next", "Futura", "Georgia", "Times New Roman",
                                "Courier", "Menlo", "Impact", "Marker Felt", "Chalkboard SE", "Brush Script MT"]
        .filter { NSFont(name: $0, size: 12) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Font", selection: $session.options.fontName) {
                ForEach(Self.fonts, id: \.self) { Text($0).tag($0) }
            }
            PhotoSlider(title: "Size", value: $session.options.fontSize, range: min(6, session.options.fontSize)...max(400, session.options.fontSize), suffix: " px")
            PhotoTextStyleButtons()
        }
    }
}

struct PhotoTextStyleButtons: View {
    @ObservedObject private var session = PhotoSession.shared

    var body: some View {
        HStack(spacing: 4) {
            style("B", "Bold", session.options.bold) { session.options.bold.toggle() }
            style("I", "Italic", session.options.italic) { session.options.italic.toggle() }
            style("U", "Underline", session.options.underline) { session.options.underline.toggle() }
            style("S", "Strikethrough", session.options.strikethrough) { session.options.strikethrough.toggle() }
        }
    }

    private func style(_ title: String, _ help: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: title == "B" ? .bold : .regular))
                .italic(title == "I")
                .underline(title == "U")
                .strikethrough(title == "S")
                .frame(width: 26, height: 22)
                .background(on ? PhotoTheme.accent.opacity(0.7) : PhotoTheme.well, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct PhotoToolOptionsView: View {
    @ObservedObject private var session = PhotoSession.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch session.tool {
            case .rectangleSelect, .ellipseSelect, .lasso: selection
            case .fuzzySelect:
                selection
                threshold
            case .brush, .pencil, .eraser, .clone: paint
            case .bucket, .gradient: fill
            default: other
            }
            Text(session.tool.hint).foregroundStyle(PhotoTheme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Mode", selection: $session.options.selectionMode) {
                ForEach(PhotoSelectionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            PhotoSlider(title: "Feather", value: $session.options.feather, range: 0...100, suffix: " px")
        }
    }

    private var threshold: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotoSlider(title: "Threshold", value: $session.options.threshold, range: 0...255)
            Toggle("Sample merged", isOn: $session.options.sampleMerged)
        }
    }

    private var opacity: some View {
        PhotoSlider(title: "Opacity", value: $session.options.opacity, range: 0.01...1, scale: 100, suffix: "%")
    }

    private var useBackground: some View {
        Toggle("Use background color", isOn: $session.options.useBackground)
    }

    private var paint: some View {
        VStack(alignment: .leading, spacing: 6) {
            opacity
            PhotoSlider(title: "Size", value: $session.options.brushSize, range: 1...500, suffix: " px")
            if session.tool != .pencil {
                PhotoSlider(title: "Hardness", value: $session.options.hardness, range: 0...1, scale: 100, suffix: "%")
            }
            Toggle("Square tip", isOn: $session.options.squareBrush)
            if session.tool == .brush || session.tool == .pencil { useBackground }
        }
    }

    private var fill: some View {
        VStack(alignment: .leading, spacing: 6) {
            opacity
            useBackground
            if session.tool == .bucket {
                Toggle("Fill whole selection", isOn: $session.options.fillWholeSelection)
                if !session.options.fillWholeSelection { threshold }
            } else {
                Picker("Shape", selection: $session.options.radialGradient) {
                    Text("Linear").tag(false)
                    Text("Radial").tag(true)
                }
                Toggle("Fade to transparent", isOn: $session.options.gradientToTransparent)
            }
        }
    }

    @ViewBuilder
    private var other: some View {
        switch session.tool {
        case .flip:
            Picker("Direction", selection: $session.options.flipVertical) {
                Text("Horizontal").tag(false)
                Text("Vertical").tag(true)
            }
            .pickerStyle(.radioGroup)
        case .scale:
            Toggle("Keep proportions", isOn: $session.options.keepAspect)
            Button("Enter Size…") { session.current?.present(.scaleLayer) }
        case .rotate:
            Button("Enter Angle…") { session.current?.present(.rotateLayer) }
        case .move:
            Toggle("Pick a layer by clicking it", isOn: $session.options.movePickedLayer)
        case .picker:
            Toggle("Pick background color", isOn: $session.options.pickBackground)
            Toggle("Sample merged", isOn: $session.options.sampleMerged)
        case .text:
            PhotoFontOptions()
        case .crop:
            Button("Crop to Selection") { session.current?.cropToSelection() }
        default:
            EmptyView()
        }
    }
}

// MARK: - Right docks

struct PhotoDocks: View {
    @ObservedObject private var session = PhotoSession.shared
    @ObservedObject private var appearance = AppearanceSettings.shared
    @AppStorage("dagodesk.photo.upperDock") private var upper = 0
    @AppStorage("dagodesk.photo.lowerDock") private var lower = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                PhotoDockTabs(titles: ["Brushes", "Colors", "Character"], selection: $upper)
                Group {
                    if upper == 2 { PhotoCharacterPanel() }
                    else if upper == 1 { PhotoColorsPanel() }
                    else { PhotoBrushesPanel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(PhotoTheme.panel)
            }
            .frame(height: 250)
            PhotoTheme.line.frame(height: 1)
            VStack(spacing: 0) {
                PhotoDockTabs(titles: ["Layers", "History"], selection: $lower)
                lowerDock
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(PhotoTheme.panel)
            }
        }
        .background(PhotoTheme.panel)
    }

    @ViewBuilder
    private var lowerDock: some View {
        if let document = session.current {
            if lower == 1 { PhotoHistoryPanel(document: document) } else { PhotoLayersPanel(document: document) }
        } else {
            Text("No image open").foregroundStyle(PhotoTheme.dim).padding(10)
        }
    }
}

private struct PhotoBrushesPanel: View {
    @ObservedObject private var session = PhotoSession.shared
    private let columns = [GridItem(.adaptive(minimum: 44, maximum: 52), spacing: 4)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(PhotoBrushPreset.all) { preset in presetButton(preset) }
                }
                PhotoSlider(title: "Size", value: $session.options.brushSize, range: 1...500, suffix: " px")
                PhotoSlider(title: "Hardness", value: $session.options.hardness, range: 0...1, scale: 100, suffix: "%")
            }
            .padding(8)
        }
    }

    private func presetButton(_ preset: PhotoBrushPreset) -> some View {
        let options = session.options
        let active = options.brushSize == preset.size && options.hardness == preset.hardness && options.squareBrush == preset.square
        let diameter = CGFloat(min(32, max(6, preset.size * 0.4)))
        return Button {
            session.options.brushSize = preset.size
            session.options.hardness = preset.hardness
            session.options.squareBrush = preset.square
            if !session.tool.isPaint { session.tool = .brush }
        } label: {
            RoundedRectangle(cornerRadius: preset.square ? 1 : diameter / 2)
                .fill(Color.white)
                .frame(width: diameter, height: diameter)
                .blur(radius: CGFloat(1 - preset.hardness) * diameter / 5)
                .frame(width: 46, height: 42)
                .background(active ? PhotoTheme.accent.opacity(0.6) : PhotoTheme.well, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(preset.name)
    }
}

private struct PhotoColorsPanel: View {
    @ObservedObject private var session = PhotoSession.shared
    @State private var editsBackground = false
    @State private var hex = ""
    private static let swatchValues: [UInt32] = [
        0x000000, 0x555555, 0xAAAAAA, 0xFFFFFF, 0xE53935, 0xFB8C00, 0xFDD835, 0x43A047,
        0x00ACC1, 0x1E88E5, 0x5E35B1, 0xD81B60, 0x8D6E63, 0xFFE0B2, 0x2E7D32, 0x0D47A1
    ]
    private static let swatches = swatchValues.map { PhotoColor(hex: $0) }

    private var target: Binding<PhotoColor> { editsBackground ? $session.background : $session.foreground }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("", selection: $editsBackground) {
                        Text("Foreground").tag(false)
                        Text("Background").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    ColorPicker("", selection: photoColorBinding(target), supportsOpacity: false).labelsHidden()
                }
                channel("Red", \.r)
                channel("Green", \.g)
                channel("Blue", \.b)
                hexRow
                Text("Swatches").foregroundStyle(PhotoTheme.dim)
                swatches
            }
            .padding(8)
        }
    }

    private func channel(_ title: String, _ path: WritableKeyPath<PhotoColor, UInt8>) -> some View {
        let binding = Binding<Double>(
            get: { Double(target.wrappedValue[keyPath: path]) },
            set: { target.wrappedValue[keyPath: path] = PhotoMath.byte($0) }
        )
        return PhotoSlider(title: title, value: binding, range: 0...255)
    }

    private var hexRow: some View {
        HStack {
            Text("Hex")
            TextField("Hex", text: $hex)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit {
                    if let color = PhotoColor(hexString: hex) { target.wrappedValue = color }
                    hex = target.wrappedValue.hexString
                }
        }
        .onAppear { hex = target.wrappedValue.hexString }
        .onChange(of: target.wrappedValue) { _, color in hex = color.hexString }
    }

    private var swatches: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 20, maximum: 24), spacing: 3)], spacing: 3) {
            ForEach(Self.swatches, id: \.self) { color in
                Button { session.foreground = color } label: {
                    Rectangle().fill(PhotoImageIO.swiftUI(color)).frame(height: 20)
                        .overlay(Rectangle().strokeBorder(Color.black.opacity(0.4)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct PhotoCharacterPanel: View {
    @ObservedObject private var session = PhotoSession.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                PhotoFontOptions()
                HStack {
                    Text("Color")
                    ColorPicker("", selection: photoColorBinding($session.foreground), supportsOpacity: false)
                        .labelsHidden()
                    Spacer()
                }
            }
            .padding(8)
        }
    }
}

private struct PhotoLayersPanel: View {
    @ObservedObject var document: PhotoDocument
    @ObservedObject private var session = PhotoSession.shared
    @EnvironmentObject private var appearance: AppearanceSettings
    @AppStorage("dagodesk.photo.layerAdjustOpen") private var adjustOpen = false

    var body: some View {
        GeometryReader { geo in
            let buttonsHeight: CGFloat = 26
            let divider: CGFloat = 1
            let collapsedHeight: CGFloat = 164
            let listFloor: CGFloat = 100
            let listReserve = max(listFloor, (geo.size.height * 0.45).rounded(.down))
            let roomForUpper = max(96, geo.size.height - buttonsHeight - divider - listFloor)
            let expandedHeight = min(max(collapsedHeight, geo.size.height - listReserve - buttonsHeight - divider), roomForUpper)
            let upperHeight = adjustOpen ? expandedHeight : min(collapsedHeight, roomForUpper)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        properties
                            .padding(6)
                        PhotoTheme.line.frame(height: 1)
                        adjustHeader
                        if adjustOpen {
                            VStack(alignment: .leading, spacing: 8) {
                                transform
                                PhotoTheme.line.frame(height: 1)
                                quickActions
                                PhotoTheme.line.frame(height: 1)
                                effects
                            }
                            .padding(8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(height: upperHeight)
                .clipped()
                .background(PhotoTheme.panel)
                PhotoTheme.line.frame(height: 1)
                HStack(spacing: 0) {
                    DocumentTabSaveDot(tabID: PhotoProjectStore.shared.selectedID, kind: .photo)
                        .frame(width: 14, height: 14)
                        .help("Drag this image onto the Video tab to add it to the Video Project Bin")
                    Spacer(minLength: 0)
                }
                .padding(.leading, 4)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PhotoTheme.well)
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(document.state.layers.reversed())) { layer in
                            PhotoLayerRow(document: document, layer: layer, active: layer.id == document.state.activeID)
                            if layer.effect.enabled {
                                effectRow(layer)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                .background(PhotoTheme.well)
                .overlay {
                    if session.layersDropTargeted {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .background(appearance.mailboxIconColor.opacity(0.12))
                            .padding(4)
                            .allowsHitTesting(false)
                    }
                }
                buttons
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            PhotoLayerDropRegionProbe(active: true)
        }
        .onDisappear {
            session.layersDropTargeted = false
        }
    }

    private var adjustHeader: some View {
        Button { adjustOpen.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: adjustOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                Text("Transform")
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(PhotoTheme.chrome)
        .help(adjustOpen ? "Hide transform, quick actions, and layer effect" : "Show transform, quick actions, and layer effect")
    }

    private var properties: some View {
        let layer = document.activeLayer
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Properties").font(.system(size: 11, weight: .semibold))
                Spacer()
                PhotoIconButton(symbol: layer.locked ? "lock.fill" : "lock.open",
                                help: layer.locked ? "Unlock layer" : "Lock layer") {
                    document.toggleLock()
                }
            }
            Picker("Mode", selection: Binding(get: { layer.blend }, set: { document.setBlend($0) })) {
                ForEach(PhotoBlendMode.allCases) { Text($0.rawValue).tag($0) }
            }
            PhotoSlider(title: "Opacity", value: Binding(get: { document.activeLayer.opacity }, set: { document.setOpacity($0) }),
                        range: 0...1, scale: 100, suffix: "%", onEnd: { document.endOpacity() })
            PhotoSlider(title: "Fill", value: Binding(get: { document.activeLayer.fill }, set: { document.setFill($0) }),
                        range: 0...1, scale: 100, suffix: "%", onEnd: { document.endFill() })
        }
    }

    private var transform: some View {
        let layer = document.activeLayer
        let box = layer.box
        return VStack(alignment: .leading, spacing: 6) {
            Text("Transform").font(.system(size: 11, weight: .semibold))
            HStack(spacing: 6) {
                PhotoIntField(title: "W", value: Int(box.width.rounded()), enabled: !layer.locked) {
                    document.setActiveTransform(width: $0, keepAspect: session.options.keepAspect)
                }
                PhotoIntField(title: "H", value: Int(box.height.rounded()), enabled: !layer.locked) {
                    document.setActiveTransform(height: $0, keepAspect: session.options.keepAspect)
                }
            }
            HStack(spacing: 6) {
                PhotoIntField(title: "X", value: layer.x, enabled: !layer.locked) {
                    document.setActiveTransform(x: $0, keepAspect: session.options.keepAspect)
                }
                PhotoIntField(title: "Y", value: layer.y, enabled: !layer.locked) {
                    document.setActiveTransform(y: $0, keepAspect: session.options.keepAspect)
                }
            }
            PhotoIntField(title: "Rotate", value: Int(box.rotation.rounded()), enabled: !layer.locked, suffix: "°") {
                document.setActiveTransform(rotation: Double($0), keepAspect: session.options.keepAspect)
            }
            Toggle("Keep proportions", isOn: $session.options.keepAspect)
            HStack(spacing: 4) {
                Button("Flip H") { document.flipLayer(horizontal: true) }
                    .disabled(layer.locked)
                Button("Flip V") { document.flipLayer(horizontal: false) }
                    .disabled(layer.locked)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quick Actions").font(.system(size: 11, weight: .semibold))
            HStack(spacing: 4) {
                Button("Remove Background") { document.removeBackground() }
                    .disabled(document.activeLayer.locked)
                Button("Select Subject") { document.selectSubject() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var effects: some View {
        let effect = document.activeLayer.effect
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Layer Effect").font(.system(size: 11, weight: .semibold))
                Spacer()
                Toggle("On", isOn: Binding(
                    get: { document.activeLayer.effect.enabled },
                    set: { value in document.setEffect({ $0.enabled = value }, commitNow: true) }
                ))
                .toggleStyle(.checkbox)
            }
            Picker("Effect", selection: Binding(
                get: { document.activeLayer.effect.kind },
                set: { kind in document.setEffect({ $0.kind = kind }, commitNow: true) }
            )) {
                ForEach(PhotoLayerEffectKind.allCases) { Text($0.rawValue).tag($0) }
            }
            PhotoSlider(title: "Effect Opacity", value: Binding(
                get: { document.activeLayer.effect.opacity },
                set: { value in document.setEffect { $0.opacity = value } }
            ), range: 0...1, scale: 100, suffix: "%", onEnd: { document.endEffect() })
            PhotoSlider(title: "Radius", value: Binding(
                get: { document.activeLayer.effect.radius },
                set: { value in document.setEffect { $0.radius = value } }
            ), range: 0...40, suffix: " px", onEnd: { document.endEffect() })
            if effect.kind == .dropShadow {
                PhotoSlider(title: "Offset X", value: Binding(
                    get: { document.activeLayer.effect.offsetX },
                    set: { value in document.setEffect { $0.offsetX = value } }
                ), range: -40...40, suffix: " px", onEnd: { document.endEffect() })
                PhotoSlider(title: "Offset Y", value: Binding(
                    get: { document.activeLayer.effect.offsetY },
                    set: { value in document.setEffect { $0.offsetY = value } }
                ), range: -40...40, suffix: " px", onEnd: { document.endEffect() })
            }
        }
    }

    private func effectRow(_ layer: PhotoLayer) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.lefthalf.filled")
                .frame(width: 24)
            Text(layer.effect.kind.rawValue)
                .font(.system(size: 11))
                .foregroundStyle(PhotoTheme.dim)
            Spacer()
        }
        .padding(.leading, 28)
        .frame(height: 20)
        .background(PhotoTheme.panel)
        .onTapGesture { document.chooseLayer(layer.id) }
    }

    private var buttons: some View {
        let count = document.state.layers.count
        let index = document.state.activeIndex
        return HStack(spacing: 2) {
            PhotoIconButton(symbol: "plus", help: "New layer") { document.addLayer() }
            PhotoIconButton(symbol: "plus.square.on.square", help: "Duplicate layer") { document.duplicateLayer() }
            PhotoIconButton(symbol: "arrow.up", help: "Raise layer", enabled: index < count - 1) { document.moveLayer(by: 1) }
            PhotoIconButton(symbol: "arrow.down", help: "Lower layer", enabled: index > 0) { document.moveLayer(by: -1) }
            PhotoIconButton(symbol: "square.stack.3d.down.right", help: "Merge down", enabled: index > 0) { document.mergeDown() }
            Spacer(minLength: 0)
            PhotoIconButton(symbol: "trash", help: "Delete layer", enabled: count > 1) { document.deleteLayer() }
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(PhotoTheme.chrome)
    }
}

private struct PhotoLayerRow: View {
    let document: PhotoDocument
    let layer: PhotoLayer
    let active: Bool
    @State private var renaming = false
    @State private var draft = ""
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 6) {
            PhotoIconButton(symbol: layer.visible ? "eye" : "eye.slash", help: "Show or hide layer") { document.toggleVisibility(layer.id) }
            PhotoIconButton(symbol: layer.locked ? "lock.fill" : "lock.open", help: layer.locked ? "Unlock layer" : "Lock layer") {
                document.toggleLock(layer.id)
            }
            thumbnail
            name
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 38)
        .background(active ? PhotoTheme.accent.opacity(0.55) : PhotoTheme.panel)
        .contentShape(Rectangle())
        .onTapGesture { document.chooseLayer(layer.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { startRename() })
        .contextMenu { menu }
        .draggable(layer.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            if let raw = items.first, let id = UUID(uuidString: raw) {
                document.moveLayer(id, to: layer.id)
                return true
            }
            // A file drop can land on the row because reorder made the row a drop target.
            return insertDroppedImages()
        } isTargeted: { targeted in
            dropTargeted = targeted
        }
        .onDrop(of: [.fileURL, .png, .tiff, .jpeg], isTargeted: $dropTargeted) { _ in
            insertDroppedImages()
        }
        .overlay {
            if dropTargeted {
                Rectangle()
                    .strokeBorder(PhotoTheme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private var thumbnail: some View {
        ZStack {
            Color(white: 0.5)
            if let image = document.thumbnail(for: layer) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: 32, height: 32)
    }

    @ViewBuilder
    private var name: some View {
        if renaming {
            TextField("Name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    renaming = false
                    document.renameLayer(layer.id, draft)
                }
                .onExitCommand { renaming = false }
        } else {
            Text(layer.name).lineLimit(1)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if layer.text != nil {
            Button("Edit Text") {
                PhotoSession.shared.tool = .text
                document.beginText(at: layer.center, editing: layer)
            }
        }
        Button("Rename") { startRename() }
        Button("Duplicate") { document.selectLayer(layer.id); document.duplicateLayer() }
        Button("Merge Down") { document.selectLayer(layer.id); document.mergeDown() }
        Button("Alpha to Selection") { document.selectLayer(layer.id); document.selectAlpha() }
        Button(layer.locked ? "Unlock" : "Lock") { document.toggleLock(layer.id) }
        Button("Delete") { document.selectLayer(layer.id); document.deleteLayer() }
    }

    private func startRename() {
        draft = layer.name
        renaming = true
    }

    /// Reads the drag pasteboard so a picture dropped on the row becomes a layer.
    private func insertDroppedImages() -> Bool {
        let board = NSPasteboard(name: .drag)
        let files = PhotoPasteboard.files(in: board)
        if !files.isEmpty {
            PhotoSession.shared.openMany(files, asLayer: true)
            return true
        }
        let images = PhotoPasteboard.images(in: board)
        guard !images.isEmpty else { return false }
        for image in images {
            PhotoSession.shared.open(data: image.data, name: image.name, asLayer: true)
        }
        return true
    }
}

private struct PhotoIntField: View {
    let title: String
    let value: Int
    var enabled = true
    var suffix = ""
    let commit: (Int) -> Void
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(PhotoTheme.dim)
            TextField(title, text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .disabled(!enabled)
                .onSubmit { apply() }
            if !suffix.isEmpty { Text(suffix).foregroundStyle(PhotoTheme.dim) }
        }
        .onAppear { draft = String(value) }
        .onChange(of: value) { _, next in draft = String(next) }
    }

    private func apply() {
        guard let parsed = Int(draft.trimmingCharacters(in: .whitespaces)) else {
            draft = String(value)
            return
        }
        if parsed != value { commit(parsed) }
        else { draft = String(value) }
    }
}

private struct PhotoHistoryPanel: View {
    @ObservedObject var document: PhotoDocument

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(document.history.enumerated()), id: \.element.id) { index, entry in
                            row(index, entry.title).id(index)
                        }
                    }
                }
                .onChange(of: document.position) { _, position in reader.scrollTo(position) }
            }
            .background(PhotoTheme.well)
            HStack {
                PhotoIconButton(symbol: "arrow.uturn.backward", help: "Undo", enabled: document.canUndo) { document.undo() }
                PhotoIconButton(symbol: "arrow.uturn.forward", help: "Redo", enabled: document.canRedo) { document.redo() }
                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(PhotoTheme.chrome)
        }
    }

    private func row(_ index: Int, _ title: String) -> some View {
        Text(title)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(index == document.position ? PhotoTheme.accent.opacity(0.55) : Color.clear)
            .opacity(index > document.position ? 0.45 : 1)
            .contentShape(Rectangle())
            .onTapGesture { document.jump(to: index) }
    }
}
