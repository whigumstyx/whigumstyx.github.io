import AVFoundation
import Foundation
import MediaToolbox

enum AudioEffectDrag {
    static let prefix = "dagodesk-audio-effect:"

    static func payload(_ kind: AudioEditorEffectKind) -> String {
        prefix + kind.rawValue
    }

    static func kind(from payload: String) -> AudioEditorEffectKind? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { return nil }
        return AudioEditorEffectKind(rawValue: String(trimmed.dropFirst(prefix.count)))
    }
}

enum AudioEditorEffectCategory: String, CaseIterable, Identifiable, Codable, Hashable {
    case all = "All"
    case distortion = "Distortion"
    case echo = "Echo"
    case eq = "EQ"
    case levels = "Levels"
    case modulation = "Modulation"
    case spaces = "Spaces"
    case specialized = "Specialized"
    case voice = "Voice"

    var id: String { rawValue }

    static var browserCategories: [AudioEditorEffectCategory] {
        allCases
    }
}

enum AudioEditorEffectKind: String, CaseIterable, Identifiable, Codable, Hashable {
    case distortion = "Distortion"
    case overdrive = "Overdrive"
    case bitcrush = "Bitcrush"
    case echo = "Echo"
    case delay = "Delay"
    case bassBoost = "Bass Boost"
    case treble = "Treble"
    case telephoneEQ = "Telephone"
    case gainBoost = "Gain Boost"
    case compressor = "Compressor"
    case limiter = "Limiter"
    case chorus = "Chorus"
    case tremolo = "Tremolo"
    case roomReverb = "Room Reverb"
    case hallReverb = "Hall Reverb"
    case pitchUp = "Pitch Up"
    case pitchDown = "Pitch Down"
    case radioVoice = "Radio Voice"
    case clearVoice = "Clear Voice"

    var id: String { rawValue }

    var category: AudioEditorEffectCategory {
        switch self {
        case .distortion, .overdrive, .bitcrush: return .distortion
        case .echo, .delay: return .echo
        case .bassBoost, .treble, .telephoneEQ: return .eq
        case .gainBoost, .compressor, .limiter: return .levels
        case .chorus, .tremolo: return .modulation
        case .roomReverb, .hallReverb: return .spaces
        case .pitchUp, .pitchDown: return .specialized
        case .radioVoice, .clearVoice: return .voice
        }
    }

    var addsTail: Bool {
        switch self {
        case .echo, .delay, .roomReverb, .hallReverb, .chorus: return true
        default: return false
        }
    }

    static func kinds(in category: AudioEditorEffectCategory) -> [AudioEditorEffectKind] {
        if category == .all { return allCases }
        return allCases.filter { $0.category == category }
    }
}

struct AudioEditorAppliedEffect: Identifiable, Hashable, Codable {
    var id: UUID
    var kind: AudioEditorEffectKind
    var isEnabled: Bool

    init(id: UUID = UUID(), kind: AudioEditorEffectKind, isEnabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.isEnabled = isEnabled
    }
}

struct AudioEditorClipEffectWindow: Hashable {
    var start: TimeInterval
    var duration: TimeInterval
    var effects: [AudioEditorAppliedEffect]
}

/// Live effect settings read by the playback tap and the export renderer.
final class AudioEditorEffectBox: @unchecked Sendable {
    private let lock = NSLock()
    private var trackEffects: [AudioEditorAppliedEffect] = []
    private var clipWindows: [AudioEditorClipEffectWindow] = []
    private var sampleRate: Double = 44100
    private var processor = AudioEditorEffectProcessor()

    func update(trackEffects: [AudioEditorAppliedEffect], clipWindows: [AudioEditorClipEffectWindow]) {
        lock.lock()
        self.trackEffects = trackEffects
        self.clipWindows = clipWindows
        lock.unlock()
    }

    func prepare(sampleRate: Double) {
        lock.lock()
        self.sampleRate = max(sampleRate, 8000)
        processor.prepare(sampleRate: self.sampleRate)
        lock.unlock()
    }

