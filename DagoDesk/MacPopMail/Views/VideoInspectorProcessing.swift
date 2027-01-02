import AVFoundation
import CoreImage
import Foundation

/// One source layer inside an inspector video composition.
struct VideoInspectorLayer {
    var trackID: CMPersistentTrackID
    var start: TimeInterval
    var duration: TimeInterval
    var fadeIn: TimeInterval
    var fadeOut: TimeInterval
    var effects: VideoClipEffects
    var preferredTransform: CGAffineTransform
    var naturalSize: CGSize
    var destination: CGRect
    /// Preview channel players already sit in a SwiftUI layer, so export-only placement stays off.
    var appliesClipTransform: Bool
}

final class VideoInspectorInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    private let sourceTrackIDs: [CMPersistentTrackID]
    var requiredSourceTrackIDs: [NSValue]? {
        sourceTrackIDs.map { NSNumber(value: $0) }
    }
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let layers: [VideoInspectorLayer]
    let renderSize: CGSize
    let previewGradeOnly: Bool

    init(timeRange: CMTimeRange, layers: [VideoInspectorLayer], renderSize: CGSize, previewGradeOnly: Bool) {
        self.timeRange = timeRange
        self.layers = layers
        self.renderSize = renderSize
        self.previewGradeOnly = previewGradeOnly
        self.sourceTrackIDs = layers.map(\.trackID)
        super.init()
    }
}

/// Composites clip frames and applies the inspector grade.
final class VideoInspectorCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.workingColorSpace: NSNull()])
    private let queue = DispatchQueue(label: "dagodesk.video.inspector.compositor")

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            self.render(request)
        }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? VideoInspectorInstruction,
              let destination = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "DagoDesk.VideoInspector", code: 2))
            return
        }
        let time = request.compositionTime.seconds
        let canvas = CGRect(origin: .zero, size: instruction.renderSize)
        var accumulator = CIImage(color: .black).cropped(to: canvas)

        for layer in instruction.layers {
            guard time + 0.001 >= layer.start, time <= layer.start + layer.duration + 0.001 else { continue }
            guard let buffer = request.sourceFrame(byTrackID: layer.trackID) else { continue }
            var image = CIImage(cvPixelBuffer: buffer)
            image = orient(image, transform: layer.preferredTransform, naturalSize: layer.naturalSize)
            image = VideoInspectorRender.gradedImage(image, effects: layer.effects, previewCrop: true)
            if instruction.previewGradeOnly {
                image = fit(image, into: canvas, fill: layer.effects.spatialConform == "Fill")
            } else {
                image = place(image, layer: layer, canvas: canvas)
            }
            let opacity = fadeOpacity(layer, at: time) * Float(min(max(layer.effects.opacity / 100, 0), 1))
            if opacity < 0.999 {
                image = image.applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
                ])
            }
            if let filter = VideoInspectorRender.blendFilter(for: layer.effects.blendMode) {
                accumulator = image.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: accumulator])
            } else {
                accumulator = image.composited(over: accumulator)
            }
        }

        context.render(accumulator, to: destination)
        request.finish(withComposedVideoFrame: destination)
    }

    private func orient(_ image: CIImage, transform: CGAffineTransform, naturalSize: CGSize) -> CIImage {
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform)
        var next = image.transformed(by: transform)
        next = next.transformed(by: CGAffineTransform(translationX: -oriented.origin.x, y: -oriented.origin.y))
        return next
    }

    private func fit(_ image: CIImage, into canvas: CGRect, fill: Bool) -> CIImage {
        let extent = image.extent
        guard extent.width > 1, extent.height > 1 else { return image }
        let scale = fill
            ? max(canvas.width / extent.width, canvas.height / extent.height)
            : min(canvas.width / extent.width, canvas.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = canvas.midX - scaled.extent.midX
        let dy = canvas.midY - scaled.extent.midY
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: canvas)
    }

    private func place(_ image: CIImage, layer: VideoInspectorLayer, canvas: CGRect) -> CIImage {
        var placed = fit(image, into: layer.destination, fill: layer.effects.spatialConform == "Fill")
        guard layer.appliesClipTransform, layer.effects.transformEnabled else { return placed }
        let effects = layer.effects
        let scaleX = CGFloat(effects.scaleAll / 100 * effects.scaleX / 100)
        let scaleY = CGFloat(effects.scaleAll / 100 * effects.scaleY / 100)
        let anchor = CGPoint(
            x: layer.destination.midX + CGFloat(effects.anchorX),
            y: layer.destination.midY - CGFloat(effects.anchorY)
        )
        var transform = CGAffineTransform.identity
        transform = transform.translatedBy(x: anchor.x, y: anchor.y)
        transform = transform.rotated(by: CGFloat(-effects.rotation * .pi / 180))
        transform = transform.scaledBy(x: scaleX, y: scaleY)
        transform = transform.translatedBy(x: -anchor.x, y: -anchor.y)
        transform = transform.translatedBy(x: CGFloat(effects.positionX), y: CGFloat(-effects.positionY))
        placed = placed.transformed(by: transform)
        return placed
    }

    private func fadeOpacity(_ layer: VideoInspectorLayer, at time: TimeInterval) -> Float {
        let local = time - layer.start
        var opacity: Float = 1
        if layer.fadeIn > 0.02, local < layer.fadeIn {
            opacity = Float(max(local / layer.fadeIn, 0))
        }
        let remaining = layer.duration - local
        if layer.fadeOut > 0.02, remaining < layer.fadeOut {
            opacity = min(opacity, Float(max(remaining / layer.fadeOut, 0)))
        }
        return opacity
    }
}

