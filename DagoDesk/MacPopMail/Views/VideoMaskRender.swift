import AppKit
import CoreImage
import CoreVideo
import Foundation
import UniformTypeIdentifiers
import Vision

/// Draws and applies Video masks with Core Image and Vision. No paid service.
enum VideoMaskRender {
    private static let visionLock = NSLock()

    static func apply(_ image: CIImage, effects: VideoClipEffects) -> CIImage {
        guard effects.usesMask else { return image }
        let extent = image.extent
        guard extent.width > 2, extent.height > 2 else { return image }
        guard var mask = maskImage(for: image, effects: effects, extent: extent) else { return image }
        if effects.maskInvert {
            mask = mask.applyingFilter("CIColorInvert")
        }
        var feather = max(effects.maskFeather, 0)
        if effects.maskKind == "Shape", !effects.shapeFixedFeather {
            feather *= max(effects.shapeScale / 100, 0.05)
        }
        if feather > 0.4, effects.maskKind != "Graduated", effects.maskKind != "Vignette" {
            mask = softenedMask(mask, radius: feather, extent: extent)
        }
        if effects.maskKind == "Shape", effects.shapeFalloff > 0.4 {
            let contrast = 1 + min(effects.shapeFalloff, 100) / 40
            mask = mask.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: contrast])
        }
        if effects.maskKind == "Shape" {
            let fill = min(max(effects.shapeFillOpacity / 100, 0), 1)
            if fill < 0.999 {
                mask = mask.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: CGFloat(fill), y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: CGFloat(fill), z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(fill), w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
                ])
            }
            if effects.shapeView == "Alpha" || effects.shapeView == "Mask" {
                return mask
                    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                    .cropped(to: extent)
            }
        }
        let clear = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: clear,
            kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
    }

    static func chooseImage() -> (path: String, bookmark: Data?)? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff, .gif, .bmp, .heic]
        panel.message = "Choose an image to use as the mask"
        panel.prompt = "Use Image"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        return (url.path, bookmark)
    }

    private static func maskImage(for image: CIImage, effects: VideoClipEffects, extent: CGRect) -> CIImage? {
        switch effects.maskKind {
        case "Shape":
            return shapeMask(effects: effects, extent: extent)
        case "Graduated":
            return graduatedMask(effects: effects, extent: extent)
        case "Vignette":
            return vignetteMask(effects: effects, extent: extent)
        case "Image":
            return imageMask(effects: effects, extent: extent)
        case "Luma":
            return lumaMask(image, effects: effects)
        case "GreenScreen":
            return greenScreenMask(image, effects: effects)
        case "SceneRemoval":
            return subjectMask(image, keepSubject: false)
        case "Magnetic":
            return subjectMask(image, keepSubject: true)
        default:
            return nil
        }
    }

    /// Inspector X, Y, Radius, and Position use this canvas, matching the Shape Mask defaults.
    static let shapeDesignSize = CGSize(width: 1200, height: 750)

    static func shapeFrameSize(for extent: CGRect) -> CGSize {
        CGSize(width: max(extent.width, 1), height: max(extent.height, 1))
    }

    static func shapeGeometryChanged(_ before: VideoClipEffects, _ after: VideoClipEffects) -> Bool {
        before.shapeRadius != after.shapeRadius
            || before.shapeX != after.shapeX
            || before.shapeY != after.shapeY
            || before.shapeCurvature != after.shapeCurvature
            || before.shapePosX != after.shapePosX
            || before.shapePosY != after.shapePosY
            || before.shapeRotation != after.shapeRotation
            || before.shapeScale != after.shapeScale
            || before.shapeScaleX != after.shapeScaleX
            || before.shapeScaleY != after.shapeScaleY
    }

    static func defaultShapePoints(effects: VideoClipEffects, frame: CGSize = shapeDesignSize) -> [VideoMaskPoint] {
        let path = shapePath(effects: effects, frame: frame)
        var points: [VideoMaskPoint] = []
        let samples = 12
        path.applyWithBlock { element in
            let pts = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint:
                points.append(VideoMaskPoint(x: Double(pts[0].x / frame.width), y: Double(1 - pts[0].y / frame.height)))
            case .addQuadCurveToPoint:
                points.append(VideoMaskPoint(x: Double(pts[1].x / frame.width), y: Double(1 - pts[1].y / frame.height)))
            case .addCurveToPoint:
                points.append(VideoMaskPoint(x: Double(pts[2].x / frame.width), y: Double(1 - pts[2].y / frame.height)))
            default:
                break
            }
        }
        if points.count >= 3 { return points }
        let sx = Double(frame.width / shapeDesignSize.width)
        let sy = Double(frame.height / shapeDesignSize.height)
        return (0..<samples).map { index in
            let angle = Double(index) / Double(samples) * .pi * 2
            let rx = effects.shapeRadius * effects.shapeScale / 100 * effects.shapeScaleX / 100 * sx
            let ry = effects.shapeRadius * effects.shapeScale / 100 * effects.shapeScaleY / 100 * sy
            let x = (effects.shapeX + effects.shapePosX) * sx + cos(angle) * rx
            let y = (effects.shapeY + effects.shapePosY) * sy + sin(angle) * ry
            return VideoMaskPoint(x: x / Double(frame.width), y: y / Double(frame.height))
        }
    }

    private static func shapeMask(effects: VideoClipEffects, extent: CGRect) -> CIImage {
        let frame = shapeFrameSize(for: extent)
        if effects.shapeUsePoints, effects.shapePoints.count >= 3 {
            let path = CGMutablePath()
            let mapped = effects.shapePoints.map {
                CGPoint(x: CGFloat($0.x) * frame.width, y: (1 - CGFloat($0.y)) * frame.height)
            }
            path.move(to: mapped[0])
            for point in mapped.dropFirst() { path.addLine(to: point) }
            path.closeSubpath()
            var transform = CGAffineTransform(translationX: extent.minX, y: extent.minY)
            let shifted = path.copy(using: &transform) ?? path
            return raster(path: shifted, extent: extent)
        }
        var transform = CGAffineTransform(translationX: extent.minX, y: extent.minY)
        let path = shapePath(effects: effects, frame: frame).copy(using: &transform) ?? shapePath(effects: effects, frame: frame)
        return raster(path: path, extent: extent)
    }

    private static func shapePath(effects: VideoClipEffects, frame: CGSize) -> CGPath {
        let scale = max(effects.shapeScale / 100, 0.05)
        let sx = frame.width / shapeDesignSize.width
        let sy = frame.height / shapeDesignSize.height
        let rx = max(CGFloat(effects.shapeRadius * scale * effects.shapeScaleX / 100) * sx, 4)
        let ry = max(CGFloat(effects.shapeRadius * scale * effects.shapeScaleY / 100) * sy, 4)
        let cx = CGFloat(effects.shapeX + effects.shapePosX) * sx
        let cy = frame.height - CGFloat(effects.shapeY + effects.shapePosY) * sy
        let curvature = min(max(effects.shapeCurvature / 100, 0), 1)
        let path = CGMutablePath()
        if curvature >= 0.98 {
            path.addEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
        } else {
            let corner = min(rx, ry) * CGFloat(curvature)
            path.addRoundedRect(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2), cornerWidth: corner, cornerHeight: corner)
        }
        var transform = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: CGFloat(-effects.shapeRotation * .pi / 180))
        return path.copy(using: &transform) ?? path
    }

    private static func graduatedMask(effects: VideoClipEffects, extent: CGRect) -> CIImage {
        let radians = CGFloat(effects.maskAngle) * .pi / 180
        let dx = cos(radians)
        let dy = sin(radians)
        let reach = hypot(extent.width, extent.height) * 0.5
        let softness = max(CGFloat(effects.maskSoftness) / 100, 0.04)
        let start = CIVector(x: extent.midX - dx * reach * softness, y: extent.midY - dy * reach * softness)
        let end = CIVector(x: extent.midX + dx * reach * softness, y: extent.midY + dy * reach * softness)
        return CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": start,
            "inputPoint1": end,
            "inputColor0": CIColor.white,
            "inputColor1": CIColor.black
        ])?.outputImage?.cropped(to: extent) ?? CIImage(color: .white).cropped(to: extent)
    }

    private static func vignetteMask(effects: VideoClipEffects, extent: CGRect) -> CIImage {
        let amount = min(max(effects.maskAmount / 100, 0.05), 1)
        let radius = min(extent.width, extent.height) * (0.72 - amount * 0.28)
        return CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: extent.midX, y: extent.midY),
            "inputRadius0": radius * 0.35,
            "inputRadius1": radius,
            "inputColor0": CIColor.white,
            "inputColor1": CIColor.black
        ])?.outputImage?.cropped(to: extent) ?? CIImage(color: .white).cropped(to: extent)
    }

    private static func imageMask(effects: VideoClipEffects, extent: CGRect) -> CIImage? {
        guard let url = resolvedImageURL(effects) else { return nil }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let source = CIImage(contentsOf: url) else { return nil }
        let sx = extent.width / max(source.extent.width, 1)
        let sy = extent.height / max(source.extent.height, 1)
        let scaled = source
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: extent.minX - source.extent.minX * sx, y: extent.minY - source.extent.minY * sy))
        return scaled
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .cropped(to: extent)
    }

    private static func resolvedImageURL(_ effects: VideoClipEffects) -> URL? {
        if let bookmark = effects.maskImageBookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
        }
        guard !effects.maskImagePath.isEmpty else { return nil }
        return URL(fileURLWithPath: effects.maskImagePath)
    }

    private static func lumaMask(_ image: CIImage, effects: VideoClipEffects) -> CIImage {
        let threshold = Float(min(max(effects.maskLumaThreshold / 100, 0), 1))
        let softness = Float(min(max(effects.maskLumaSoftness / 100, 0.02), 0.5))
        let gray = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        return gray.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: CGFloat(1 / softness), y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(-threshold / softness))
        ]).applyingFilter("CIColorClamp")
    }

    private static func greenScreenMask(_ image: CIImage, effects: VideoClipEffects) -> CIImage {
        let hue = Float(effects.maskKeyHue / 360)
        let threshold = Float(min(max(effects.maskKeyThreshold / 100, 0.02), 0.8))
        let softness = Float(min(max(effects.maskKeySoftness / 100, 0.02), 0.5))
        let kernel = """
        kernel vec4 keyGreen(__sample s, float hue, float thresh, float soft) {
            float maxc = max(s.r, max(s.g, s.b));
            float minc = min(s.r, min(s.g, s.b));
            float delta = maxc - minc;
            float h = 0.0;
            if (delta > 0.0001) {
                if (maxc == s.g) { h = (s.b - s.r) / delta; }
                else if (maxc == s.r) { h = (s.g - s.b) / delta; }
                else { h = (s.r - s.g) / delta; }
                h = h / 6.0;
                if (h < 0.0) { h += 1.0; }
            }
            float sat = maxc > 0.0001 ? delta / maxc : 0.0;
            float dh = abs(h - hue);
            dh = min(dh, 1.0 - dh);
            float key = smoothstep(thresh, thresh + soft, dh) ;
            float keep = max(key, 1.0 - sat);
            return vec4(keep, keep, keep, 1.0);
        }
        """
        guard let colorKernel = CIColorKernel(source: kernel) else {
            return CIImage(color: .white).cropped(to: image.extent)
        }
        return colorKernel.apply(extent: image.extent, arguments: [image, hue, threshold, softness]) ?? image
    }

    private static func subjectMask(_ image: CIImage, keepSubject: Bool) -> CIImage? {
        visionLock.lock()
        defer { visionLock.unlock() }
        guard let mask = visionSubject(image) else { return nil }
        return keepSubject ? mask : mask.applyingFilter("CIColorInvert")
    }

    private static func visionSubject(_ image: CIImage) -> CIImage? {
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        if #available(macOS 14.0, *) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            if (try? handler.perform([request])) != nil,
               let observation = request.results?.first,
               !observation.allInstances.isEmpty,
               let buffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) {
                return maskImage(from: buffer, extent: image.extent)
            }
        }
        let person = VNGeneratePersonSegmentationRequest()
        person.qualityLevel = .balanced
        guard (try? handler.perform([person])) != nil, let buffer = person.results?.first?.pixelBuffer else { return nil }
        return maskImage(from: buffer, extent: image.extent)
    }

    private static func maskImage(from buffer: CVPixelBuffer, extent: CGRect) -> CIImage {
        let mask = CIImage(cvPixelBuffer: buffer)
        let sx = extent.width / max(mask.extent.width, 1)
        let sy = extent.height / max(mask.extent.height, 1)
        return mask
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }

    /// Soften a mask on the CPU. The preview compositor's Metal blur can fault on this GPU.
    private static let softenContext = CIContext(options: [
        .useSoftwareRenderer: true,
        .workingColorSpace: NSNull()
    ])

    private static func softenedMask(_ mask: CIImage, radius: CGFloat, extent: CGRect) -> CIImage {
        let blurred = mask
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
        guard let cg = softenContext.createCGImage(blurred, from: extent) else { return mask.cropped(to: extent) }
        return CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }

    private static func raster(path: CGPath, extent: CGRect) -> CIImage {
        let width = max(Int(extent.width.rounded()), 2)
        let height = max(Int(extent.height.rounded()), 2)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return CIImage(color: .white).cropped(to: extent)
        }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: -extent.minX, y: -extent.minY)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(path)
        ctx.fillPath()
        guard let cg = ctx.makeImage() else {
            return CIImage(color: .white).cropped(to: extent)
        }
        return CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }
}

