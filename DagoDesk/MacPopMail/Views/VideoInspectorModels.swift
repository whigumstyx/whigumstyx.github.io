import AVFoundation
import CoreImage
import Foundation

/// One editable Shape Mask control point, stored as 0...1 of the frame.
struct VideoMaskPoint: Equatable, Codable {
    var x: Double
    var y: Double
}

/// Per-range grade used by the Color, Saturation, and Exposure inspector tabs.
struct VideoToneRange: Equatable, Codable {
    var hue: Double = 0
    var colorAmount: Double = 0
    var saturation: Double = 0
    var exposure: Double = 0
}

/// Inspector settings stored on one timeline clip. Defaults leave playback unchanged.
struct VideoClipEffects: Equatable, Codable {
    var blendMode: String = "Normal"
    var opacity: Double = 100

    var transformEnabled: Bool = true
    var positionX: Double = 0
    var positionY: Double = 0
    var rotation: Double = 0
    var scaleAll: Double = 100
    var scaleX: Double = 100
    var scaleY: Double = 100
    var anchorX: Double = 0
    var anchorY: Double = 0

    var cropEnabled: Bool = false
    var cropType: String = "Trim"
    var cropLeft: Double = 0
    var cropRight: Double = 0
    var cropTop: Double = 0
    var cropBottom: Double = 0

    var distortEnabled: Bool = false
    var distortX: Double = 0
    var distortY: Double = 0

    var stabilizeEnabled: Bool = false
    var stabilizeMethod: String = "Smooth"
    var stabilizeSmoothing: Double = 1

    var spatialConform: String = "Fit"
    var rateConform: Double = 100

    var colorConformEnabled: Bool = false
    var colorConform: String = "Automatic"

    var colorGlobal = VideoToneRange()
    var colorShadows = VideoToneRange()
    var colorMidtones = VideoToneRange()
    var colorHighlights = VideoToneRange()

    var volumeDB: Double = 0
    var equalizationEnabled: Bool = false
    var eqLow: Double = 0
    var eqMid: Double = 0
    var eqHigh: Double = 0
    var voiceIsolationEnabled: Bool = false
    var voiceAmount: Double = 50
    var loudnessEnabled: Bool = false
    var loudnessAmount: Double = 40
    var noiseRemovalEnabled: Bool = false
    var noiseAmount: Double = 50
    var humRemovalEnabled: Bool = false
    var humFrequency: Double = 60
    var pan: Double = 0
    var audioEffect: String = "None"
    var audioEffectAmount: Double = 35

    var maskEnabled: Bool = false
    var maskKind: String = "None"
    var maskShape: String = "Ellipse"
    var maskCenterX: Double = 0.5
    var maskCenterY: Double = 0.5
    var maskWidth: Double = 0.58
    var maskHeight: Double = 0.72
    var maskFeather: Double = 14
    var maskInvert: Bool = false
    var maskAngle: Double = 0
    var maskSoftness: Double = 40
    var maskAmount: Double = 62
    var maskImagePath: String = ""
    var maskImageBookmark: Data? = nil
    var maskKeyHue: Double = 120
    var maskKeyThreshold: Double = 38
    var maskKeySoftness: Double = 14
    var maskLumaThreshold: Double = 48
    var maskLumaSoftness: Double = 16

    var shapeRadius: Double = 600
    var shapeX: Double = 600
    var shapeY: Double = 375
    var shapeCurvature: Double = 35
    var shapeFillOpacity: Double = 100
    var shapeView: String = "Composite"
    var shapeFalloff: Double = 0
    var shapeFixedFeather: Bool = false
    var shapePosX: Double = 0
    var shapePosY: Double = 0
    var shapeRotation: Double = 0
    var shapeScale: Double = 100
    var shapeScaleX: Double = 100
    var shapeScaleY: Double = 100
    var shapeUsePoints: Bool = false
    var shapePoints: [VideoMaskPoint] = []

    var playbackRate: Double { min(max(rateConform / 100, 0.1), 4) }

    var usesMask: Bool { maskEnabled && maskKind != "None" }

    var linearVolume: Float {
        let db = min(max(volumeDB, -60), 12)
        if db <= -59.5 { return 0 }
        return Float(pow(10, db / 20))
    }

    var hasColorGrade: Bool {
        [colorGlobal, colorShadows, colorMidtones, colorHighlights].contains {
            abs($0.hue) > 0.01 || abs($0.colorAmount) > 0.01 || abs($0.saturation) > 0.01 || abs($0.exposure) > 0.01
        } || colorConformEnabled
    }

