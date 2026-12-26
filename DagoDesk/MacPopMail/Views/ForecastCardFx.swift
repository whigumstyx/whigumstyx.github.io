import SwiftUI

/// Soft spinning/glowing sun for clear / mainly clear days (weather-page sunny slot).
struct ForecastSunnyIcon: View {
    var size: CGFloat
    var accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 20.0, paused: reduceMotion)) { context in
            SunnyGlyph(size: size, accent: accent, reduceMotion: reduceMotion, t: context.date.timeIntervalSinceReferenceDate)
        }
        .accessibilityHidden(true)
    }
}

private struct SunnyGlyph: View {
    let size: CGFloat
    let accent: Color
    let reduceMotion: Bool
    let t: TimeInterval

    var body: some View {
        let spin = reduceMotion ? 0.0 : t.truncatingRemainder(dividingBy: 18) / 18 * .pi * 2
        let pulse = reduceMotion ? 0.55 : 0.45 + 0.2 * (0.5 + 0.5 * sin(t * 1.4))
        return ZStack {
            Circle()
                .fill(accent.opacity(0.22 * pulse))
                .blur(radius: size * 0.35)
                .frame(width: size * 1.6, height: size * 1.6)
            Image(systemName: "sun.max.fill")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(accent)
                .rotationEffect(.radians(spin))
        }
        .frame(width: size * 1.2, height: size * 1.2)
    }
}

/// Rain / snow particles drawn with `Canvas` so SwiftUI type-checking stays cheap.
struct ForecastBoxPrecipFx: View {
    var chance: Int
    var amountInches: Double
    var snow: Bool
    var windMph: Double
    var compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var intensity: Double {
        let t = min(1, max(0, Double(chance) / 80))
        return min(1, max(0.35, 0.35 + 0.65 * t + min(amountInches, 0.5) * 0.4))
    }

    private var slantDegrees: Double {
        guard !snow else { return 0 }
        return min(18, max(-18, 0.3 * (5 + min(windMph, 30) * 0.45)))
    }

    private var particleCount: Int {
        let far = compact ? 3 : 5
        let near = compact ? 2 : 3
        let extra = Int((intensity * (compact ? 4 : 8)).rounded()) + (snow ? (compact ? 3 : 5) : 0)
        return far + near + extra
    }

