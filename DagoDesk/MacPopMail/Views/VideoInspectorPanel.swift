import SwiftUI

enum VideoInspectorTab: String, CaseIterable {
    case video
    case color
    case audio
    case info

    var symbol: String {
        switch self {
        case .video: return "film"
        case .color: return "triangle.fill"
        case .audio: return "speaker.wave.2.fill"
        case .info: return "info.circle"
        }
    }

    var help: String {
        switch self {
        case .video: return "Compositing"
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

    private let panelWidth: CGFloat = 300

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
                        case .color: colorTabBody
                        case .audio: audioTab
                        case .info: infoTab
                        }
                    }
                    .padding(10)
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
            pickerRow("Effect", selection: bindText(\.audioEffect), options: ["None", "Echo", "Brighten"])
            if effects.audioEffect != "None" {
                sliderRow("Amount", value: bind(\.audioEffectAmount), range: 0...100, suffix: "%")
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

    private func formatted(_ value: Double, suffix: String) -> String {
        let number = abs(value) >= 10 || suffix == "px" || suffix == "°" || suffix == "%"
            ? String(format: "%.0f", value)
            : String(format: "%.1f", value)
        return suffix.isEmpty ? number : "\(number) \(suffix)"
    }
}