    var needsProcessing: Bool {
        lock.lock()
        defer { lock.unlock() }
        if trackEffects.contains(where: \.isEnabled) { return true }
        return clipWindows.contains { $0.effects.contains(where: \.isEnabled) }
    }

    var needsTail: Bool {
        lock.lock()
        defer { lock.unlock() }
        let enabled = trackEffects.filter(\.isEnabled).map(\.kind)
            + clipWindows.flatMap { $0.effects.filter(\.isEnabled).map(\.kind) }
        return enabled.contains(where: \.addsTail)
    }

    func process(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>?,
        frames: Int,
        startTime: TimeInterval
    ) {
        lock.lock()
        let track = trackEffects
        let windows = clipWindows
        let rate = sampleRate
        lock.unlock()
        processor.prepare(sampleRate: rate)
        processor.process(
            left: left,
            right: right,
            frames: frames,
            startTime: startTime,
            sampleRate: rate,
            trackEffects: track,
            clipWindows: windows
        )
    }

    func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int, startTime: TimeInterval) {
        if channels <= 1 {
            process(left: samples, right: nil, frames: frames, startTime: startTime)
            return
        }
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            left[i] = samples[i * channels]
            right[i] = samples[i * channels + 1]
        }
        left.withUnsafeMutableBufferPointer { leftBuf in
            right.withUnsafeMutableBufferPointer { rightBuf in
                guard let l = leftBuf.baseAddress, let r = rightBuf.baseAddress else { return }
                process(left: l, right: r, frames: frames, startTime: startTime)
            }
        }
        for i in 0..<frames {
            samples[i * channels] = left[i]
            samples[i * channels + 1] = right[i]
            if channels > 2 {
                for channel in 2..<channels {
                    samples[i * channels + channel] = (left[i] + right[i]) * 0.5
                }
            }
        }
    }
}

enum AudioEditorAudioTap {
    static func attach(_ box: AudioEditorEffectBox, to params: AVMutableAudioMixInputParameters) {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(box).toOpaque(),
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { _ in },
            prepare: { tap, _, format in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<AudioEditorEffectBox>.fromOpaque(storage).takeUnretainedValue()
                box.prepare(sampleRate: format.pointee.mSampleRate)
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                var timeRange = CMTimeRange.zero
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    &timeRange,
                    numberFramesOut
                )
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let box = Unmanaged<AudioEditorEffectBox>.fromOpaque(storage).takeUnretainedValue()
                guard box.needsProcessing else { return }
                let startTime = timeRange.start.seconds.isFinite ? timeRange.start.seconds : 0
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let frames = Int(numberFramesOut.pointee > 0 ? numberFramesOut.pointee : numberFrames)
                guard frames > 0, let first = buffers.first, let data = first.mData else { return }
                if buffers.count == 1, first.mNumberChannels > 1 {
                    box.processInterleaved(
                        data.assumingMemoryBound(to: Float.self),
                        frames: frames,
                        channels: Int(first.mNumberChannels),
                        startTime: startTime
                    )
                    return
                }
                let left = data.assumingMemoryBound(to: Float.self)
                var right: UnsafeMutablePointer<Float>?
                if buffers.count > 1, let second = buffers[1].mData {
                    right = second.assumingMemoryBound(to: Float.self)
                }
                box.process(left: left, right: right, frames: frames, startTime: startTime)
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tap
        )
        if status == noErr, let tap {
            params.audioTapProcessor = tap
        }
    }
}

/// Sample processor for the Audio editor. Uses the Mac’s float PCM path from AVFoundation.
final class AudioEditorEffectProcessor {
    private var sampleRate: Double = 44100
    private var echoLeft: [Float] = []
    private var echoRight: [Float] = []
    private var echoIndex = 0
    private var delayLeft: [Float] = []
    private var delayRight: [Float] = []
    private var delayIndex = 0
    private var chorusLeft: [Float] = []
    private var chorusRight: [Float] = []
    private var chorusIndex = 0
    private var chorusPhase: Float = 0
    private var tremoloPhase: Float = 0
    private var pitchLeft: [Float] = []
    private var pitchRight: [Float] = []
    private var pitchIndex = 0
    private var pitchPhase: Float = 0
    private var lowLeft: Float = 0
    private var lowRight: Float = 0
    private var highLeft: Float = 0
    private var highRight: Float = 0
    private var voiceLowLeft: Float = 0
    private var voiceLowRight: Float = 0
    private var combLeft: [[Float]] = []
    private var combRight: [[Float]] = []
    private var combIndex: [Int] = []
    private var allpassLeft: [[Float]] = []
    private var allpassRight: [[Float]] = []
    private var allpassIndex: [Int] = []
    private var compressorEnv: Float = 0