    private var splashCount: Int {
        guard !snow else { return 0 }
        return compact ? 1 : 2 + Int((intensity * 2).rounded())
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 24.0, paused: reduceMotion)) { context in
            Canvas { canvas, size in
                drawPrecip(
                    into: canvas,
                    size: size,
                    now: context.date.timeIntervalSinceReferenceDate
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawPrecip(into canvas: GraphicsContext, size: CGSize, now: TimeInterval) {
        var ctx = canvas
        let far = compact ? 3 : 5
        let drawW = size.width * 1.4
        let drawH = size.height * 1.2
        let origin = CGPoint(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2)

        if slantDegrees != 0 {
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: .degrees(slantDegrees))
            ctx.translateBy(x: -size.width / 2, y: -size.height / 2)
        }

        for i in 0..<particleCount {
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
            let phase = particlePhase(id: i, now: now, delay: delay, duration: duration)
            let left = 4 + CGFloat(r1) * 92
            let x = origin.x + drawW * left / 100
            let baseOpacity = (snow ? (layer == 0 ? 0.75 : 1.0) : (layer == 0 ? 0.6 : 0.95)) * (0.7 + 0.3 * intensity)

            if snow {
                drawSnowflake(
                    into: &ctx,
                    id: i,
                    x: x,
                    originY: origin.y,
                    height: drawH,
                    phase: phase,
                    now: now,
                    r2: r2,
                    r3: r3,
                    r4: r4,
                    r5: r5,
                    layer: layer,
                    opacity: baseOpacity
                )
            } else {
                drawRaindrop(
                    into: &ctx,
                    x: x,
                    originY: origin.y,
                    height: drawH,
                    phase: phase,
                    layer: layer,
                    opacity: baseOpacity,
                    lengthScale: compact ? 0.55 : 1
                )
            }
        }

        guard !snow else { return }
        for i in 0..<splashCount {
            drawSplash(into: &ctx, index: i, width: drawW, height: drawH, origin: origin, now: now)
        }
    }

    private func particlePhase(id: Int, now: TimeInterval, delay: Double, duration: Double) -> Double {
        if reduceMotion {
            let slots: [Double] = [0.12, 0.36, 0.58, 0.80]
            return slots[id % slots.count]
        }
        let cycle = max(0.05, duration)
        var raw = (now + delay).truncatingRemainder(dividingBy: cycle) / cycle
        if raw < 0 { raw += 1 }
        return raw
    }

    private func drawSnowflake(
        into ctx: inout GraphicsContext,
        id: Int,
        x: CGFloat,
        originY: CGFloat,
        height: CGFloat,
        phase: Double,
        now: TimeInterval,
        r2: Double,
        r3: Double,
        r4: Double,
        r5: Double,
        layer: Int,
        opacity: Double
    ) {
        let driftX = reduceMotion ? 0 : CGFloat(sin(phase * .pi * 2) * 5)
        let y = originY - 12 + CGFloat(phase) * (height + 40)
        let size = ((layer == 0 ? 10.0 : 12.5) + r2 * 3.5) * 0.75 * (compact ? 0.72 : 1) * 0.85
        let flipDur = 2.5 + r4 * 3.5
        let spinDur = 6 + Double((id * 37 + 11) % 100) / 100 * 8
        let flipT = ((now / flipDur) + r5).truncatingRemainder(dividingBy: 1)
        let flipAngle = (r4 < 0.5 ? 1.0 : -1.0) * flipT * .pi * 2
        let scaleX = reduceMotion ? 1.0 : max(0.32, abs(cos(flipAngle))) * (cos(flipAngle) < 0 ? -1 : 1)
        let spinT = (now / spinDur).truncatingRemainder(dividingBy: 1)
        let spin = reduceMotion
            ? r3 * .pi * 2
            : (r2 < 0.5 ? 1.0 : -1.0) * spinT * .pi * 2 + r3 * .pi * 2

        var local = ctx
        local.translateBy(x: x + driftX, y: y)
        local.rotate(by: .radians(spin))
        local.scaleBy(x: scaleX, y: 1)

        let color = ForecastPalette.cyanSoft.opacity(reduceMotion ? opacity * 0.7 : opacity)
        let arm = CGFloat(size)
        var path = Path()
        path.move(to: CGPoint(x: -arm, y: 0))
        path.addLine(to: CGPoint(x: arm, y: 0))
        path.move(to: CGPoint(x: 0, y: -arm))
        path.addLine(to: CGPoint(x: 0, y: arm))
        path.move(to: CGPoint(x: -arm * 0.7, y: -arm * 0.7))
        path.addLine(to: CGPoint(x: arm * 0.7, y: arm * 0.7))
        path.move(to: CGPoint(x: -arm * 0.7, y: arm * 0.7))
        path.addLine(to: CGPoint(x: arm * 0.7, y: -arm * 0.7))
        local.stroke(path, with: .color(color), lineWidth: 1.1)
    }

    private func drawRaindrop(
        into ctx: inout GraphicsContext,
        x: CGFloat,
        originY: CGFloat,
        height: CGFloat,
        phase: Double,
        layer: Int,
        opacity: Double,
        lengthScale: CGFloat
    ) {
        let y = originY - 30 + CGFloat(phase) * (height + 50)
        let length: CGFloat = (layer == 0 ? 14 : 26) * lengthScale
        let width: CGFloat = layer == 0 ? 1.4 : 2
        let alpha = reduceMotion ? opacity * 0.6 : opacity
        let rect = CGRect(x: x - width / 2, y: y - length / 2, width: width, height: length)
        ctx.fill(
            Path(roundedRect: rect, cornerRadius: width),
            with: .linearGradient(
                Gradient(colors: [
                    ForecastPalette.cyan.opacity(0),
                    ForecastPalette.cyan.opacity(0.55 * alpha),
                    Color(red: 0.84, green: 1, blue: 1).opacity(alpha),
                ]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            )
        )
    }

    private func drawSplash(
        into ctx: inout GraphicsContext,
        index i: Int,
        width: CGFloat,
        height: CGFloat,
        origin: CGPoint,
        now: TimeInterval
    ) {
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
        let rect = CGRect(
            x: origin.x + width * left / 100 - w / 2,
            y: origin.y + height - 4 - h / 2,
            width: w,
            height: h
        )
        ctx.stroke(
            Path(ellipseIn: rect),
            with: .color(ForecastPalette.cyanSoft.opacity(opacity)),
            lineWidth: 1
        )
    }
}