/// Catalog entries shown in the Video inspector and dragged onto a clip.
enum VideoEffectDrag {
    static let prefix = "dagodesk-video-effect:"

    static func payload(kind: String, id: String) -> String {
        prefix + kind + ":" + id
    }

    static func parse(_ raw: String) -> (kind: String, id: String)? {
        guard raw.hasPrefix(prefix) else { return nil }
        let rest = String(raw.dropFirst(prefix.count))
        let parts = rest.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }
}

struct VideoMaskChoice: Identifiable {
    let id: String
    let title: String
    let kind: String
}

struct VideoAudioChoice: Identifiable {
    let id: String
    let title: String
    let category: String
}

enum VideoEffectCatalog {
    static let masks: [VideoMaskChoice] = [
        VideoMaskChoice(id: "Shape", title: "Shape Mask", kind: "Shape"),
        VideoMaskChoice(id: "Graduated", title: "Graduated Mask", kind: "Graduated"),
        VideoMaskChoice(id: "Vignette", title: "Vignette Mask", kind: "Vignette"),
        VideoMaskChoice(id: "Image", title: "Image Mask", kind: "Image"),
        VideoMaskChoice(id: "Luma", title: "Luma Keyer", kind: "Luma"),
        VideoMaskChoice(id: "GreenScreen", title: "Green Screen Keyer", kind: "GreenScreen"),
        VideoMaskChoice(id: "SceneRemoval", title: "Scene Removal Mask", kind: "SceneRemoval"),
        VideoMaskChoice(id: "Magnetic", title: "Magnetic Mask", kind: "Magnetic")
    ]