/// Live audio settings read by the playback tap.
final class VideoAudioEffectBox: @unchecked Sendable {
    private let lock = NSLock()
    private var effects = VideoClipEffects()
    private var echo: [Float] = []
    private var echoIndex = 0
    private var lowState: Float = 0
    private var highState: Float = 0
    private var humState: Float = 0

    func update(_ next: VideoClipEffects) {
        lock.lock()
        effects = next
        lock.unlock()
    }

    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frames: Int, sampleRate: Double) {
        lock.lock()
        let fx = effects
        lock.unlock()
        guard fx.needsAudioProcessing || abs(fx.volumeDB) > 0.01 else { return }
        let rate = max(sampleRate, 8000)
        if echo.count != Int(rate * 0.28) {
            echo = [Float](repeating: 0, count: max(Int(rate * 0.28), 1))
            echoIndex = 0
        }
        let pan = Float(min(max(fx.pan / 100, -1), 1))
        let leftGain: Float = pan > 0 ? 1 - pan : 1
        let rightGain: Float = pan < 0 ? 1 + pan : 1
        for i in 0..<frames {
            var sample = left[i]
            if fx.humRemovalEnabled {
                sample = notch(sample, frequency: fx.humFrequency, sampleRate: rate)
            }
            if fx.noiseRemovalEnabled {
                let amount = Float(min(max(fx.noiseAmount / 100, 0), 1))
                highState += 0.08 * (sample - highState)
                let gated = abs(sample) < 0.02 * amount ? sample * (1 - 0.85 * amount) : sample
                sample = gated - highState * 0.15 * amount
            }
            if fx.voiceIsolationEnabled {
                let amount = Float(min(max(fx.voiceAmount / 100, 0), 1))
                lowState += 0.02 * (sample - lowState)
                let voice = sample - lowState
                sample = sample * (1 - amount) + voice * amount
            }
            if fx.equalizationEnabled {
                lowState += 0.04 * (sample - lowState)
                let low = lowState * Float(pow(10, fx.eqLow / 20))
                let high = (sample - lowState) * Float(pow(10, fx.eqHigh / 20))
                let mid = (sample - lowState) * Float(pow(10, fx.eqMid / 20))
                sample = low + mid * 0.5 + high * 0.5
            }
            if fx.loudnessEnabled {
                let lift = Float(1 + fx.loudnessAmount / 140)
                sample = tanh(sample * lift)
            }
            if fx.audioEffect == "Echo" {
                let delayed = echo[echoIndex]
                let wet = Float(min(max(fx.audioEffectAmount / 100, 0), 1)) * 0.45
                echo[echoIndex] = sample + delayed * 0.35
                sample += delayed * wet
                echoIndex = (echoIndex + 1) % echo.count
            } else if fx.audioEffect == "Brighten" {
                sample = sample + (sample - lowState) * Float(fx.audioEffectAmount / 180)
            }
            left[i] = sample * leftGain
            if let right {
                right[i] = (right[i] == sample ? sample : right[i]) * rightGain
                // The right channel is processed with the same filters using the already shaped left sample
                // only when the source is mono. Stereo right is shaped below.
            }
        }
        if let right, frames > 0 {
            // Re-run a lighter pan-only pass if the buffer is stereo and the loop wrote the left-shaped sample.
            // Stereo right was overwritten only in the mono case above; apply pan to the original right samples
            // by scaling whatever is currently stored when the channels differed.
            for i in 0..<frames {
                right[i] *= rightGain
                left[i] *= 1
            }
        }
    }

    private func notch(_ sample: Float, frequency: Double, sampleRate: Double) -> Float {
        let w = Float(2 * Double.pi * frequency / sampleRate)
        let r: Float = 0.96
        let filtered = sample - 2 * cos(w) * humState + humState
        humState = sample
        return sample * (1 - r) + filtered * 0.02 + sample * r * 0.15
    }
}

enum VideoAudioTap {
    static func attach(_ box: VideoAudioEffectBox, to params: AVMutableAudioMixInputParameters) {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(box).toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { _ in },
            prepare: { _, _, _ in },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<VideoAudioEffectBox>.fromOpaque(storage).takeUnretainedValue()
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                guard let first = buffers.first, let data = first.mData else { return }
                let frames = Int(numberFrames)
                let left = data.assumingMemoryBound(to: Float.self)
                var right: UnsafeMutablePointer<Float>?
                if buffers.count > 1, let second = buffers[1].mData {
                    right = second.assumingMemoryBound(to: Float.self)
                }
                box.process(left: left, right: right, frames: frames, sampleRate: 48000)
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        if status == noErr, let tap {
            params.audioTapProcessor = tap
        }
    }
}