    func prepare(sampleRate: Double) {
        let rate = max(sampleRate, 8000)
        if abs(self.sampleRate - rate) < 0.5, !echoLeft.isEmpty { return }
        self.sampleRate = rate
        echoLeft = [Float](repeating: 0, count: max(Int(rate * 0.32), 1))
        echoRight = echoLeft
        echoIndex = 0
        delayLeft = [Float](repeating: 0, count: max(Int(rate * 0.42), 1))
        delayRight = delayLeft
        delayIndex = 0
        chorusLeft = [Float](repeating: 0, count: max(Int(rate * 0.05), 8))
        chorusRight = chorusLeft
        chorusIndex = 0
        pitchLeft = [Float](repeating: 0, count: max(Int(rate * 0.04), 16))
        pitchRight = pitchLeft
        pitchIndex = 0
        let combTimes = [0.0297, 0.0371, 0.0411, 0.0437]
        combLeft = combTimes.map { [Float](repeating: 0, count: max(Int(rate * $0), 2)) }
        combRight = combLeft
        combIndex = Array(repeating: 0, count: combTimes.count)
        let allpassTimes = [0.005, 0.0017]
        allpassLeft = allpassTimes.map { [Float](repeating: 0, count: max(Int(rate * $0), 2)) }
        allpassRight = allpassLeft
        allpassIndex = Array(repeating: 0, count: allpassTimes.count)
        lowLeft = 0
        lowRight = 0
        highLeft = 0
        highRight = 0
        voiceLowLeft = 0
        voiceLowRight = 0
        compressorEnv = 0
        chorusPhase = 0
        tremoloPhase = 0
        pitchPhase = 0
    }

    func process(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>?,
        frames: Int,
        startTime: TimeInterval,
        sampleRate: Double,
        trackEffects: [AudioEditorAppliedEffect],
        clipWindows: [AudioEditorClipEffectWindow]
    ) {
        prepare(sampleRate: sampleRate)
        let rate = Float(self.sampleRate)
        for i in 0..<frames {
            let time = startTime + Double(i) / self.sampleRate
            var kinds = trackEffects.filter(\.isEnabled).map(\.kind)
            for window in clipWindows {
                if time >= window.start - 0.0005, time < window.start + window.duration + 0.0005 {
                    kinds.append(contentsOf: window.effects.filter(\.isEnabled).map(\.kind))
                }
            }
            var l = left[i]
            var r = right?[i] ?? l
            if !kinds.isEmpty {
                (l, r) = apply(kinds: kinds, left: l, right: r, rate: rate)
            } else {
                // Keep delay lines moving so turning an effect back on stays continuous.
                advanceIdle()
            }
            left[i] = l
            if let right {
                right[i] = r
            }
        }
    }