    var needsAudioProcessing: Bool {
        equalizationEnabled || voiceIsolationEnabled || loudnessEnabled || noiseRemovalEnabled
            || humRemovalEnabled || abs(pan) > 0.01 || audioEffect != "None"
    }

    static let presetKey = "dagodesk.video.inspectorPreset"

    static func loadPreset() -> VideoClipEffects? {
        guard let data = UserDefaults.standard.data(forKey: presetKey) else { return nil }
        return try? JSONDecoder().decode(VideoClipEffects.self, from: data)
    }

    func savePreset() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.presetKey)
        }
    }
}

extension VideoClipEffects {
    enum CodingKeys: String, CodingKey {
        case blendMode, opacity
        case transformEnabled, positionX, positionY, rotation, scaleAll, scaleX, scaleY, anchorX, anchorY
        case cropEnabled, cropType, cropLeft, cropRight, cropTop, cropBottom
        case distortEnabled, distortX, distortY
        case stabilizeEnabled, stabilizeMethod, stabilizeSmoothing
        case spatialConform, rateConform
        case colorConformEnabled, colorConform
        case colorGlobal, colorShadows, colorMidtones, colorHighlights
        case volumeDB, equalizationEnabled, eqLow, eqMid, eqHigh
        case voiceIsolationEnabled, voiceAmount, loudnessEnabled, loudnessAmount
        case noiseRemovalEnabled, noiseAmount, humRemovalEnabled, humFrequency
        case pan, audioEffect, audioEffectAmount
        case maskEnabled, maskKind, maskShape, maskCenterX, maskCenterY, maskWidth, maskHeight
        case maskFeather, maskInvert, maskAngle, maskSoftness, maskAmount
        case maskImagePath, maskImageBookmark
        case maskKeyHue, maskKeyThreshold, maskKeySoftness, maskLumaThreshold, maskLumaSoftness
        case shapeRadius, shapeX, shapeY, shapeCurvature, shapeFillOpacity, shapeView
        case shapeFalloff, shapeFixedFeather, shapePosX, shapePosY, shapeRotation
        case shapeScale, shapeScaleX, shapeScaleY, shapeUsePoints, shapePoints
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VideoClipEffects()
        blendMode = c.value(.blendMode, d.blendMode)
        opacity = c.value(.opacity, d.opacity)
        transformEnabled = c.value(.transformEnabled, d.transformEnabled)
        positionX = c.value(.positionX, d.positionX)
        positionY = c.value(.positionY, d.positionY)
        rotation = c.value(.rotation, d.rotation)
        scaleAll = c.value(.scaleAll, d.scaleAll)
        scaleX = c.value(.scaleX, d.scaleX)
        scaleY = c.value(.scaleY, d.scaleY)
        anchorX = c.value(.anchorX, d.anchorX)
        anchorY = c.value(.anchorY, d.anchorY)
        cropEnabled = c.value(.cropEnabled, d.cropEnabled)
        cropType = c.value(.cropType, d.cropType)
        cropLeft = c.value(.cropLeft, d.cropLeft)
        cropRight = c.value(.cropRight, d.cropRight)
        cropTop = c.value(.cropTop, d.cropTop)
        cropBottom = c.value(.cropBottom, d.cropBottom)
        distortEnabled = c.value(.distortEnabled, d.distortEnabled)
        distortX = c.value(.distortX, d.distortX)
        distortY = c.value(.distortY, d.distortY)
        stabilizeEnabled = c.value(.stabilizeEnabled, d.stabilizeEnabled)
        stabilizeMethod = c.value(.stabilizeMethod, d.stabilizeMethod)
        stabilizeSmoothing = c.value(.stabilizeSmoothing, d.stabilizeSmoothing)
        spatialConform = c.value(.spatialConform, d.spatialConform)
        rateConform = c.value(.rateConform, d.rateConform)
        colorConformEnabled = c.value(.colorConformEnabled, d.colorConformEnabled)
        colorConform = c.value(.colorConform, d.colorConform)
        colorGlobal = c.value(.colorGlobal, d.colorGlobal)
        colorShadows = c.value(.colorShadows, d.colorShadows)
        colorMidtones = c.value(.colorMidtones, d.colorMidtones)
        colorHighlights = c.value(.colorHighlights, d.colorHighlights)
        volumeDB = c.value(.volumeDB, d.volumeDB)
        equalizationEnabled = c.value(.equalizationEnabled, d.equalizationEnabled)
        eqLow = c.value(.eqLow, d.eqLow)
        eqMid = c.value(.eqMid, d.eqMid)
        eqHigh = c.value(.eqHigh, d.eqHigh)
        voiceIsolationEnabled = c.value(.voiceIsolationEnabled, d.voiceIsolationEnabled)
        voiceAmount = c.value(.voiceAmount, d.voiceAmount)
        loudnessEnabled = c.value(.loudnessEnabled, d.loudnessEnabled)
        loudnessAmount = c.value(.loudnessAmount, d.loudnessAmount)
        noiseRemovalEnabled = c.value(.noiseRemovalEnabled, d.noiseRemovalEnabled)
        noiseAmount = c.value(.noiseAmount, d.noiseAmount)
        humRemovalEnabled = c.value(.humRemovalEnabled, d.humRemovalEnabled)
        humFrequency = c.value(.humFrequency, d.humFrequency)
        pan = c.value(.pan, d.pan)
        audioEffect = c.value(.audioEffect, d.audioEffect)
        audioEffectAmount = c.value(.audioEffectAmount, d.audioEffectAmount)
        maskEnabled = c.value(.maskEnabled, d.maskEnabled)
        maskKind = c.value(.maskKind, d.maskKind)
        maskShape = c.value(.maskShape, d.maskShape)
        maskCenterX = c.value(.maskCenterX, d.maskCenterX)
        maskCenterY = c.value(.maskCenterY, d.maskCenterY)
        maskWidth = c.value(.maskWidth, d.maskWidth)
        maskHeight = c.value(.maskHeight, d.maskHeight)
        maskFeather = c.value(.maskFeather, d.maskFeather)
        maskInvert = c.value(.maskInvert, d.maskInvert)
        maskAngle = c.value(.maskAngle, d.maskAngle)
        maskSoftness = c.value(.maskSoftness, d.maskSoftness)
        maskAmount = c.value(.maskAmount, d.maskAmount)
        maskImagePath = c.value(.maskImagePath, d.maskImagePath)
        maskImageBookmark = try c.decodeIfPresent(Data.self, forKey: .maskImageBookmark)
        maskKeyHue = c.value(.maskKeyHue, d.maskKeyHue)
        maskKeyThreshold = c.value(.maskKeyThreshold, d.maskKeyThreshold)
        maskKeySoftness = c.value(.maskKeySoftness, d.maskKeySoftness)
        maskLumaThreshold = c.value(.maskLumaThreshold, d.maskLumaThreshold)
        maskLumaSoftness = c.value(.maskLumaSoftness, d.maskLumaSoftness)
        shapeRadius = c.value(.shapeRadius, d.shapeRadius)
        shapeX = c.value(.shapeX, d.shapeX)
        shapeY = c.value(.shapeY, d.shapeY)
        shapeCurvature = c.value(.shapeCurvature, d.shapeCurvature)
        shapeFillOpacity = c.value(.shapeFillOpacity, d.shapeFillOpacity)
        shapeView = c.value(.shapeView, d.shapeView)
        shapeFalloff = c.value(.shapeFalloff, d.shapeFalloff)
        shapeFixedFeather = c.value(.shapeFixedFeather, d.shapeFixedFeather)
        shapePosX = c.value(.shapePosX, d.shapePosX)
        shapePosY = c.value(.shapePosY, d.shapePosY)
        shapeRotation = c.value(.shapeRotation, d.shapeRotation)
        shapeScale = c.value(.shapeScale, d.shapeScale)
        shapeScaleX = c.value(.shapeScaleX, d.shapeScaleX)
        shapeScaleY = c.value(.shapeScaleY, d.shapeScaleY)
        shapeUsePoints = c.value(.shapeUsePoints, d.shapeUsePoints)
        shapePoints = c.value(.shapePoints, d.shapePoints)
    }
}

