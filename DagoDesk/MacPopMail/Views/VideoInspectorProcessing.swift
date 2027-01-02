import AVFoundation
import CoreImage
import Foundation

/// One source layer inside an inspector video composition.
struct VideoInspectorLayer {
    var trackID: CMPersistentTrackID
    var clipID: UUID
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

/// Latest clip effects, read by the compositor while sliders move.
final class VideoClipEffectStore: @unchecked Sendable {
    static let shared = VideoClipEffectStore()
    private let lock = NSLock()
    private var effects: [UUID: VideoClipEffects] = [:]

    func replace(_ next: [UUID: VideoClipEffects]) {
        lock.lock()
        effects = next
        lock.unlock()
    }

    func set(_ id: UUID, _ value: VideoClipEffects) {
        lock.lock()
        effects[id] = value
        lock.unlock()
    }

    func value(for id: UUID, fallback: VideoClipEffects) -> VideoClipEffects {
        lock.lock()
        defer { lock.unlock() }
        return effects[id] ?? fallback
    }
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
            let effects = VideoClipEffectStore.shared.value(for: layer.clipID, fallback: layer.effects)
            if instruction.previewGradeOnly {
                image = VideoMaskRender.apply(image, effects: effects)
                image = fit(image, into: canvas, fill: effects.spatialConform == "Fill")
            } else {
                image = VideoMaskRender.apply(image, effects: effects)
                var placedLayer = layer
                placedLayer.effects = effects
                image = place(image, layer: placedLayer, canvas: canvas)
            }
            let opacity = fadeOpacity(layer, at: time) * Float(min(max(effects.opacity / 100, 0), 1))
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
    private var echoRight: [Float] = []
    private var echoRightIndex = 0
    private var chorus: [Float] = []
    private var chorusIndex = 0
    private var chorusPhase: Float = 0
    private var tremoloPhase: Float = 0
    private var reverb: [Float] = []
    private var reverbIndex = 0
    private var pitchBuffer: [Float] = []
    private var pitchWrite = 0
    private var pitchRead: Float = 0
    private var lowState: Float = 0
    private var highState: Float = 0
    private var humState: Float = 0
    private var rightLow: Float = 0
    private var rightHigh: Float = 0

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
        prepareBuffers(rate: rate, effect: fx.audioEffect)
        let pan = Float(min(max(fx.pan / 100, -1), 1))
        let leftGain: Float = pan > 0 ? 1 - pan : 1
        let rightGain: Float = pan < 0 ? 1 + pan : 1
        for i in 0..<frames {
            left[i] = processSample(left[i], fx: fx, rate: rate, channel: 0) * leftGain
            if let right {
                right[i] = processSample(right[i], fx: fx, rate: rate, channel: 1) * rightGain
            }
        }
    }

    private func prepareBuffers(rate: Double, effect: String) {
        let echoSeconds = effect == "Slapback" ? 0.12 : 0.28
        let echoCount = max(Int(rate * echoSeconds), 1)
        if echo.count != echoCount {
            echo = [Float](repeating: 0, count: echoCount)
            echoRight = [Float](repeating: 0, count: echoCount)
            echoIndex = 0
            echoRightIndex = 0
        }
        let chorusCount = max(Int(rate * 0.03), 8)
        if chorus.count != chorusCount {
            chorus = [Float](repeating: 0, count: chorusCount)
            chorusIndex = 0
        }
        let reverbCount = max(Int(rate * (effect == "Hall" ? 0.18 : 0.09)), 16)
        if reverb.count != reverbCount {
            reverb = [Float](repeating: 0, count: reverbCount)
            reverbIndex = 0
        }
        let pitchCount = max(Int(rate * 0.05), 32)
        if pitchBuffer.count != pitchCount {
            pitchBuffer = [Float](repeating: 0, count: pitchCount)
            pitchWrite = 0
            pitchRead = 0
        }
    }