    static let audioCategories = ["All", "Distortion", "Echo", "EQ", "Levels", "Modulation", "Spaces", "Specialized", "Voice"]

    static let audioEffects: [VideoAudioChoice] = [
        VideoAudioChoice(id: "Drive", title: "Drive", category: "Distortion"),
        VideoAudioChoice(id: "Crush", title: "Crush", category: "Distortion"),
        VideoAudioChoice(id: "Echo", title: "Echo", category: "Echo"),
        VideoAudioChoice(id: "Slapback", title: "Slapback", category: "Echo"),
        VideoAudioChoice(id: "Tone", title: "Tone", category: "EQ"),
        VideoAudioChoice(id: "Boost", title: "Boost", category: "Levels"),
        VideoAudioChoice(id: "Chorus", title: "Chorus", category: "Modulation"),
        VideoAudioChoice(id: "Tremolo", title: "Tremolo", category: "Modulation"),
        VideoAudioChoice(id: "Room", title: "Room", category: "Spaces"),
        VideoAudioChoice(id: "Hall", title: "Hall", category: "Spaces"),
        VideoAudioChoice(id: "Pitch", title: "Pitch", category: "Specialized"),
        VideoAudioChoice(id: "Bitcrush", title: "Bitcrush", category: "Specialized"),
        VideoAudioChoice(id: "Radio", title: "Radio", category: "Voice"),
        VideoAudioChoice(id: "Voice Isolation", title: "Voice Isolation", category: "Voice")
    ]