private extension KeyedDecodingContainer where Key == VideoClipEffects.CodingKeys {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

/// Metadata read from the selected clip’s media file.
struct VideoClipMetadata: Equatable {
    var name: String = ""
    var fileName: String = ""
    var duration: String = ""
    var frameSize: String = ""
    var frameRate: String = ""
    var codecs: String = ""
    var audioChannels: String = ""
    var sampleRate: String = ""
    var audioConfiguration: String = ""
    var fileSize: String = ""
    var modified: String = ""
    var start: String = ""
    var end: String = ""
    var mediaDuration: String = ""
}

enum VideoInspectorRender {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Grade, crop, distort, and conform one frame. Geometry stays in the preview layer or export transform.
    static func gradedImage(_ image: CIImage, effects: VideoClipEffects, previewCrop: Bool) -> CIImage {
        var output = image
        if effects.colorConformEnabled {
            output = conform(output, mode: effects.colorConform)
        }
        if effects.hasColorGrade {
            output = grade(output, effects: effects)
        }
        if effects.distortEnabled, abs(effects.distortX) > 0.01 || abs(effects.distortY) > 0.01 {
            output = distort(output, x: effects.distortX, y: effects.distortY)
        }
        if previewCrop, effects.cropEnabled {
            output = crop(output, effects: effects)
        }
        if effects.usesMask {
            output = VideoMaskRender.apply(output, effects: effects)
        }
        if effects.stabilizeEnabled {
            let zoom = 1 + min(max(effects.stabilizeSmoothing, 0), 4) * 0.015
            let extent = output.extent
            let scaled = output.transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
            let dx = (scaled.extent.width - extent.width) / 2
            let dy = (scaled.extent.height - extent.height) / 2
            output = scaled.transformed(by: CGAffineTransform(translationX: -dx, y: -dy)).cropped(to: extent)
        }
        return output
    }