    private func processSample(_ input: Float, fx: VideoClipEffects, rate: Double, channel: Int) -> Float {
        var sample = input
        if fx.humRemovalEnabled {
            sample = notch(sample, frequency: fx.humFrequency, sampleRate: rate)
        }
        if fx.noiseRemovalEnabled {
            let amount = Float(min(max(fx.noiseAmount / 100, 0), 1))
            if channel == 0 {
                highState += 0.08 * (sample - highState)
                let gated = abs(sample) < 0.02 * amount ? sample * (1 - 0.85 * amount) : sample
                sample = gated - highState * 0.15 * amount
            } else {
                rightHigh += 0.08 * (sample - rightHigh)
                let gated = abs(sample) < 0.02 * amount ? sample * (1 - 0.85 * amount) : sample
                sample = gated - rightHigh * 0.15 * amount
            }
        }
        if fx.voiceIsolationEnabled || fx.audioEffect == "Radio" {
            let amount = fx.audioEffect == "Radio" ? Float(0.7) : Float(min(max(fx.voiceAmount / 100, 0), 1))
            if channel == 0 {
                lowState += 0.02 * (sample - lowState)
                let voice = sample - lowState
                sample = sample * (1 - amount) + voice * amount
            } else {
                rightLow += 0.02 * (sample - rightLow)
                let voice = sample - rightLow
                sample = sample * (1 - amount) + voice * amount
            }
            if fx.audioEffect == "Radio" {
                sample = tanh(sample * 1.8) * 0.85
            }
        }
        if fx.equalizationEnabled {
            if channel == 0 {
                lowState += 0.04 * (sample - lowState)
                let low = lowState * Float(pow(10, fx.eqLow / 20))
                let high = (sample - lowState) * Float(pow(10, fx.eqHigh / 20))
                let mid = (sample - lowState) * Float(pow(10, fx.eqMid / 20))
                sample = low + mid * 0.5 + high * 0.5
            } else {
                rightLow += 0.04 * (sample - rightLow)
                let low = rightLow * Float(pow(10, fx.eqLow / 20))
                let high = (sample - rightLow) * Float(pow(10, fx.eqHigh / 20))
                let mid = (sample - rightLow) * Float(pow(10, fx.eqMid / 20))
                sample = low + mid * 0.5 + high * 0.5
            }
        }
        if fx.loudnessEnabled || fx.audioEffect == "Boost" {
            let lift = Float(1 + (fx.loudnessEnabled ? fx.loudnessAmount : fx.audioEffectAmount) / 140)
            sample = tanh(sample * lift)
        }
        let wet = Float(min(max(fx.audioEffectAmount / 100, 0), 1))
        switch fx.audioEffect {
        case "Echo", "Slapback":
            sample = delay(sample, wet: wet * (fx.audioEffect == "Slapback" ? 0.55 : 0.45), feedback: fx.audioEffect == "Slapback" ? 0.18 : 0.35, channel: channel)
        case "Brighten":
            sample = sample + (sample - (channel == 0 ? lowState : rightLow)) * Float(fx.audioEffectAmount / 180)
        case "Drive":
            sample = tanh(sample * (1.4 + wet * 4.5))
        case "Crush":
            let steps = max(4, Int(28 - wet * 22))
            sample = Float(Int(sample * Float(steps))) / Float(steps)
            sample = min(max(sample * (1 + wet), -1), 1)
        case "Chorus":
            sample = chorusSample(sample, wet: wet, rate: rate)
        case "Tremolo":
            tremoloPhase += Float(2 * Double.pi * 5.5 / rate)
            if tremoloPhase > Float.pi * 2 { tremoloPhase -= Float.pi * 2 }
            sample *= 1 - wet * 0.55 * (0.5 + 0.5 * sin(tremoloPhase))
        case "Room", "Hall":
            sample = reverbSample(sample, wet: wet * (fx.audioEffect == "Hall" ? 0.55 : 0.38))
        case "Pitch":
            sample = pitchSample(sample, ratio: 1 + wet * 0.35)
        case "Bitcrush":
            let hold = max(1, Int(1 + wet * 10))
            if pitchWrite % hold == 0 {
                pitchBuffer[0] = sample
            }
            sample = pitchBuffer[0]
            pitchWrite += 1
        default:
            break
        }
        return sample
    }

    private func delay(_ sample: Float, wet: Float, feedback: Float, channel: Int) -> Float {
        if channel == 0 {
            let delayed = echo[echoIndex]
            echo[echoIndex] = sample + delayed * feedback
            echoIndex = (echoIndex + 1) % max(echo.count, 1)
            return sample + delayed * wet
        }
        let delayed = echoRight[echoRightIndex]
        echoRight[echoRightIndex] = sample + delayed * feedback
        echoRightIndex = (echoRightIndex + 1) % max(echoRight.count, 1)
        return sample + delayed * wet
    }

    private func chorusSample(_ sample: Float, wet: Float, rate: Double) -> Float {
        chorus[chorusIndex] = sample
        chorusPhase += Float(2 * Double.pi * 0.8 / rate)
        if chorusPhase > Float.pi * 2 { chorusPhase -= Float.pi * 2 }
        let span = Float(max(chorus.count - 1, 1))
        let offset = (0.35 + 0.3 * (0.5 + 0.5 * sin(chorusPhase))) * span
        let read = (Float(chorusIndex) - offset + span).truncatingRemainder(dividingBy: span)
        let i0 = Int(read) % chorus.count
        let delayed = chorus[i0]
        chorusIndex = (chorusIndex + 1) % chorus.count
        return sample * (1 - wet * 0.45) + delayed * wet * 0.7
    }

    private func reverbSample(_ sample: Float, wet: Float) -> Float {
        let delayed = reverb[reverbIndex]
        reverb[reverbIndex] = sample + delayed * 0.62
        reverbIndex = (reverbIndex + 1) % max(reverb.count, 1)
        return sample + delayed * wet
    }

    private func pitchSample(_ sample: Float, ratio: Float) -> Float {
        pitchBuffer[pitchWrite] = sample
        pitchWrite = (pitchWrite + 1) % pitchBuffer.count
        pitchRead += ratio
        if pitchRead >= Float(pitchBuffer.count) { pitchRead -= Float(pitchBuffer.count) }
        let index = Int(pitchRead) % pitchBuffer.count
        return pitchBuffer[index]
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
