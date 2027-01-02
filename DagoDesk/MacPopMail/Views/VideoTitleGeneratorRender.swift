import AppKit
import AVFoundation
import CoreGraphics
import CoreText
import Foundation

/// Draws original title and generator frames, and writes them to a movie DagoDesk can edit.
enum VideoTitleGeneratorRender {
    private static var thumbnailCache: [String: NSImage] = [:]

    static func cacheFolder() -> URL {
        let folder = DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("VideoGenerated", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func thumbnail(for item: VideoLibraryItem, size: CGSize = CGSize(width: 160, height: 90)) -> NSImage {
        let key = "\(item.id)-\(Int(size.width))x\(Int(size.height))"
        if let cached = thumbnailCache[key] { return cached }
        let image = frame(spec: item.makeSpec(), time: item.animated ? 1.2 : 0, duration: VideoTitleGeneratorCatalog.movieDuration, size: size)
        let nsImage = NSImage(cgImage: image, size: NSSize(width: size.width, height: size.height))
        thumbnailCache[key] = nsImage
        return nsImage
    }

    static func previewImage(spec: VideoGeneratedSpec, time: TimeInterval, duration: TimeInterval) -> NSImage {
        let image = frame(spec: spec, time: time, duration: duration)
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    static func frame(
        spec: VideoGeneratedSpec,
        time: TimeInterval,
        duration: TimeInterval,
        size: CGSize = VideoTitleGeneratorCatalog.renderSize
    ) -> CGImage {
        let width = max(Int(size.width.rounded()), 16)
        let height = max(Int(size.height.rounded()), 16)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return fallbackImage(width: width, height: height)
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(spec: spec, time: time, duration: max(duration, 0.1), in: context, size: CGSize(width: width, height: height))
        return context.makeImage() ?? fallbackImage(width: width, height: height)
    }

    static func writeMovie(spec: VideoGeneratedSpec, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let size = VideoTitleGeneratorCatalog.renderSize
        let fps = VideoTitleGeneratorCatalog.framesPerSecond
        let duration = VideoTitleGeneratorCatalog.movieDuration
        let frameCount = max(Int((duration * Double(fps)).rounded()), 1)
        let item = VideoTitleGeneratorCatalog.item(id: spec.itemID)
        let animated = item?.animated == true

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )
        guard writer.canAdd(input) else {
            throw RenderError.writerUnavailable
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? RenderError.writerUnavailable
        }
        writer.startSession(atSourceTime: .zero)

        let still = animated ? nil : frame(spec: spec, time: 0, duration: duration, size: size)
        for index in 0..<frameCount {
            let time = Double(index) / Double(fps)
            let image = still ?? frame(spec: spec, time: time, duration: duration, size: size)
            guard let buffer = pixelBuffer(from: image, size: size) else {
                throw RenderError.frameFailed
            }
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.004)
            }
            let presentation = CMTime(value: CMTimeValue(index), timescale: fps)
            if !adaptor.append(buffer, withPresentationTime: presentation) {
                throw writer.error ?? RenderError.frameFailed
            }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        if writer.status != .completed {
            throw writer.error ?? RenderError.writerUnavailable
        }
    }

    private static func draw(
        spec: VideoGeneratedSpec,
        time: TimeInterval,
        duration: TimeInterval,
        in context: CGContext,
        size: CGSize
    ) {
        switch spec.itemID {
        case "title.3d.block":
            draw3DTitle(spec.text, in: context, size: size)
        case "title.3d-cinematic.wide":
            drawCinematicTitle(spec.text, in: context, size: size)
        case "title.360.ring":
            drawRingTitle(spec.text, in: context, size: size)
        case "title.basic.center":
            drawCenteredText(spec.text, fontSize: size.height * 0.12, color: .white, in: context, size: size, y: size.height * 0.46)
        case "title.build.fade":
            drawBuildTitle(spec.text, time: time, duration: duration, in: context, size: size)
        case "title.bumper.opener":
            drawBumper(spec, time: time, duration: duration, in: context, size: size)
        case "title.credits.roll":
            drawCredits(spec.text, time: time, duration: duration, in: context, size: size)
        case "title.dynamic.slide":
            drawDynamicTitle(spec.text, time: time, duration: duration, in: context, size: size)
        case "title.elements.bar":
            drawBarTitle(spec.text, in: context, size: size)
        case "title.essential.clean":
            drawEssentialTitle(spec.text, in: context, size: size)
        case "title.lower-third.name":
            drawLowerThird(spec, in: context, size: size)
        case "title.social.handle":
            drawSocial(spec, in: context, size: size)
        case "title.subtitles.caption":
            drawSubtitle(spec.text, in: context, size: size)
        case "generator.360.horizon":
            drawHorizonWrap(in: context, size: size)
        case "generator.backgrounds.dusk":
            drawDuskWash(in: context, size: size)
        case "generator.dynamic.drift":
            drawDriftingLights(time: time, duration: duration, in: context, size: size)
        case "generator.elements.marks":
            drawCornerMarks(in: context, size: size)
        case "generator.essential.slate":
            drawSoftSlate(in: context, size: size)
        case "generator.objects.disc":
            drawRoundObject(in: context, size: size)
        case "generator.pattern.grid":
            drawLineGrid(in: context, size: size)
        case "generator.solids.navy":
            fill(context, size: size, color: CGColor(red: 0.10, green: 0.18, blue: 0.38, alpha: 1))
        case "generator.textures.grain":
            drawPaperGrain(in: context, size: size)
        default:
            if spec.kind == .title {
                drawCenteredText(spec.text, fontSize: size.height * 0.1, color: .white, in: context, size: size, y: size.height * 0.46)
            } else {
                fill(context, size: size, color: CGColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1))
            }
        }
    }

