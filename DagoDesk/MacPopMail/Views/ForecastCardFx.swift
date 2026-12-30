import AppKit
import QuartzCore
import SwiftUI

/// Soft spinning/glowing sun for clear / mainly clear days (weather-page sunny slot).
struct ForecastSunnyIcon: View {
    var size: CGFloat
    var accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        ForecastSunnyHost(size: size, accent: accent, reduceMotion: reduceMotion, paused: reduceMotion || !enabled)
            .frame(width: size * 1.2, height: size * 1.2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ForecastSunnyHost: NSViewRepresentable {
    let size: CGFloat
    let accent: Color
    let reduceMotion: Bool
    let paused: Bool

    func makeNSView(context: Context) -> ForecastSunnyView {
        let view = ForecastSunnyView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ForecastSunnyView, context: Context) {
        view.configure(size: size, accent: accent, reduceMotion: reduceMotion)
        view.paused = paused
    }
}

private final class ForecastSunnyView: AmbientEffectView {
    private let glow = CALayer()
    private let sun = CALayer()
    private var size: CGFloat = 0
    private var accent: Color?
    private var reduceMotion = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        stage.addSublayer(glow)
        stage.addSublayer(sun)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(size: CGFloat, accent: Color, reduceMotion: Bool) {
        guard size != self.size || accent != self.accent || reduceMotion != self.reduceMotion else { return }
        self.size = size
        self.accent = accent
        self.reduceMotion = reduceMotion
        let color = AmbientSprite.color(accent)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let radius = size * 0.8
        let blur = size * 0.35
        let outer = radius + 2 * blur
        glow.bounds = CGRect(x: 0, y: 0, width: outer * 2, height: outer * 2)
        glow.contents = AmbientSprite.glow(radius: radius, blur: blur, color: color)
        if let image = Self.sunImage(size: size, color: color) {
            sun.bounds = CGRect(origin: .zero, size: image.size)
            sun.contents = image.image
        }
        render(at: Date.timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    private static func sunImage(size: CGFloat, color: CGColor) -> (image: CGImage, size: CGSize)? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let side = max(symbol.size.width, symbol.size.height)
        let box = CGSize(width: side, height: side)
        let image = AmbientSprite.image(size: box) { context in
            let rect = CGRect(
                x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2,
                width: symbol.size.width, height: symbol.size.height
            )
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            symbol.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            context.setBlendMode(.sourceIn)
            context.setFillColor(color)
            context.fill(CGRect(origin: .zero, size: box))
        }
        return image.map { ($0, box) }
    }

    override func render(at t: TimeInterval) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let spin = reduceMotion ? 0.0 : t.truncatingRemainder(dividingBy: 18) / 18 * .pi * 2
        let pulse = reduceMotion ? 0.55 : 0.45 + 0.2 * (0.5 + 0.5 * sin(t * 1.4))
        glow.position = center
        glow.opacity = Float(0.22 * pulse)
        sun.position = center
        sun.transform = CATransform3DMakeRotation(-spin, 0, 0, 1)
    }
}

/// Rain / snow particles drawn with Core Animation layers.
struct ForecastBoxPrecipFx: View {
    var chance: Int
    var amountInches: Double
    var snow: Bool
    var windMph: Double
    var compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        ForecastPrecipHost(
            settings: ForecastPrecipSettings(
                chance: chance, amountInches: amountInches, snow: snow,
                windMph: windMph, compact: compact, reduceMotion: reduceMotion
            ),
            paused: reduceMotion || !enabled
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ForecastPrecipSettings: Equatable {
    var chance: Int
    var amountInches: Double
    var snow: Bool
    var windMph: Double
    var compact: Bool
    var reduceMotion: Bool

    var intensity: Double {
        let t = min(1, max(0, Double(chance) / 80))
        return min(1, max(0.35, 0.35 + 0.65 * t + min(amountInches, 0.5) * 0.4))
    }

    var slantDegrees: Double {
        guard !snow else { return 0 }
        return min(18, max(-18, 0.3 * (5 + min(windMph, 30) * 0.45)))
    }

    var particleCount: Int {
        let far = compact ? 3 : 5
        let near = compact ? 2 : 3
        let extra = Int((intensity * (compact ? 4 : 8)).rounded()) + (snow ? (compact ? 3 : 5) : 0)
        return far + near + extra
    }

    var splashCount: Int {
        guard !snow else { return 0 }
        return compact ? 1 : 2 + Int((intensity * 2).rounded())
    }
}

private struct ForecastPrecipHost: NSViewRepresentable {
    let settings: ForecastPrecipSettings
    let paused: Bool

    func makeNSView(context: Context) -> ForecastPrecipView {
        let view = ForecastPrecipView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: ForecastPrecipView, context: Context) {
        view.configure(settings)
        view.paused = paused
    }
}

private final class ForecastPrecipView: AmbientEffectView {
    private var settings: ForecastPrecipSettings?
    private var particles: [CALayer] = []
    private var splashes: [CAShapeLayer] = []

    private static let cyan = AmbientSprite.color(ForecastPalette.cyan)
    private static let cyanSoft = AmbientSprite.color(ForecastPalette.cyanSoft)

    func configure(_ next: ForecastPrecipSettings) {
        guard next != settings else { return }
        settings = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.sublayers = nil
        let far = next.compact ? 3 : 5
        particles = (0..<next.particleCount).map { i in
            let layer = i < far ? 0 : 1
            let opacity = (next.snow ? (layer == 0 ? 0.75 : 1.0) : (layer == 0 ? 0.6 : 0.95)) * (0.7 + 0.3 * next.intensity)
            let particle = next.snow
                ? snowflake(id: i, layer: layer, opacity: next.reduceMotion ? opacity * 0.7 : opacity, compact: next.compact)
                : raindrop(layer: layer, opacity: next.reduceMotion ? opacity * 0.6 : opacity, lengthScale: next.compact ? 0.55 : 1)
            stage.addSublayer(particle)
            return particle
        }
        splashes = (0..<next.splashCount).map { _ in
            let splash = CAShapeLayer()
            splash.fillColor = nil
            splash.strokeColor = Self.cyanSoft
            splash.lineWidth = 1
            stage.addSublayer(splash)
            return splash
        }
        sizeChanged(bounds.size)
        render(at: Date.timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    override func sizeChanged(_ size: CGSize) {
        let slant = settings?.slantDegrees ?? 0
        stage.transform = CATransform3DIdentity
        stage.bounds = CGRect(origin: .zero, size: size)
        stage.position = CGPoint(x: size.width / 2, y: size.height / 2)
        stage.transform = CATransform3DMakeRotation(-slant * .pi / 180, 0, 0, 1)
    }

    private func snowflake(id: Int, layer: Int, opacity: Double, compact: Bool) -> CALayer {
        let r2 = Double((id * 53 + 7) % 100) / 100
        let size = ((layer == 0 ? 10.0 : 12.5) + r2 * 3.5) * 0.75 * (compact ? 0.72 : 1) * 0.85
        let arm = CGFloat(size)
        let half = arm + 1
        let box = CGSize(width: half * 2, height: half * 2)
        let sprite = CALayer()
        sprite.bounds = CGRect(origin: .zero, size: box)
        sprite.contents = AmbientSprite.image(size: box) { context in
            context.translateBy(x: half, y: half)
            context.setStrokeColor(Self.cyanSoft)
            context.setLineWidth(1.1)
            let d = arm * 0.7
            context.strokeLineSegments(between: [
                CGPoint(x: -arm, y: 0), CGPoint(x: arm, y: 0),
                CGPoint(x: 0, y: -arm), CGPoint(x: 0, y: arm),
                CGPoint(x: -d, y: -d), CGPoint(x: d, y: d),
                CGPoint(x: -d, y: d), CGPoint(x: d, y: -d)
            ])
        }
        sprite.opacity = Float(opacity)
        return sprite
    }

    private func raindrop(layer: Int, opacity: Double, lengthScale: CGFloat) -> CALayer {
        let length: CGFloat = (layer == 0 ? 14 : 26) * lengthScale
        let width: CGFloat = layer == 0 ? 1.4 : 2
        let drop = CAGradientLayer()
        drop.bounds = CGRect(x: 0, y: 0, width: width, height: length)
        drop.cornerRadius = width / 2
        drop.masksToBounds = true
        drop.startPoint = CGPoint(x: 0.5, y: 1)
        drop.endPoint = CGPoint(x: 0.5, y: 0)
        drop.colors = [
            Self.cyan.copy(alpha: 0) ?? Self.cyan,
            Self.cyan.copy(alpha: 0.55 * opacity) ?? Self.cyan,
            AmbientSprite.color(0.84, 1, 1, opacity)
        ]
        return drop
    }

    override func render(at now: TimeInterval) {
        guard let settings else { return }
        let size = bounds.size
        let reduceMotion = settings.reduceMotion
        let snow = settings.snow
        let far = settings.compact ? 3 : 5
        let drawW = size.width * 1.4
        let drawH = size.height * 1.2
        let origin = CGPoint(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2)

        for (i, particle) in particles.enumerated() {
            let layer = i < far ? 0 : 1
            let r1 = Double((i * 37 + 11) % 100) / 100
            let r2 = Double((i * 53 + 7) % 100) / 100
            let r3 = Double((i * 71 + 29) % 100) / 100
            let r4 = Double((i * 43 + 19) % 100) / 100
            let r5 = Double((i * 61 + 37) % 100) / 100
            let duration: Double = snow
                ? (layer == 0 ? 5.2 : 3.8) + r1 * 1.2
                : (layer == 0 ? 1.5 : 0.95) + r2 * 0.35
            let delay = -r2 * 3
            let phase = particlePhase(id: i, now: now, delay: delay, duration: duration, reduceMotion: reduceMotion)
            let left = 4 + CGFloat(r1) * 92
            let x = origin.x + drawW * left / 100

            if snow {
                let driftX = reduceMotion ? 0 : CGFloat(sin(phase * .pi * 2) * 5)
                let y = origin.y - 12 + CGFloat(phase) * (drawH + 40)
                let flipDur = 2.5 + r4 * 3.5
                let spinDur = 6 + Double((i * 37 + 11) % 100) / 100 * 8
                let flipT = ((now / flipDur) + r5).truncatingRemainder(dividingBy: 1)
                let flipAngle = (r4 < 0.5 ? 1.0 : -1.0) * flipT * .pi * 2
                let scaleX = reduceMotion ? 1.0 : max(0.32, abs(cos(flipAngle))) * (cos(flipAngle) < 0 ? -1 : 1)
                let spinT = (now / spinDur).truncatingRemainder(dividingBy: 1)
                let spin = reduceMotion
                    ? r3 * .pi * 2
                    : (r2 < 0.5 ? 1.0 : -1.0) * spinT * .pi * 2 + r3 * .pi * 2
                particle.position = place(CGPoint(x: x + driftX, y: y))
                let rotation = CATransform3DMakeRotation(-spin, 0, 0, 1)
                particle.transform = CATransform3DScale(rotation, scaleX, 1, 1)
            } else {
                let y = origin.y - 30 + CGFloat(phase) * (drawH + 50)
                particle.position = place(CGPoint(x: x, y: y))
            }
        }

        for (i, splash) in splashes.enumerated() {
            let delay = -Double((i * 29 + 5) % 100) / 100 * 2.2
            let duration = 1.6 + Double(i % 3) * 0.4
            let left = 12 + CGFloat(Double((i * 41 + 17) % 100) / 100) * 76
            let phase: Double
            if reduceMotion {
                phase = 0.35
            } else {
                let cycle = max(0.05, duration)
                var raw = (now + delay).truncatingRemainder(dividingBy: cycle) / cycle
                if raw < 0 { raw += 1 }
                phase = raw
            }
            let scale = 0.3 + 1.4 * phase
            let opacity: Double
            if reduceMotion {
                opacity = 0.45
            } else if phase < 0.15 {
                opacity = phase / 0.15 * 0.7
            } else {
                opacity = max(0, 0.7 * (1 - (phase - 0.15) / 0.85))
            }
            let w = 12 * scale
            let h = 4 * scale
            splash.position = place(CGPoint(x: origin.x + drawW * left / 100, y: origin.y + drawH - 4))
            splash.path = CGPath(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), transform: nil)
            splash.opacity = Float(opacity)
        }
    }

    private func particlePhase(id: Int, now: TimeInterval, delay: Double, duration: Double, reduceMotion: Bool) -> Double {
        if reduceMotion {
            let slots: [Double] = [0.12, 0.36, 0.58, 0.80]
            return slots[id % slots.count]
        }
        let cycle = max(0.05, duration)
        var raw = (now + delay).truncatingRemainder(dividingBy: cycle) / cycle
        if raw < 0 { raw += 1 }
        return raw
    }
}