    private static func conform(_ image: CIImage, mode: String) -> CIImage {
        switch mode {
        case "Rec. 709":
            return image.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.95])
        case "sRGB":
            return image.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1.08])
        default:
            return image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.02])
        }
    }

    private static func grade(_ image: CIImage, effects: VideoClipEffects) -> CIImage {
        var output = image
        let global = effects.colorGlobal
        if abs(global.hue) > 0.01 || abs(global.colorAmount) > 0.01 {
            let radians = (global.hue + global.colorAmount * 0.4) * .pi / 180
            output = output.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: radians])
        }
        let saturation = 1 + (global.saturation + effects.colorShadows.saturation * 0.25
            + effects.colorMidtones.saturation * 0.5 + effects.colorHighlights.saturation * 0.25) / 100
        let brightness = (global.exposure + effects.colorMidtones.exposure * 0.45) / 180
        let contrast = 1 + (effects.colorHighlights.exposure - effects.colorShadows.exposure) / 250
        output = output.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: max(0, saturation),
            kCIInputBrightnessKey: brightness,
            kCIInputContrastKey: max(0.2, contrast)
        ])
        let exposure = (global.exposure + effects.colorShadows.exposure * 0.35 + effects.colorHighlights.exposure * 0.35) / 50
        if abs(exposure) > 0.01 {
            output = output.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
        }
        let shadowHue = effects.colorShadows.hue + effects.colorShadows.colorAmount * 0.3
        let highlightHue = effects.colorHighlights.hue + effects.colorHighlights.colorAmount * 0.3
        if abs(shadowHue) > 0.5 {
            output = tint(output, hue: shadowHue, shadows: true)
        }
        if abs(highlightHue) > 0.5 {
            output = tint(output, hue: highlightHue, shadows: false)
        }
        let midHue = effects.colorMidtones.hue + effects.colorMidtones.colorAmount * 0.3
        if abs(midHue) > 0.5 {
            output = output.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: midHue * .pi / 360])
        }
        return output
    }

    private static func tint(_ image: CIImage, hue: Double, shadows: Bool) -> CIImage {
        let shifted = image.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: hue * .pi / 180])
        let mask = image.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0,
            kCIInputBrightnessKey: shadows ? 0.15 : -0.15,
            kCIInputContrastKey: shadows ? 1.4 : 1.2
        ])
        return shifted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: mask
        ])
    }

    private static func distort(_ image: CIImage, x: Double, y: Double) -> CIImage {
        let e = image.extent
        let dx = CGFloat(x) / 100 * e.width * 0.25
        let dy = CGFloat(y) / 100 * e.height * 0.25
        return image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: e.minX + dx, y: e.maxY - dy),
            "inputTopRight": CIVector(x: e.maxX - dx, y: e.maxY + dy),
            "inputBottomLeft": CIVector(x: e.minX - dx, y: e.minY + dy),
            "inputBottomRight": CIVector(x: e.maxX + dx, y: e.minY - dy)
        ]).cropped(to: e)
    }

    private static func crop(_ image: CIImage, effects: VideoClipEffects) -> CIImage {
        let e = image.extent
        let left = CGFloat(max(effects.cropLeft, 0))
        let right = CGFloat(max(effects.cropRight, 0))
        let top = CGFloat(max(effects.cropTop, 0))
        let bottom = CGFloat(max(effects.cropBottom, 0))
        let rect = CGRect(
            x: e.minX + left,
            y: e.minY + bottom,
            width: max(e.width - left - right, 2),
            height: max(e.height - top - bottom, 2)
        )
        let cropped = image.cropped(to: rect)
        if effects.cropType == "Crop" {
            let sx = e.width / rect.width
            let sy = e.height / rect.height
            return cropped
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
        }
        return cropped
    }

    static func blendFilter(for mode: String) -> String? {
        switch mode {
        case "Multiply": return "CIMultiplyBlendMode"
        case "Screen": return "CIScreenBlendMode"
        case "Overlay": return "CIOverlayBlendMode"
        case "Darken": return "CIDarkenBlendMode"
        case "Lighten": return "CILightenBlendMode"
        case "Add": return "CIAdditionCompositing"
        default: return nil
        }
    }
}

