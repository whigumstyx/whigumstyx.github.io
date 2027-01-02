import AppKit
import SwiftUI

/// Mail sidebar wordmark: the bundled waving Italian flag shows through the DagoMail letters.
struct WordmarkFlagView: View {
    let font: Font

    var body: some View {
        wordmarkLetters
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.35)
            .hidden()
            .overlay {
                AnimatedItalianFlagFill()
            }
            .clipped()
            .mask {
                wordmarkLetters
                    .font(font)
                    .lineLimit(1)
                    .minimumScaleFactor(0.35)
                    .foregroundStyle(.white)
            }
    }

    private var wordmarkLetters: some View {
        HStack(spacing: 0) {
            Text("Dag")
            Text("o")
            Text("Mail")
        }
    }
}

/// Plays every frame of `italian-flag-wave.gif`, scaled so the cloth covers the wordmark.
private struct AnimatedItalianFlagFill: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
            if let image = ItalianFlagWave.image(at: context.date) {
                GeometryReader { geo in
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(ItalianFlagWave.clothCoverScale, anchor: .center)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                Color.clear
            }
        }
    }
}

/// Decodes the waving-flag GIF once and composites each frame for playback.
private enum ItalianFlagWave {
    /// Extra scale so the waving cloth, not the GIF’s navy margin, covers the letters.
    static let clothCoverScale: CGFloat = 1.22

    struct Frame {
        let image: NSImage
        let duration: TimeInterval
    }

    static let frames: [Frame] = loadFrames()

    static func image(at date: Date) -> NSImage? {
        guard !frames.isEmpty else { return nil }
        let total = frames.reduce(0.0) { $0 + $1.duration }
        guard total > 0 else { return frames[0].image }
        var remainder = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: total)
        if remainder < 0 { remainder += total }
        for frame in frames {
            if remainder < frame.duration {
                return frame.image
            }
            remainder -= frame.duration
        }
        return frames.last?.image
    }

    private static func loadFrames() -> [Frame] {
        guard let url = Bundle.main.url(forResource: "italian-flag-wave", withExtension: "gif"),
              let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else {
            return []
        }

        let count = (rep.value(forProperty: .frameCount) as? Int) ?? 1
        if count <= 1 {
            guard let image = NSImage(data: data) else { return [] }
            return [Frame(image: image, duration: 0.05)]
        }

        var frames: [Frame] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            rep.setProperty(.currentFrame, withValue: index)
            let duration = (rep.value(forProperty: .currentFrameDuration) as? TimeInterval) ?? 0.05
            guard let cgImage = rep.cgImage else { continue }
            let size = NSSize(width: cgImage.width, height: cgImage.height)
            let image = NSImage(cgImage: cgImage, size: size)
            frames.append(Frame(image: image, duration: max(duration, 0.02)))
        }
        return frames
    }
}