    // MARK: - Titles

    private static func draw3DTitle(_ text: String, in context: CGContext, size: CGSize) {
        let fontSize = size.height * 0.13
        for step in stride(from: 10, through: 1, by: -1) {
            let shade = 0.18 + CGFloat(step) * 0.03
            drawCenteredText(
                text,
                fontSize: fontSize,
                color: CGColor(gray: shade, alpha: 1),
                in: context,
                size: size,
                y: size.height * 0.46 + CGFloat(step) * 1.4,
                xOffset: CGFloat(step) * 1.1
            )
        }
        drawCenteredText(text, fontSize: fontSize, color: CGColor(red: 0.95, green: 0.86, blue: 0.55, alpha: 1), in: context, size: size, y: size.height * 0.46)
    }

    private static func drawCinematicTitle(_ text: String, in context: CGContext, size: CGSize) {
        context.setFillColor(CGColor(gray: 0, alpha: 0.92))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.12))
        context.fill(CGRect(x: 0, y: size.height * 0.88, width: size.width, height: size.height * 0.12))
        drawCenteredText(text, fontSize: size.height * 0.11, color: .white, in: context, size: size, y: size.height * 0.46)
        context.setStrokeColor(CGColor(red: 0.82, green: 0.70, blue: 0.38, alpha: 0.9))
        context.setLineWidth(2)
        context.stroke(CGRect(x: size.width * 0.28, y: size.height * 0.58, width: size.width * 0.44, height: 0))
    }

    private static func drawRingTitle(_ text: String, in context: CGContext, size: CGSize) {
        let inset = size.height * 0.12
        let ring = CGRect(x: (size.width - size.height) / 2 + inset, y: inset, width: size.height - inset * 2, height: size.height - inset * 2)
        context.setStrokeColor(CGColor(red: 0.45, green: 0.78, blue: 0.92, alpha: 0.95))
        context.setLineWidth(size.height * 0.018)
        context.strokeEllipse(in: ring)
        context.setStrokeColor(CGColor(red: 0.45, green: 0.78, blue: 0.92, alpha: 0.35))
        context.setLineWidth(size.height * 0.008)
        context.strokeEllipse(in: ring.insetBy(dx: size.height * 0.05, dy: size.height * 0.05))
        drawCenteredText(text, fontSize: size.height * 0.08, color: .white, in: context, size: size, y: size.height * 0.47)
    }

    private static func drawBuildTitle(_ text: String, time: TimeInterval, duration: TimeInterval, in context: CGContext, size: CGSize) {
        let fadeIn = min(1, time / 0.8)
        let fadeOut = min(1, max(0, duration - time) / 0.8)
        let alpha = CGFloat(min(fadeIn, fadeOut))
        let rise = (1 - CGFloat(fadeIn)) * size.height * 0.06
        drawCenteredText(
            text,
            fontSize: size.height * 0.11,
            color: CGColor(gray: 1, alpha: alpha),
            in: context,
            size: size,
            y: size.height * 0.46 + rise
        )
    }

    private static func drawBumper(_ spec: VideoGeneratedSpec, time: TimeInterval, duration: TimeInterval, in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1))
        let pulse = 0.55 + 0.45 * sin(time / max(duration, 0.1) * .pi)
        context.setFillColor(CGColor(red: 0.20, green: 0.48, blue: 0.86, alpha: CGFloat(pulse)))
        context.fill(CGRect(x: 0, y: size.height * 0.42, width: size.width, height: size.height * 0.16))
        drawCenteredText(spec.text, fontSize: size.height * 0.12, color: .white, in: context, size: size, y: size.height * 0.44)
        drawCenteredText(spec.secondaryText, fontSize: size.height * 0.04, color: CGColor(gray: 0.85, alpha: 1), in: context, size: size, y: size.height * 0.64)
    }

    private static func drawCredits(_ text: String, time: TimeInterval, duration: TimeInterval, in context: CGContext, size: CGSize) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let travel = size.height * 1.3
        let progress = CGFloat(time / max(duration, 0.1))
        var y = size.height * 0.85 - progress * travel
        for line in lines {
            drawCenteredText(line, fontSize: size.height * 0.055, color: .white, in: context, size: size, y: y)
            y += size.height * 0.09
        }
    }

    private static func drawDynamicTitle(_ text: String, time: TimeInterval, duration: TimeInterval, in context: CGContext, size: CGSize) {
        let wave = sin(time / max(duration, 0.1) * .pi * 2)
        drawCenteredText(
            text,
            fontSize: size.height * 0.11,
            color: .white,
            in: context,
            size: size,
            y: size.height * 0.46,
            xOffset: CGFloat(wave) * size.width * 0.04
        )
    }

    private static func drawBarTitle(_ text: String, in context: CGContext, size: CGSize) {
        context.setFillColor(CGColor(red: 0.86, green: 0.33, blue: 0.22, alpha: 0.95))
        context.fill(CGRect(x: size.width * 0.18, y: size.height * 0.40, width: size.width * 0.08, height: size.height * 0.16))
        drawText(
            text,
            fontSize: size.height * 0.10,
            color: .white,
            in: context,
            rect: CGRect(x: size.width * 0.29, y: size.height * 0.40, width: size.width * 0.55, height: size.height * 0.16),
            alignment: .left
        )
    }

    private static func drawEssentialTitle(_ text: String, in context: CGContext, size: CGSize) {
        drawCenteredText(text, fontSize: size.height * 0.10, color: .white, in: context, size: size, y: size.height * 0.42)
        context.setFillColor(CGColor(gray: 1, alpha: 0.85))
        context.fill(CGRect(x: size.width * 0.40, y: size.height * 0.56, width: size.width * 0.20, height: 3))
    }

    private static func drawLowerThird(_ spec: VideoGeneratedSpec, in context: CGContext, size: CGSize) {
        let bar = CGRect(x: size.width * 0.06, y: size.height * 0.70, width: size.width * 0.52, height: size.height * 0.18)
        context.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.88))
        context.fill(bar)
        context.setFillColor(CGColor(red: 0.22, green: 0.62, blue: 0.92, alpha: 1))
        context.fill(CGRect(x: bar.minX, y: bar.minY, width: 8, height: bar.height))
        drawText(spec.text, fontSize: size.height * 0.055, color: .white, in: context, rect: bar.insetBy(dx: 24, dy: 10), alignment: .left)
        drawText(
            spec.secondaryText,
            fontSize: size.height * 0.035,
            color: CGColor(red: 0.72, green: 0.84, blue: 0.95, alpha: 1),
            in: context,
            rect: CGRect(x: bar.minX + 24, y: bar.minY + bar.height * 0.52, width: bar.width - 36, height: bar.height * 0.38),
            alignment: .left
        )
    }

    private static func drawSocial(_ spec: VideoGeneratedSpec, in context: CGContext, size: CGSize) {
        let card = CGRect(x: size.width * 0.58, y: size.height * 0.10, width: size.width * 0.34, height: size.height * 0.22)
        context.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 0.86))
        context.fill(card)
        drawText(spec.text, fontSize: size.height * 0.045, color: .white, in: context, rect: card.insetBy(dx: 16, dy: 14), alignment: .left)
        drawText(
            spec.secondaryText,
            fontSize: size.height * 0.032,
            color: CGColor(gray: 0.78, alpha: 1),
            in: context,
            rect: CGRect(x: card.minX + 16, y: card.minY + card.height * 0.52, width: card.width - 32, height: card.height * 0.34),
            alignment: .left
        )
    }

    private static func drawSubtitle(_ text: String, in context: CGContext, size: CGSize) {
        let box = CGRect(x: size.width * 0.12, y: size.height * 0.82, width: size.width * 0.76, height: size.height * 0.12)
        context.setFillColor(CGColor(gray: 0, alpha: 0.55))
        context.fill(box)
        drawText(text, fontSize: size.height * 0.045, color: .white, in: context, rect: box.insetBy(dx: 12, dy: 8), alignment: .center)
    }

    // MARK: - Generators

    private static func drawHorizonWrap(in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.05, green: 0.10, blue: 0.20, alpha: 1))
        let colors = [
            CGColor(red: 0.18, green: 0.42, blue: 0.72, alpha: 1),
            CGColor(red: 0.92, green: 0.62, blue: 0.32, alpha: 1),
            CGColor(red: 0.10, green: 0.16, blue: 0.28, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.48, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0), options: [])
        }
        context.setFillColor(CGColor(gray: 0, alpha: 0.28))
        context.fillEllipse(in: CGRect(x: -size.width * 0.1, y: size.height * 0.18, width: size.width * 1.2, height: size.height * 0.64))
    }

    private static func drawDuskWash(in context: CGContext, size: CGSize) {
        let colors = [
            CGColor(red: 0.16, green: 0.10, blue: 0.28, alpha: 1),
            CGColor(red: 0.78, green: 0.34, blue: 0.28, alpha: 1),
            CGColor(red: 0.96, green: 0.72, blue: 0.38, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
        }
    }

    private static func drawDriftingLights(time: TimeInterval, duration: TimeInterval, in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.06, green: 0.08, blue: 0.16, alpha: 1))
        let progress = CGFloat(time / max(duration, 0.1))
        let blobs: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
            (0.20 + progress * 0.35, 0.30, 0.28, CGColor(red: 0.22, green: 0.48, blue: 0.90, alpha: 0.55)),
            (0.70 - progress * 0.25, 0.62, 0.34, CGColor(red: 0.86, green: 0.38, blue: 0.42, alpha: 0.45)),
            (0.48, 0.22 + progress * 0.30, 0.22, CGColor(red: 0.30, green: 0.78, blue: 0.70, alpha: 0.40))
        ]
        for blob in blobs {
            context.setFillColor(blob.3)
            let diameter = size.height * blob.2
            context.fillEllipse(in: CGRect(
                x: blob.0 * size.width - diameter / 2,
                y: blob.1 * size.height - diameter / 2,
                width: diameter,
                height: diameter
            ))
        }
    }

    private static func drawCornerMarks(in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1))
        context.setStrokeColor(CGColor(red: 0.90, green: 0.78, blue: 0.42, alpha: 1))
        context.setLineWidth(4)
        let m: CGFloat = 36
        let len: CGFloat = 48
        let corners = [
            CGPoint(x: m, y: m),
            CGPoint(x: size.width - m, y: m),
            CGPoint(x: m, y: size.height - m),
            CGPoint(x: size.width - m, y: size.height - m)
        ]
        for (index, point) in corners.enumerated() {
            let dx: CGFloat = index % 2 == 0 ? len : -len
            let dy: CGFloat = index < 2 ? len : -len
            context.move(to: CGPoint(x: point.x + dx, y: point.y))
            context.addLine(to: point)
            context.addLine(to: CGPoint(x: point.x, y: point.y + dy))
            context.strokePath()
        }
    }

    private static func drawSoftSlate(in context: CGContext, size: CGSize) {
        let colors = [
            CGColor(red: 0.22, green: 0.25, blue: 0.30, alpha: 1),
            CGColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawRadialGradient(
                gradient,
                startCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.42),
                startRadius: 20,
                endCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.5),
                endRadius: size.width * 0.7,
                options: [.drawsAfterEndLocation]
            )
        }
    }

    private static func drawRoundObject(in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.18, green: 0.20, blue: 0.22, alpha: 1))
        let diameter = size.height * 0.42
        let rect = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)
        context.setFillColor(CGColor(red: 0.86, green: 0.55, blue: 0.22, alpha: 1))
        context.fillEllipse(in: rect)
        context.setFillColor(CGColor(gray: 1, alpha: 0.28))
        context.fillEllipse(in: rect.insetBy(dx: diameter * 0.22, dy: diameter * 0.28).offsetBy(dx: -diameter * 0.08, dy: -diameter * 0.08))
    }

    private static func drawLineGrid(in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.09, green: 0.16, blue: 0.18, alpha: 1))
        context.setStrokeColor(CGColor(red: 0.55, green: 0.78, blue: 0.74, alpha: 0.55))
        context.setLineWidth(1.5)
        let step = size.width / 16
        var x: CGFloat = 0
        while x <= size.width {
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: size.height))
            x += step
        }
        var y: CGFloat = 0
        while y <= size.height {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: size.width, y: y))
            y += step
        }
        context.strokePath()
    }

    private static func drawPaperGrain(in context: CGContext, size: CGSize) {
        fill(context, size: size, color: CGColor(red: 0.78, green: 0.74, blue: 0.66, alpha: 1))
        var seed: UInt64 = 0xD460DE5C
        for _ in 0..<1800 {
            seed = seed &* 6364136223846793005 &+ 1
            let x = CGFloat(seed % UInt64(size.width))
            seed = seed &* 6364136223846793005 &+ 1
            let y = CGFloat(seed % UInt64(size.height))
            let shade = CGFloat((seed >> 16) % 40) / 255
            context.setFillColor(CGColor(gray: 0.35 + shade, alpha: 0.18))
            context.fill(CGRect(x: x, y: y, width: 2, height: 2))
        }
    }

    // MARK: - Drawing helpers

    private static func fill(_ context: CGContext, size: CGSize, color: CGColor) {
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: size))
    }

    private static func drawCenteredText(
        _ text: String,
        fontSize: CGFloat,
        color: CGColor,
        in context: CGContext,
        size: CGSize,
        y: CGFloat,
        xOffset: CGFloat = 0
    ) {
        drawText(
            text,
            fontSize: fontSize,
            color: color,
            in: context,
            rect: CGRect(x: size.width * 0.08 + xOffset, y: y, width: size.width * 0.84, height: fontSize * 1.4),
            alignment: .center
        )
    }

    private static func drawText(
        _ text: String,
        fontSize: CGFloat,
        color: CGColor,
        in context: CGContext,
        rect: CGRect,
        alignment: CTTextAlignment
    ) {
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        var alignment = alignment
        let paragraph = withUnsafeBytes(of: &alignment) { bytes -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: bytes.baseAddress!
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(cgColor: color) ?? .white,
            .paragraphStyle: paragraph
        ]
        let attributed = NSAttributedString(string: text.isEmpty ? " " : text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        // Core Text draws in a y-up space; the canvas is y-down after the flip, so flip the text box.
        context.saveGState()
        context.translateBy(x: 0, y: rect.maxY + rect.minY)
        context.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributed.length), path, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    private static func pixelBuffer(from image: CGImage, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.clear(CGRect(origin: .zero, size: size))
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return buffer
    }

    private static func fallbackImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    enum RenderError: LocalizedError {
        case writerUnavailable
        case frameFailed

        var errorDescription: String? {
            switch self {
            case .writerUnavailable: return "DagoDesk could not write the generated movie."
            case .frameFailed: return "DagoDesk could not draw a generated frame."
            }
        }
    }
}