    private func apply(kinds: [AudioEditorEffectKind], left: Float, right: Float, rate: Float) -> (Float, Float) {
        var l = left
        var r = right
        for kind in kinds {
            switch kind {
            case .distortion:
                l = tanh(l * 4.2)
                r = tanh(r * 4.2)
            case .overdrive:
                l = tanh(l * 2.4) * 0.92
                r = tanh(r * 2.4) * 0.92
            case .bitcrush:
                let steps: Float = 12
                l = (l * steps).rounded() / steps
                r = (r * steps).rounded() / steps
            case .echo:
                let delayedL = echoLeft[echoIndex]
                let delayedR = echoRight[echoIndex]
                echoLeft[echoIndex] = l + delayedL * 0.42
                echoRight[echoIndex] = r + delayedR * 0.42
                l += delayedL * 0.55
                r += delayedR * 0.55
                echoIndex = (echoIndex + 1) % echoLeft.count
            case .delay:
                let delayedL = delayLeft[delayIndex]
                let delayedR = delayRight[delayIndex]
                delayLeft[delayIndex] = l + delayedL * 0.28
                delayRight[delayIndex] = r + delayedR * 0.28
                l = l * 0.72 + delayedL * 0.62
                r = r * 0.72 + delayedR * 0.62
                delayIndex = (delayIndex + 1) % delayLeft.count
            case .bassBoost:
                lowLeft += 0.04 * (l - lowLeft)
                lowRight += 0.04 * (r - lowRight)
                l = l + lowLeft * 0.85
                r = r + lowRight * 0.85
            case .treble:
                lowLeft += 0.08 * (l - lowLeft)
                lowRight += 0.08 * (r - lowRight)
                l = l + (l - lowLeft) * 0.9
                r = r + (r - lowRight) * 0.9
            case .telephoneEQ:
                voiceLowLeft += 0.03 * (l - voiceLowLeft)
                voiceLowRight += 0.03 * (r - voiceLowRight)
                highLeft += 0.22 * (l - highLeft)
                highRight += 0.22 * (r - highRight)
                l = (highLeft - voiceLowLeft) * 1.35
                r = (highRight - voiceLowRight) * 1.35
            case .gainBoost:
                l *= 1.7
                r *= 1.7
            case .compressor:
                let peak = max(abs(l), abs(r))
                compressorEnv += 0.08 * (peak - compressorEnv)
                let gain: Float = compressorEnv > 0.18 ? 0.18 / max(compressorEnv, 0.0001) * 1.15 : 1.15
                l *= gain
                r *= gain
            case .limiter:
                l = max(-0.95, min(0.95, l * 1.25))
                r = max(-0.95, min(0.95, r * 1.25))
            case .chorus:
                chorusPhase += 0.7 / rate
                if chorusPhase > 1 { chorusPhase -= 1 }
                let mod = 0.012 + 0.008 * sin(chorusPhase * 2 * Float.pi)
                let delaySamples = max(1, min(chorusLeft.count - 1, Int(mod * rate)))
                let read = (chorusIndex - delaySamples + chorusLeft.count) % chorusLeft.count
                let wetL = chorusLeft[read]
                let wetR = chorusRight[read]
                chorusLeft[chorusIndex] = l
                chorusRight[chorusIndex] = r
                chorusIndex = (chorusIndex + 1) % chorusLeft.count
                l = l * 0.7 + wetL * 0.55
                r = r * 0.7 + wetR * 0.55
            case .tremolo:
                tremoloPhase += 5.2 / rate
                if tremoloPhase > 1 { tremoloPhase -= 1 }
                let amp = 0.55 + 0.45 * (0.5 + 0.5 * sin(tremoloPhase * 2 * Float.pi))
                l *= amp
                r *= amp
            case .roomReverb:
                (l, r) = reverb(left: l, right: r, decay: 0.62, wet: 0.28)
            case .hallReverb:
                (l, r) = reverb(left: l, right: r, decay: 0.78, wet: 0.42)
            case .pitchUp:
                (l, r) = pitchShift(left: l, right: r, ratio: 1.122)
            case .pitchDown:
                (l, r) = pitchShift(left: l, right: r, ratio: 0.89)
            case .radioVoice:
                voiceLowLeft += 0.035 * (l - voiceLowLeft)
                voiceLowRight += 0.035 * (r - voiceLowRight)
                highLeft += 0.28 * (l - highLeft)
                highRight += 0.28 * (r - highRight)
                l = tanh((highLeft - voiceLowLeft) * 1.8)
                r = tanh((highRight - voiceLowRight) * 1.8)
            case .clearVoice:
                voiceLowLeft += 0.02 * (l - voiceLowLeft)
                voiceLowRight += 0.02 * (r - voiceLowRight)
                l = (l - voiceLowLeft) * 1.15 + l * 0.35
                r = (r - voiceLowRight) * 1.15 + r * 0.35
            }
        }
        return (l, r)
    }