    static func audio(in category: String) -> [VideoAudioChoice] {
        if category == "All" { return audioEffects }
        return audioEffects.filter { $0.category == category }
    }

    static func applyMask(_ kind: String, to effects: inout VideoClipEffects) {
        effects.maskEnabled = true
        effects.maskKind = kind
        if kind == "Shape" {
            effects.maskShape = "Rounded"
            effects.maskFeather = 45
            effects.shapeRadius = 600
            effects.shapeX = 600
            effects.shapeY = 375
            effects.shapeCurvature = 35
            effects.shapeFillOpacity = 100
            effects.shapeView = "Composite"
            effects.shapeFalloff = 0
            effects.shapeFixedFeather = false
            effects.shapePosX = 0
            effects.shapePosY = 0
            effects.shapeRotation = 0
            effects.shapeScale = 100
            effects.shapeScaleX = 100
            effects.shapeScaleY = 100
            effects.shapeUsePoints = false
            effects.shapePoints = []
        }
    }

    static func applyAudio(_ id: String, to effects: inout VideoClipEffects) {
        switch id {
        case "Tone":
            effects.equalizationEnabled = true
            if abs(effects.eqLow) < 0.01, abs(effects.eqMid) < 0.01, abs(effects.eqHigh) < 0.01 {
                effects.eqHigh = 3
                effects.eqLow = -1
            }
        case "Boost":
            effects.loudnessEnabled = true
            effects.audioEffect = "Boost"
        case "Voice Isolation":
            effects.voiceIsolationEnabled = true
        default:
            effects.audioEffect = id
            if effects.audioEffectAmount < 1 { effects.audioEffectAmount = 45 }
        }
    }
}