enum VideoClipProbe {
    static func metadata(for item: VideoTimelineItem, url: URL) async -> VideoClipMetadata {
        var info = VideoClipMetadata()
        info.name = item.displayName
        info.fileName = url.lastPathComponent
        info.start = formatTime(item.timelineStart)
        info.end = formatTime(item.timelineStart + item.trimmedDuration)
        info.duration = formatTime(item.trimmedDuration)
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
            if let size = values.fileSize {
                info.fileSize = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            }
            if let date = values.contentModificationDate {
                info.modified = date.formatted(date: .abbreviated, time: .shortened)
            }
        }
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration).seconds, duration.isFinite {
            info.mediaDuration = formatTime(duration)
        }
        var codecs: [String] = []
        if let video = try? await asset.loadTracks(withMediaType: .video).first {
            let size = (try? await video.load(.naturalSize)) ?? .zero
            let transform = (try? await video.load(.preferredTransform)) ?? .identity
            let oriented = CGRect(origin: .zero, size: size).applying(transform)
            let width = Int(abs(oriented.width).rounded())
            let height = Int(abs(oriented.height).rounded())
            if width > 0, height > 0 {
                info.frameSize = "\(width) × \(height)"
            }
            if let rate = try? await video.load(.nominalFrameRate), rate > 0 {
                info.frameRate = String(format: "%.2f", rate)
            }
            if let codec = await codecName(track: video) {
                codecs.append(codec)
            }
        }
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first {
            if let codec = await codecName(track: audio) {
                codecs.append(codec)
            }
            if let format = try? await audio.load(.formatDescriptions).first {
                let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
                if let basic {
                    let channels = Int(basic.mChannelsPerFrame)
                    info.audioChannels = "\(channels)"
                    info.sampleRate = basic.mSampleRate >= 1000
                        ? String(format: "%.1f kHz", basic.mSampleRate / 1000)
                        : String(format: "%.0f Hz", basic.mSampleRate)
                    info.audioConfiguration = channels == 1 ? "1 Mono" : (channels == 2 ? "1 Stereo" : "\(channels) channels")
                }
            }
        } else {
            info.audioChannels = "0"
            info.audioConfiguration = "No audio"
        }
        info.codecs = codecs.isEmpty ? "Unknown" : codecs.joined(separator: ", ")
        return info
    }

    static func waveform(url: URL, samples: Int = 180) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return [] }
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var peaks: [Float] = []
        var bucket: [Int16] = []
        let bucketSize = 800
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            let length = CMBlockBufferGetDataLength(block)
            var data = [Int16](repeating: 0, count: length / 2)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            for value in data {
                bucket.append(value)
                if bucket.count >= bucketSize {
                    let peak = bucket.map { abs(Int($0)) }.max() ?? 0
                    peaks.append(Float(peak) / Float(Int16.max))
                    bucket.removeAll(keepingCapacity: true)
                }
            }
        }
        if !bucket.isEmpty {
            let peak = bucket.map { abs(Int($0)) }.max() ?? 0
            peaks.append(Float(peak) / Float(Int16.max))
        }
        guard peaks.count > samples, samples > 0 else { return peaks }
        let stride = Double(peaks.count) / Double(samples)
        return (0..<samples).map { index in
            let start = Int(Double(index) * stride)
            let end = min(peaks.count, Int(Double(index + 1) * stride))
            return peaks[start..<max(end, start + 1)].max() ?? 0
        }
    }

    private static func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private static func codecName(track: AVAssetTrack) async -> String? {
        guard let desc = try? await track.load(.formatDescriptions).first else { return nil }
        let code = CMFormatDescriptionGetMediaSubType(desc)
        let chars: [UInt8] = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        let raw = String(bytes: chars, encoding: .macOSRoman)?.trimmingCharacters(in: .whitespaces) ?? ""
        switch raw {
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "mp4a": return "AAC"
        case "lpcm": return "Linear PCM"
        case "aac ": return "AAC"
        default: return raw.isEmpty ? nil : raw
        }
    }
}