    private func reverb(left: Float, right: Float, decay: Float, wet: Float) -> (Float, Float) {
        var accL: Float = 0
        var accR: Float = 0
        for i in combLeft.indices {
            let idx = combIndex[i]
            let delayedL = combLeft[i][idx]
            let delayedR = combRight[i][idx]
            combLeft[i][idx] = left + delayedL * decay
            combRight[i][idx] = right + delayedR * decay
            combIndex[i] = (idx + 1) % combLeft[i].count
            accL += delayedL
            accR += delayedR
        }
        accL *= 0.25
        accR *= 0.25
        for i in allpassLeft.indices {
            let idx = allpassIndex[i]
            let bufL = allpassLeft[i][idx]
            let bufR = allpassRight[i][idx]
            let outL = -accL + bufL
            let outR = -accR + bufR
            allpassLeft[i][idx] = accL + bufL * 0.5
            allpassRight[i][idx] = accR + bufR * 0.5
            allpassIndex[i] = (idx + 1) % allpassLeft[i].count
            accL = outL
            accR = outR
        }
        return (left * (1 - wet) + accL * wet, right * (1 - wet) + accR * wet)
    }

    private func pitchShift(left: Float, right: Float, ratio: Float) -> (Float, Float) {
        pitchLeft[pitchIndex] = left
        pitchRight[pitchIndex] = right
        pitchPhase += (ratio - 1)
        let size = Float(pitchLeft.count)
        while pitchPhase >= size { pitchPhase -= size }
        while pitchPhase < 0 { pitchPhase += size }
        let read = (Float(pitchIndex) - pitchPhase + size).truncatingRemainder(dividingBy: size)
        let i0 = Int(read) % pitchLeft.count
        let i1 = (i0 + 1) % pitchLeft.count
        let frac = read - Float(i0)
        let l = pitchLeft[i0] * (1 - frac) + pitchLeft[i1] * frac
        let r = pitchRight[i0] * (1 - frac) + pitchRight[i1] * frac
        pitchIndex = (pitchIndex + 1) % pitchLeft.count
        return (l, r)
    }

    private func advanceIdle() {
        echoIndex = (echoIndex + 1) % max(echoLeft.count, 1)
        delayIndex = (delayIndex + 1) % max(delayLeft.count, 1)
        chorusIndex = (chorusIndex + 1) % max(chorusLeft.count, 1)
        pitchIndex = (pitchIndex + 1) % max(pitchLeft.count, 1)
        for i in combIndex.indices {
            combIndex[i] = (combIndex[i] + 1) % max(combLeft[i].count, 1)
        }
        for i in allpassIndex.indices {
            allpassIndex[i] = (allpassIndex[i] + 1) % max(allpassLeft[i].count, 1)
        }
    }
}

