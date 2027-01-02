import SwiftUI

enum VideoInspectorTab: String, CaseIterable {
    case video
    case masks
    case color
    case audio
    case info

    var symbol: String {
        switch self {
        case .video: return "film"
        case .masks: return "circle.dashed"
        case .color: return "triangle.fill"
        case .audio: return "speaker.wave.2.fill"
        case .info: return "info.circle"
        }
    }

    var help: String {
        switch self {
        case .video: return "Compositing"
        case .masks: return "Masks"
        case .color: return "Color"
        case .audio: return "Audio"
        case .info: return "Info"
        }
    }
}

enum VideoColorSubtab: String, CaseIterable {
    case color = "Color"
    case saturation = "Saturation"
    case exposure = "Exposure"
}

/// Right-side inspector for the selected Video clip. Sits immediately left of the Files column.
struct VideoInspectorPanel: View {
    @ObservedObject var session: VideoEditorSession
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var tab: VideoInspectorTab = .video
    @State private var colorTab: VideoColorSubtab = .color
    @State private var toneRange: String = "Global"
    @State private var audioCategory: String = "All"

    private let panelWidth: CGFloat = 320

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider().overlay(appearance.themeTemplate.hairline)
            if session.selectedTimelineItem == nil {
                Text("Select a clip on the timeline to edit it.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch tab {
                        case .video: compositingTab
                        case .masks: masksTab
                        case .color: colorTabBody
                        case .audio: audioTab
                        case .info: infoTab
                        }
                    }
                    .padding(tab == .masks ? 8 : 10)
                }
            }
            if tab != .info, session.selectedTimelineItem != nil {
                Divider().overlay(appearance.themeTemplate.hairline)
                HStack {
                    Button("Save Effects Preset") { session.saveEffectsPreset() }
                        .buttonStyle(EmulatorBarButtonStyle())
                    Button("Apply Preset") { session.applyEffectsPreset() }
                        .buttonStyle(EmulatorBarButtonStyle())
                        .disabled(!session.hasEffectsPreset)
                }
                .padding(8)
            }
        }
        .frame(width: panelWidth)
        .frame(maxHeight: .infinity)
        .background(appearance.themeTemplate.listBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
        .onChange(of: session.selectedTimelineID) { _, _ in
            session.refreshInspectorMetadata()
        }
        .onAppear { session.refreshInspectorMetadata() }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(VideoInspectorTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tab == item ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(tab == item ? appearance.mailboxIconColor.opacity(0.85) : Color.white.opacity(0.04))
                        )
                }
                .buttonStyle(.plain)
                .help(item.help)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var effects: VideoClipEffects {
        session.selectedTimelineItem?.effects ?? VideoClipEffects()
    }

    private func bind(_ keyPath: WritableKeyPath<VideoClipEffects, Double>) -> Binding<Double> {
        Binding(
            get: { session.selectedTimelineItem?.effects[keyPath: keyPath] ?? 0 },
            set: { value in session.updateSelectedEffects { $0[keyPath: keyPath] = value } }
        )
    }

    private func bindFlag(_ keyPath: WritableKeyPath<VideoClipEffects, Bool>) -> Binding<Bool> {
        Binding(
            get: { session.selectedTimelineItem?.effects[keyPath: keyPath] ?? false },
            set: { value in session.updateSelectedEffects { $0[keyPath: keyPath] = value } }
        )
    }

    private func bindText(_ keyPath: WritableKeyPath<VideoClipEffects, String>) -> Binding<String> {
        Binding(
            get: { session.selectedTimelineItem?.effects[keyPath: keyPath] ?? "" },
            set: { value in session.updateSelectedEffects { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: - Compositing

    private var compositingTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.selectedTimelineItem?.generated?.isTitle == true {
                sectionTitle("Title")
                TextField("Title text", text: Binding(
                    get: { session.selectedTimelineItem?.generated?.text ?? "" },
                    set: { session.updateSelectedGeneratedText($0, secondary: nil) }
                ))
                .textFieldStyle(.roundedBorder)
                TextField("Second line", text: Binding(
                    get: { session.selectedTimelineItem?.generated?.secondaryText ?? "" },
                    set: { session.updateSelectedGeneratedText(nil, secondary: $0) }
                ))
                .textFieldStyle(.roundedBorder)
            }
            sectionTitle("Compositing")
            pickerRow("Blend Mode", selection: bindText(\.blendMode), options: ["Normal", "Multiply", "Screen", "Overlay", "Darken", "Lighten", "Add"])
            sliderRow("Opacity", value: bind(\.opacity), range: 0...100, suffix: "%")

            enableHeader("Transform", flag: bindFlag(\.transformEnabled))
            if effects.transformEnabled {
                pairRow("Position", x: bind(\.positionX), y: bind(\.positionY), suffix: "px")
                sliderRow("Rotation", value: bind(\.rotation), range: -180...180, suffix: "°")
                sliderRow("Scale All", value: bind(\.scaleAll), range: 1...400, suffix: "%")
                sliderRow("Scale X", value: bind(\.scaleX), range: 1...400, suffix: "%")
                sliderRow("Scale Y", value: bind(\.scaleY), range: 1...400, suffix: "%")
                pairRow("Anchor", x: bind(\.anchorX), y: bind(\.anchorY), suffix: "px")
            }

            enableHeader("Crop", flag: bindFlag(\.cropEnabled))
            if effects.cropEnabled {
                pickerRow("Type", selection: bindText(\.cropType), options: ["Trim", "Crop"])
                sliderRow("Left", value: bind(\.cropLeft), range: 0...400, suffix: "px")
                sliderRow("Right", value: bind(\.cropRight), range: 0...400, suffix: "px")
                sliderRow("Top", value: bind(\.cropTop), range: 0...400, suffix: "px")
                sliderRow("Bottom", value: bind(\.cropBottom), range: 0...400, suffix: "px")
            }

            enableHeader("Distort", flag: bindFlag(\.distortEnabled))
            if effects.distortEnabled {
                sliderRow("Horizontal", value: bind(\.distortX), range: -100...100, suffix: "")
                sliderRow("Vertical", value: bind(\.distortY), range: -100...100, suffix: "")
            }

            enableHeader("Stabilization", flag: bindFlag(\.stabilizeEnabled))
            if effects.stabilizeEnabled {
                pickerRow("Method", selection: bindText(\.stabilizeMethod), options: ["Smooth", "Inertial"])
                sliderRow("Smoothing", value: bind(\.stabilizeSmoothing), range: 0...4, suffix: "")
            }

            sectionTitle("Spatial Conform")
            pickerRow("Type", selection: bindText(\.spatialConform), options: ["Fit", "Fill"])

            sectionTitle("Rate Conform")
            sliderRow("Speed", value: bind(\.rateConform), range: 25...400, suffix: "%")

            enableHeader("Color Conform", flag: bindFlag(\.colorConformEnabled))
            if effects.colorConformEnabled {
                pickerRow("Type", selection: bindText(\.colorConform), options: ["Automatic", "Rec. 709", "sRGB"])
            }
        }
    }

    // MARK: - Color

    private var colorTabBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Grade", selection: $colorTab) {
                ForEach(VideoColorSubtab.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            Picker("Range", selection: $toneRange) {
                Text("Global").tag("Global")
                Text("Shadows").tag("Shadows")
                Text("Midtones").tag("Midtones")
                Text("Highlights").tag("Highlights")
            }
            .pickerStyle(.segmented)

            switch colorTab {
            case .color:
                sliderRow("Hue", value: toneBinding(\.hue), range: 0...360, suffix: "°")
                sliderRow("Amount", value: toneBinding(\.colorAmount), range: -100...100, suffix: "%")
            case .saturation:
                sliderRow("Saturation", value: toneBinding(\.saturation), range: -100...100, suffix: "%")
            case .exposure:
                sliderRow("Exposure", value: toneBinding(\.exposure), range: -100...100, suffix: "%")
            }
        }
    }

    private func toneBinding(_ keyPath: WritableKeyPath<VideoToneRange, Double>) -> Binding<Double> {
        Binding(
            get: { toneValue(keyPath) },
            set: { value in
                session.updateSelectedEffects { effects in
                    switch toneRange {
                    case "Shadows": effects.colorShadows[keyPath: keyPath] = value
                    case "Midtones": effects.colorMidtones[keyPath: keyPath] = value
                    case "Highlights": effects.colorHighlights[keyPath: keyPath] = value
                    default: effects.colorGlobal[keyPath: keyPath] = value
                    }
                }
            }
        )
    }

    private func toneValue(_ keyPath: WritableKeyPath<VideoToneRange, Double>) -> Double {
        let effects = session.selectedTimelineItem?.effects ?? VideoClipEffects()
        switch toneRange {
        case "Shadows": return effects.colorShadows[keyPath: keyPath]
        case "Midtones": return effects.colorMidtones[keyPath: keyPath]
        case "Highlights": return effects.colorHighlights[keyPath: keyPath]
        default: return effects.colorGlobal[keyPath: keyPath]
        }
    }

    // MARK: - Masks

    private var masksTab: some View {
        VStack(alignment: .leading, spacing: effects.maskKind == "Shape" ? 4 : 8) {
            if effects.maskKind != "Shape" {
                sectionTitle("Masks")
                Text("Click a mask, or drag it onto the preview, a clip, or a Project Bin file.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            if effects.maskKind == "Shape" {
                shapeMaskOptions
            }
            ForEach(VideoEffectCatalog.masks) { item in
                maskRow(item)
            }
            if effects.maskKind != "Shape", effects.usesMask {
                enableHeader("Mask", flag: bindFlag(\.maskEnabled))
                maskControls
            }
        }
    }

    private func maskRow(_ item: VideoMaskChoice) -> some View {
        let selected = effects.maskKind == item.kind && effects.maskEnabled
        return Button {
            session.applyVideoEffect(kind: "mask", id: item.id)
        } label: {
            HStack(spacing: 8) {
                VideoMaskThumb(kind: item.kind)
                    .frame(width: 54, height: 34)
                Text(item.title)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? appearance.mailboxIconColor.opacity(0.28) : Color.white.opacity(0.04))
            )
        }
        .buttonStyle(.plain)
        .onDrag {
            NSItemProvider(object: VideoEffectDrag.payload(kind: "mask", id: item.id) as NSString)
        }
        .help("Drag onto the video, a clip, or a Project Bin file")
    }

    private var shapeMaskOptions: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: bindFlag(\.maskEnabled)) {
                Text("Shape Mask")
                    .font(appearance.uiFontCaption.weight(.semibold))
            }
            .toggleStyle(.checkbox)

            shapeSliderRow("Radius", value: bind(\.shapeRadius), range: 10...1200, suffix: "", decimals: 0)
            shapeSliderRow("X", value: bind(\.shapeX), range: 0...1200, suffix: "", decimals: 1)
            shapeSliderRow("Y", value: bind(\.shapeY), range: 0...750, suffix: "", decimals: 1)
            shapeSliderRow("Curvature", value: bind(\.shapeCurvature), range: 0...100, suffix: "%", decimals: 1)
            shapeSliderRow("Fill Opacity", value: bind(\.shapeFillOpacity), range: 0...100, suffix: "%", decimals: 1)
            shapeCheckRow("Invert Mask", isOn: bindFlag(\.maskInvert))
            pickerRow("View", selection: bindText(\.shapeView), options: ["Composite", "Alpha", "Mask"])
            shapeSliderRow("Feather", value: bind(\.maskFeather), range: 0...120, suffix: "", decimals: 1)
            shapeSliderRow("Falloff", value: bind(\.shapeFalloff), range: 0...100, suffix: "", decimals: 0)
            shapeCheckRow("Fixed Feather", isOn: bindFlag(\.shapeFixedFeather))

            Text("Transforms")
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(.secondary)
            pairRow("Position", x: bind(\.shapePosX), y: bind(\.shapePosY), suffix: "px")
            rotationDial
            shapeSliderRow("Scale", value: bind(\.shapeScale), range: 1...400, suffix: "%", decimals: 0)
            shapeSliderRow("X", value: bind(\.shapeScaleX), range: 1...400, suffix: "%", decimals: 1)
            shapeSliderRow("Y", value: bind(\.shapeScaleY), range: 1...400, suffix: "%", decimals: 1)

            HStack {
                Text("Control Points")
                    .font(appearance.uiFontCaption)
                Spacer(minLength: 4)
                Button("Convert To Points") { session.convertShapeMaskToPoints() }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(effects.shapeUsePoints)
            }
            if effects.shapeUsePoints {
                Text("Drag the points on the preview to edit the mask.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func shapeSliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String, decimals: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(appearance.uiFontCaption)
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
            Text(String(format: "%.\(decimals)f", value.wrappedValue) + (suffix.isEmpty ? "" : " \(suffix)"))
                .font(appearance.uiFontCaption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
    }

    private func shapeCheckRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(appearance.uiFontCaption)
            Spacer(minLength: 4)
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
        }
    }

    private var rotationDial: some View {
        HStack {
            Text("Rotation")
                .font(appearance.uiFontCaption)
            Spacer(minLength: 4)
            Circle()
                .strokeBorder(Color.secondary, lineWidth: 1)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay {
                    Capsule()
                        .fill(appearance.mailboxIconColor)
                        .frame(width: 3, height: 8)
                        .offset(y: -5)
                        .rotationEffect(.degrees(effects.shapeRotation))
                }
                .frame(width: 22, height: 22)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let dx = value.location.x - 11
                            let dy = value.location.y - 11
                            let degrees = atan2(dx, -dy) * 180 / .pi
                            session.updateSelectedEffects { $0.shapeRotation = degrees }
                        }
                )
                .help("Drag to rotate the Shape Mask")
            Text(String(format: "%.0f °", effects.shapeRotation))
                .font(appearance.uiFontCaption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var maskControls: some View {
        if effects.maskKind == "Graduated" {
            sliderRow("Angle", value: bind(\.maskAngle), range: 0...360, suffix: "°")
            sliderRow("Softness", value: bind(\.maskSoftness), range: 4...100, suffix: "%")
        }
        if effects.maskKind == "Vignette" {
            sliderRow("Amount", value: bind(\.maskAmount), range: 5...100, suffix: "%")
        }
        if effects.maskKind == "Image" {
            Button(effects.maskImagePath.isEmpty ? "Choose Image…" : "Change Image…") {
                session.chooseMaskImage()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            if !effects.maskImagePath.isEmpty {
                Text((effects.maskImagePath as NSString).lastPathComponent)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
        }
        if effects.maskKind == "Luma" {
            sliderRow("Threshold", value: bind(\.maskLumaThreshold), range: 0...100, suffix: "%")
            sliderRow("Softness", value: bind(\.maskLumaSoftness), range: 1...50, suffix: "%")
        }
        if effects.maskKind == "GreenScreen" {
            sliderRow("Key Hue", value: bind(\.maskKeyHue), range: 0...360, suffix: "°")
            sliderRow("Threshold", value: bind(\.maskKeyThreshold), range: 2...80, suffix: "%")
            sliderRow("Softness", value: bind(\.maskKeySoftness), range: 1...50, suffix: "%")
        }
        sliderRow("Feather", value: bind(\.maskFeather), range: 0...80, suffix: "px")
        Toggle("Invert", isOn: bindFlag(\.maskInvert))
            .toggleStyle(.checkbox)
            .font(appearance.uiFontCaption)
    }

    // MARK: - Audio

    private var audioTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow("Volume", value: bind(\.volumeDB), range: -60...12, suffix: "dB")

            enableHeader("Equalization", flag: bindFlag(\.equalizationEnabled))
            if effects.equalizationEnabled {
                sliderRow("Low", value: bind(\.eqLow), range: -12...12, suffix: "dB")
                sliderRow("Mid", value: bind(\.eqMid), range: -12...12, suffix: "dB")
                sliderRow("High", value: bind(\.eqHigh), range: -12...12, suffix: "dB")
            }

            enableHeader("Voice Isolation", flag: bindFlag(\.voiceIsolationEnabled))
            if effects.voiceIsolationEnabled {
                sliderRow("Amount", value: bind(\.voiceAmount), range: 0...100, suffix: "%")
            }

            enableHeader("Loudness", flag: bindFlag(\.loudnessEnabled))
            if effects.loudnessEnabled {
                sliderRow("Amount", value: bind(\.loudnessAmount), range: 0...100, suffix: "%")
            }

            enableHeader("Noise Removal", flag: bindFlag(\.noiseRemovalEnabled))
            if effects.noiseRemovalEnabled {
                sliderRow("Amount", value: bind(\.noiseAmount), range: 0...100, suffix: "%")
            }

            enableHeader("Hum Removal", flag: bindFlag(\.humRemovalEnabled))
            if effects.humRemovalEnabled {
                Picker("Frequency", selection: bind(\.humFrequency)) {
                    Text("50 Hz").tag(50.0)
                    Text("60 Hz").tag(60.0)
                }
                .pickerStyle(.segmented)
            }

            sectionTitle("Pan")
            sliderRow("Pan", value: bind(\.pan), range: -100...100, suffix: "")

            sectionTitle("Effects")
            pickerRow("Effect", selection: bindText(\.audioEffect), options: ["None", "Echo", "Brighten", "Drive", "Crush", "Slapback", "Boost", "Chorus", "Tremolo", "Room", "Hall", "Pitch", "Bitcrush", "Radio"])
            if effects.audioEffect != "None" {
                sliderRow("Amount", value: bind(\.audioEffectAmount), range: 0...100, suffix: "%")
            }

            sectionTitle("Audio Effects")
            Text("Click an effect, or drag it onto the preview, a clip, or a Project Bin file.")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
            ForEach(VideoEffectCatalog.audioCategories, id: \.self) { category in
                Button {
                    audioCategory = category
                } label: {
                    HStack {
                        Text(category)
                            .font(appearance.uiFontCaption.weight(audioCategory == category ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(audioCategory == category ? appearance.mailboxIconColor.opacity(0.28) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
            ForEach(VideoEffectCatalog.audio(in: audioCategory)) { item in
                audioEffectRow(item)
            }
            if effects.audioEffect != "None" || effects.equalizationEnabled || effects.loudnessEnabled || effects.voiceIsolationEnabled {
                Button("Turn Effect Off") { session.clearSelectedAudioEffect() }
                    .buttonStyle(EmulatorBarButtonStyle())
            }

            sectionTitle("Audio Configuration")
            infoLine("Channels", session.inspectorMetadata.audioConfiguration.isEmpty ? "—" : session.inspectorMetadata.audioConfiguration)
            infoLine("Sample Rate", session.inspectorMetadata.sampleRate.isEmpty ? "—" : session.inspectorMetadata.sampleRate)
            waveformView
        }
    }

    private var waveformView: some View {
        GeometryReader { geo in
            let peaks = session.inspectorWaveform
            Path { path in
                guard !peaks.isEmpty else { return }
                let mid = geo.size.height / 2
                for (index, peak) in peaks.enumerated() {
                    let x = geo.size.width * CGFloat(index) / CGFloat(max(peaks.count - 1, 1))
                    let h = CGFloat(peak) * mid
                    path.move(to: CGPoint(x: x, y: mid - h))
                    path.addLine(to: CGPoint(x: x, y: mid + h))
                }
            }
            .stroke(appearance.mailboxIconColor, lineWidth: 1)
        }
        .frame(height: 56)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            if session.inspectorWaveform.isEmpty {
                Text("No waveform")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Info

    private var infoTab: some View {
        let meta = session.inspectorMetadata
        return VStack(alignment: .leading, spacing: 6) {
            infoLine("Name", meta.name)
            infoLine("File", meta.fileName)
            infoLine("Duration", meta.duration)
            infoLine("Start", meta.start)
            infoLine("End", meta.end)
            infoLine("Media Duration", meta.mediaDuration)
            infoLine("Frame Size", meta.frameSize)
            infoLine("Video Frame Rate", meta.frameRate)
            infoLine("Codecs", meta.codecs)
            infoLine("Audio Channels", meta.audioChannels)
            infoLine("Audio Sample Rate", meta.sampleRate)
            infoLine("Audio Configuration", meta.audioConfiguration)
            infoLine("File Size", meta.fileSize)
            infoLine("Last Modified", meta.modified)
        }
    }

    // MARK: - Rows

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(appearance.uiFontCaption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }

    private func enableHeader(_ title: String, flag: Binding<Bool>) -> some View {
        Toggle(isOn: flag) {
            Text(title)
                .font(appearance.uiFontCaption.weight(.semibold))
        }
        .toggleStyle(.checkbox)
    }

    private func preciseSliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String, decimals: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(appearance.uiFontCaption)
                Spacer(minLength: 4)
                Text(String(format: "%.\(decimals)f", value.wrappedValue) + (suffix.isEmpty ? "" : " \(suffix)"))
                    .font(appearance.uiFontCaption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(appearance.uiFontCaption)
                Spacer(minLength: 4)
                Text(formatted(value.wrappedValue, suffix: suffix))
                    .font(appearance.uiFontCaption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func pairRow(_ title: String, x: Binding<Double>, y: Binding<Double>, suffix: String) -> some View {
        HStack {
            Text(title)
                .font(appearance.uiFontCaption)
                .frame(width: 64, alignment: .leading)
            Text("X")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
            TextField("", value: x, format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 52)
            Text("Y")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
            TextField("", value: y, format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 52)
            Text(suffix)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
        }
    }

    private func pickerRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title)
                .font(appearance.uiFontCaption)
            Spacer(minLength: 4)
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 140)
        }
    }

    private func infoLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .frame(width: 118, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .font(appearance.uiFontCaption)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func audioEffectRow(_ item: VideoAudioChoice) -> some View {
        let selected = audioChoiceIsOn(item)
        return Button {
            session.applyVideoEffect(kind: "audio", id: item.id)
        } label: {
            HStack {
                Text(item.title)
                    .font(appearance.uiFontCaption)
                Spacer(minLength: 0)
                Text(item.category)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? appearance.mailboxIconColor.opacity(0.28) : Color.white.opacity(0.04))
            )
        }
        .buttonStyle(.plain)
        .onDrag {
            NSItemProvider(object: VideoEffectDrag.payload(kind: "audio", id: item.id) as NSString)
        }
        .help("Drag onto the video, a clip, or a Project Bin file")
    }

    private func audioChoiceIsOn(_ item: VideoAudioChoice) -> Bool {
        switch item.id {
        case "Tone": return effects.equalizationEnabled
        case "Boost": return effects.loudnessEnabled || effects.audioEffect == "Boost"
        case "Voice Isolation": return effects.voiceIsolationEnabled
        default: return effects.audioEffect == item.id
        }
    }

    private func formatted(_ value: Double, suffix: String) -> String {
        let number = abs(value) >= 10 || suffix == "px" || suffix == "°" || suffix == "%" || value > 1
            ? String(format: "%.0f", value)
            : String(format: "%.2f", value)
        return suffix.isEmpty ? number : "\(number) \(suffix)"
    }
}

/// Simple drawn preview for a mask. Not copied from another app.
private struct VideoMaskThumb: View {
    let kind: String

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(Color(red: 0.18, green: 0.42, blue: 0.62)))
            context.fill(Path(CGRect(x: 0, y: size.height * 0.55, width: size.width, height: size.height * 0.45)), with: .color(Color(red: 0.22, green: 0.48, blue: 0.28)))
            switch kind {
            case "Shape":
                context.fill(Path(ellipseIn: rect.insetBy(dx: 10, dy: 6)), with: .color(.white.opacity(0.9)))
            case "Graduated":
                context.fill(Path(rect), with: .linearGradient(Gradient(colors: [.white, .clear]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            case "Vignette":
                context.fill(Path(ellipseIn: rect.insetBy(dx: 8, dy: 5)), with: .color(.white.opacity(0.85)))
                context.stroke(Path(rect), with: .color(.black.opacity(0.7)), lineWidth: 6)
            case "Image":
                context.fill(Path(roundedRect: rect.insetBy(dx: 8, dy: 6), cornerRadius: 3), with: .color(.white.opacity(0.35)))
            case "Luma":
                context.fill(Path(rect), with: .linearGradient(Gradient(colors: [.white, .black]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            case "GreenScreen":
                context.fill(Path(rect), with: .color(Color(red: 0.1, green: 0.7, blue: 0.2)))
                context.fill(Path(ellipseIn: CGRect(x: size.width * 0.35, y: 4, width: size.width * 0.3, height: size.height - 8)), with: .color(.white.opacity(0.85)))
            case "SceneRemoval":
                context.fill(Path(rect), with: .color(.black.opacity(0.55)))
                context.fill(Path(ellipseIn: CGRect(x: size.width * 0.32, y: 5, width: size.width * 0.36, height: size.height - 10)), with: .color(.white.opacity(0.9)))
            default:
                context.stroke(Path(ellipseIn: rect.insetBy(dx: 9, dy: 5)), with: .color(.yellow), lineWidth: 2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