enum AudioEditorEffectExport {
    static func writeMix(
        lanes: [(urlTrackID: CMPersistentTrackID, box: AudioEditorEffectBox, volumeAt: (TimeInterval) -> Float)],
        asset: AVAsset,
        duration: TimeInterval,
        to url: URL
    ) async throws {
        let sampleRate = 44100.0
        let channels = 2
        var readers: [(AVAssetReader, AVAssetReaderTrackOutput, AudioEditorEffectBox, (TimeInterval) -> Float)] = []
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        for lane in lanes {
            guard let track = tracks.first(where: { $0.trackID == lane.urlTrackID }) else { continue }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ]
            )
            output.alwaysCopiesSampleData = true
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? NSError(domain: "DagoDesk.AudioEditor", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not read audio for export"])
            }
            lane.box.prepare(sampleRate: sampleRate)
            readers.append((reader, output, lane.box, lane.volumeAt))
        }
        guard !readers.isEmpty else {
            throw NSError(domain: "DagoDesk.AudioEditor", code: 3, userInfo: [NSLocalizedDescriptionKey: "No audible tracks to export."])
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 160_000,
            ]
        )
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw NSError(domain: "DagoDesk.AudioEditor", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not create the export writer"])
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "DagoDesk.AudioEditor", code: 5, userInfo: [NSLocalizedDescriptionKey: "Export writer failed to start"])
        }
        writer.startSession(atSourceTime: .zero)

        let totalFrames = max(Int((duration * sampleRate).rounded(.up)), 1)
        var frameCursor = 0
        var lanePCM = Array(repeating: [Float](), count: readers.count)
        var laneOffset = Array(repeating: 0, count: readers.count)
        var laneFinished = Array(repeating: false, count: readers.count)
        var laneTime = Array(repeating: 0.0, count: readers.count)

        func pull(_ index: Int) {
            guard !laneFinished[index] else { return }
            if laneOffset[index] < lanePCM[index].count { return }
            guard let sample = readers[index].1.copyNextSampleBuffer() else {
                laneFinished[index] = true
                lanePCM[index] = []
                laneOffset[index] = 0
                return
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if pts.isFinite { laneTime[index] = pts }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
            let length = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            let frames = data.count / channels
            if frames > 0 {
                data.withUnsafeMutableBufferPointer { buf in
                    if let base = buf.baseAddress {
                        readers[index].2.processInterleaved(base, frames: frames, channels: channels, startTime: laneTime[index])
                    }
                }
            }
            lanePCM[index] = data
            laneOffset[index] = 0
        }

        while frameCursor < totalFrames {
            if input.isReadyForMoreMediaData == false {
                try await Task.sleep(nanoseconds: 4_000_000)
                continue
            }
            let chunk = min(1024, totalFrames - frameCursor)
            var mixed = [Float](repeating: 0, count: chunk * channels)
            for laneIndex in readers.indices {
                var filled = 0
                while filled < chunk {
                    pull(laneIndex)
                    if laneFinished[laneIndex], laneOffset[laneIndex] >= lanePCM[laneIndex].count {
                        break
                    }
                    let availableFrames = (lanePCM[laneIndex].count - laneOffset[laneIndex]) / channels
                    if availableFrames <= 0 { break }
                    let take = min(chunk - filled, availableFrames)
                    let startTime = Double(frameCursor + filled) / sampleRate
                    for f in 0..<take {
                        let t = startTime + Double(f) / sampleRate
                        let volume = readers[laneIndex].3(t)
                        let src = laneOffset[laneIndex] + f * channels
                        let dst = (filled + f) * channels
                        mixed[dst] += lanePCM[laneIndex][src] * volume
                        mixed[dst + 1] += lanePCM[laneIndex][src + 1] * volume
                    }
                    laneOffset[laneIndex] += take * channels
                    filled += take
                }
            }
            for i in mixed.indices {
                mixed[i] = max(-1, min(1, mixed[i]))
            }
            let pts = CMTime(seconds: Double(frameCursor) / sampleRate, preferredTimescale: 44100)
            guard let buffer = makePCMBuffer(samples: mixed, frames: chunk, channels: channels, sampleRate: sampleRate, time: pts) else {
                throw NSError(domain: "DagoDesk.AudioEditor", code: 6, userInfo: [NSLocalizedDescriptionKey: "Could not build export audio"])
            }
            if !input.append(buffer) {
                throw writer.error ?? NSError(domain: "DagoDesk.AudioEditor", code: 7, userInfo: [NSLocalizedDescriptionKey: "Export writer rejected audio"])
            }
            frameCursor += chunk
        }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "DagoDesk.AudioEditor", code: 8, userInfo: [NSLocalizedDescriptionKey: "Export failed"])
        }
        for reader in readers {
            reader.0.cancelReading()
        }
    }

    private static func makePCMBuffer(
        samples: [Float],
        frames: Int,
        channels: Int,
        sampleRate: Double,
        time: CMTime
    ) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        ) == noErr, let format else { return nil }

        let dataLength = frames * channels * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataLength,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataLength,
            flags: 0,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }
        samples.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: dataLength)
            }
        }
        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: time,
            decodeTimeStamp: .invalid
        )
        var sampleSize = channels * MemoryLayout<Float>.size
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleCount: frames,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }
        return sampleBuffer
    }
}
