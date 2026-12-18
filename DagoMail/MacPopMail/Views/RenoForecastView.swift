import SwiftUI

/// Compact 7-day strip styled like the Weather canvas ForecastStrip.
struct RenoForecastView: View {
    enum Layout {
        case horizontal
        case vertical
    }

    var layout: Layout = .horizontal

    @ObservedObject private var weather = RenoWeatherService.shared

    private let cardMinWidth: CGFloat = 48
    private let cardGap: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content
        }
        .padding(.horizontal, 8)
        .padding(.vertical, layout == .vertical ? 8 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ForecastPalette.panel)
        .overlay {
            RoundedRectangle(cornerRadius: 0)
                .stroke(ForecastPalette.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .task {
            if weather.days.isEmpty {
                await weather.refresh()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error = weather.lastError, weather.days.isEmpty {
            Text(error)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if layout == .vertical {
            verticalDays
        } else {
            horizontalDays
        }
    }

    private var verticalDays: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: cardGap) {
                ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                    ForecastDayCard(
                        day: day,
                        isToday: index == 0,
                        fillWidth: true,
                        cardMinWidth: cardMinWidth,
                        rangeBounds: weather.rangeBounds
                    )
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var horizontalDays: some View {
        ViewThatFits(in: .horizontal) {
            dayRow
            ScrollView(.horizontal, showsIndicators: false) {
                dayRow
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("SEVEN-DAY")
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(ForecastPalette.cyan)
            Text("Reno, NV")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.ink)
            Spacer(minLength: 0)
            if weather.isLoading {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Button {
                    Task { await weather.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ForecastPalette.cyanSoft)
                }
                .buttonStyle(.plain)
                .help("Refresh forecast")
            }
        }
    }

    private var dayRow: some View {
        HStack(alignment: .top, spacing: cardGap) {
            ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                ForecastDayCard(
                    day: day,
                    isToday: index == 0,
                    fillWidth: false,
                    cardMinWidth: cardMinWidth,
                    rangeBounds: weather.rangeBounds
                )
            }
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Day card

private struct ForecastDayCard: View {
    let day: ForecastDay
    let isToday: Bool
    let fillWidth: Bool
    let cardMinWidth: CGFloat
    let rangeBounds: (low: Double, high: Double)

    private var highColor: Color { ForecastPalette.tempColor(fahrenheit: day.highF) }
    private var lowColor: Color { ForecastPalette.tempColor(fahrenheit: day.lowF) }

    private var rangeLeftPercent: Double {
        let span = max(1, rangeBounds.high - rangeBounds.low)
        return ((day.lowF - rangeBounds.low) / span) * 100
    }

    private var rangeWidthPercent: Double {
        let span = max(1, rangeBounds.high - rangeBounds.low)
        return max(8, ((day.highF - day.lowF) / span) * 100)
    }

    var body: some View {
        cardContent
            .padding(.horizontal, fillWidth ? 8 : 3)
            .padding(.vertical, fillWidth ? 8 : 3)
            .frame(minWidth: fillWidth ? nil : cardMinWidth, idealWidth: fillWidth ? nil : cardMinWidth)
            .frame(maxWidth: fillWidth ? .infinity : nil, alignment: .leading)
            .background { cardBackground }
            .clipped()
            .overlay { cardStroke }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 3) {
            weekdayRow
            conditionRow
            tempRow
            rangeBar
            precipWindRow
        }
    }

    private var weekdayRow: some View {
        HStack(spacing: 2) {
            Text(day.weekdayShort.uppercased())
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(ForecastPalette.cyan)
            Spacer(minLength: 0)
            Text(day.dayMonthLabel)
                .font(.system(size: 7, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .lineLimit(1)
        }
    }

    private var conditionRow: some View {
        HStack(spacing: 8) {
            dayConditionIcon
                .help(day.conditionLabel)
            if fillWidth {
                Text(day.conditionLabel)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(ForecastPalette.ink.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: fillWidth ? .infinity : nil, alignment: .leading)
        .frame(height: fillWidth ? nil : 12)
    }

    private var tempRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(Int(day.highF.rounded()))°")
                .font(.system(size: fillWidth ? 16 : 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(highColor)
            Spacer(minLength: 0)
            Text("\(Int(day.lowF.rounded()))°")
                .font(.system(size: fillWidth ? 12 : 8, design: .monospaced))
                .foregroundStyle(lowColor)
        }
    }

    private var rangeBar: some View {
        GeometryReader { geo in
            let barWidth = max(4, geo.size.width * CGFloat(rangeWidthPercent / 100))
            let barOffset = geo.size.width * CGFloat(rangeLeftPercent / 100)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ForecastPalette.cyan.opacity(0.12))
                    .frame(height: 3)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [lowColor, highColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: barWidth, height: 3)
                    .offset(x: barOffset)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 6)
    }

    private var precipWindRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(ForecastPalette.cyanSoft)
                Text("\(day.precipChance)%")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(ForecastPalette.cyanSoft)
            }
            Spacer(minLength: 0)
            Text("\(Int(day.windMph.rounded()))/\(Int(day.gustMph.rounded())) mph")
                .font(.system(size: 7, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .help("Wind / gusts mph")
        }
    }

    private var cardBackground: some View {
        ZStack {
            Rectangle()
                .fill(isToday ? ForecastPalette.cyan.opacity(0.08) : ForecastPalette.panel.opacity(0.95))
            if day.showsPrecipFx {
                ForecastBoxPrecipFx(
                    chance: day.precipChance,
                    amountInches: day.precipInches,
                    snow: day.isSnowPrecip,
                    windMph: day.windMph,
                    compact: !fillWidth
                )
            }
        }
    }

    private var cardStroke: some View {
        Rectangle()
            .stroke(isToday ? ForecastPalette.cyan : ForecastPalette.line, lineWidth: 0.8)
            .allowsHitTesting(false)
    }

    private var accessibilityText: String {
        "\(day.weekdayShort), \(day.conditionLabel), high \(Int(day.highF.rounded())), low \(Int(day.lowF.rounded())), \(day.precipChance) percent chance of precipitation"
    }

    @ViewBuilder
    private var dayConditionIcon: some View {
        let iconSize: CGFloat = fillWidth ? 14 : 10
        if day.isSunnyClear {
            ForecastSunnyIcon(size: fillWidth ? 16 : 12, accent: isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft)
                .frame(width: fillWidth ? 22 : nil)
        } else {
            Image(systemName: day.symbolName)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft)
                .frame(width: fillWidth ? 22 : nil)
        }
    }
}

// MARK: - Weather-page style card FX

/// Soft spinning/glowing sun for clear / mainly clear days (weather-page sunny slot).
private struct ForecastSunnyIcon: View {
    var size: CGFloat
    var accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 20.0, paused: reduceMotion)) { context in
            sunnyFrame(at: context.date.timeIntervalSinceReferenceDate)
        }
        .accessibilityHidden(true)
    }

    private func sunnyFrame(at t: TimeInterval) -> some View {
        let spin = reduceMotion ? 0 : t.truncatingRemainder(dividingBy: 18) / 18 * .pi * 2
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

/// Rain / snow particles inside a day card — same rules as weather-page `BoxPrecipFx`.
private struct ForecastBoxPrecipFx: View {
    var chance: Int
    var amountInches: Double
    var snow: Bool
    var windMph: Double
    var compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Particle: Identifiable {
        let id: Int
        let left: CGFloat
        let layer: Int
        let delay: Double
        let duration: Double
        let length: CGFloat
        let opacity: Double
        let size: CGFloat
        let rot: Double
        let spinDur: Double
        let spinCw: Bool
        let flipDur: Double
        let flipPhase: Double
        let flipCw: Bool
    }

    private struct Splash: Identifiable {
        let id: Int
        let left: CGFloat
        let delay: Double
        let duration: Double
    }

    private var intensity: Double {
        let t = min(1, max(0, Double(chance) / 80))
        return min(1, max(0.35, 0.35 + 0.65 * t + min(amountInches, 0.5) * 0.4))
    }

    private var slantDegrees: Double {
        guard !snow else { return 0 }
        let eastBias = 0.3
        return min(18, max(-18, eastBias * (5 + min(windMph, 30) * 0.45)))
    }

    private var particles: [Particle] {
        let lite = compact
        let far = lite ? 3 : 5
        let near = lite ? 2 : 3
        let extra = Int((intensity * (lite ? 4 : 8)).rounded()) + (snow ? (lite ? 3 : 5) : 0)
        let total = far + near + extra
        return (0..<total).map { i in
            makeParticle(index: i, farCount: far)
        }
    }

    private func makeParticle(index i: Int, farCount: Int) -> Particle {
        let layer = i < farCount ? 0 : 1
        let r1 = Double((i * 37 + 11) % 100) / 100
        let r2 = Double((i * 53 + 7) % 100) / 100
        let r3 = Double((i * 71 + 29) % 100) / 100
        let r4 = Double((i * 43 + 19) % 100) / 100
        let r5 = Double((i * 61 + 37) % 100) / 100
        let dur: Double = snow
            ? (layer == 0 ? 5.2 : 3.8) + r1 * 1.2
            : (layer == 0 ? 1.5 : 0.95) + r2 * 0.35
        let len: CGFloat = snow
            ? (layer == 0 ? 6 : 8.5)
            : (layer == 0 ? 14 : 26)
        let op = (snow ? (layer == 0 ? 0.75 : 1) : (layer == 0 ? 0.6 : 0.95)) * (0.7 + 0.3 * intensity)
        let size = ((layer == 0 ? 10.0 : 12.5) + r2 * 3.5) * 0.75 * (compact ? 0.72 : 1)
        return Particle(
            id: i,
            left: 4 + CGFloat(r1) * 92,
            layer: layer,
            delay: -r2 * 3,
            duration: dur,
            length: len * (compact ? 0.55 : 1),
            opacity: op,
            size: size,
            rot: r3 * 360,
            spinDur: 6 + r1 * 8,
            spinCw: r2 < 0.5,
            flipDur: 2.5 + r4 * 3.5,
            flipPhase: r5,
            flipCw: r4 < 0.5
        )
    }

    private var splashes: [Splash] {
        guard !snow else { return [] }
        let count = compact ? 1 : 2 + Int((intensity * 2).rounded())
        return (0..<count).map { i in
            Splash(
                id: i,
                left: 12 + CGFloat(Double((i * 41 + 17) % 100) / 100) * 76,
                delay: -Double((i * 29 + 5) % 100) / 100 * 2.2,
                duration: 1.6 + Double(i % 3) * 0.4
            )
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 24.0, paused: reduceMotion)) { context in
            precipCanvas(now: context.date.timeIntervalSinceReferenceDate)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func precipCanvas(now: TimeInterval) -> some View {
        let particleList = particles
        let splashList = splashes
        return GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            ZStack {
                ForEach(particleList) { p in
                    particleView(p, now: now, width: w, height: h)
                }
                ForEach(splashList) { sp in
                    splashView(sp, now: now, width: w, height: h)
                }
            }
            .frame(width: w * 1.4, height: h * 1.2)
            .rotationEffect(.degrees(slantDegrees))
            .position(x: w / 2, y: h / 2)
        }
    }

    @ViewBuilder
    private func particleView(_ p: Particle, now: Double, width: CGFloat, height: CGFloat) -> some View {
        let phase = particlePhase(p, now: now)
        let x = width * p.left / 100
        if snow {
            snowParticle(p, phase: phase, x: x, height: height, now: now)
        } else {
            rainParticle(p, phase: phase, x: x, height: height)
        }
    }

    private func particlePhase(_ p: Particle, now: Double) -> Double {
        if reduceMotion {
            let slots: [CGFloat] = [0.12, 0.36, 0.58, 0.80]
            return Double(slots[p.id % slots.count])
        }
        let cycle = max(0.05, p.duration)
        let raw = (now + p.delay).truncatingRemainder(dividingBy: cycle) / cycle
        return raw < 0 ? raw + 1 : raw
    }

    private func snowParticle(_ p: Particle, phase: Double, x: CGFloat, height: CGFloat, now: Double) -> some View {
        let driftX = reduceMotion ? 0 : CGFloat(sin(phase * .pi * 2) * 5)
        let y = -12 + CGFloat(phase) * (height + 40)
        let flipT = ((now / p.flipDur) + p.flipPhase).truncatingRemainder(dividingBy: 1)
        let flipAngle = (p.flipCw ? 1.0 : -1.0) * flipT * .pi * 2
        let scaleX = max(0.32, abs(cos(flipAngle))) * (cos(flipAngle) < 0 ? -1 : 1)
        let spinT = (now / p.spinDur).truncatingRemainder(dividingBy: 1)
        let spin = (p.spinCw ? 1.0 : -1.0) * spinT * .pi * 2 + p.rot * .pi / 180
        return Image(systemName: "snowflake")
            .font(.system(size: p.size * 0.85, weight: .light))
            .foregroundStyle(ForecastPalette.cyanSoft.opacity(reduceMotion ? p.opacity * 0.7 : p.opacity))
            .shadow(color: ForecastPalette.cyanSoft.opacity(0.45), radius: 1.2)
            .scaleEffect(x: reduceMotion ? 1 : scaleX, y: 1)
            .rotationEffect(.radians(reduceMotion ? p.rot * .pi / 180 : spin))
            .position(x: x + driftX, y: y)
    }

    private func rainParticle(_ p: Particle, phase: Double, x: CGFloat, height: CGFloat) -> some View {
        let y = -30 + CGFloat(phase) * (height + 50)
        return Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        ForecastPalette.cyan.opacity(0),
                        ForecastPalette.cyan.opacity(0.55),
                        Color(red: 0.84, green: 1, blue: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: p.layer == 0 ? 1.4 : 2, height: p.length)
            .opacity(reduceMotion ? p.opacity * 0.6 : p.opacity)
            .position(x: x, y: y)
    }

    private func splashView(_ sp: Splash, now: Double, width: CGFloat, height: CGFloat) -> some View {
        let cycle = max(0.05, sp.duration)
        let phase: Double = {
            if reduceMotion { return 0.35 }
            let raw = (now + sp.delay).truncatingRemainder(dividingBy: cycle) / cycle
            return raw < 0 ? raw + 1 : raw
        }()
        let scale = 0.3 + 1.4 * phase
        let opacity = reduceMotion ? 0.45 : (phase < 0.15 ? phase / 0.15 * 0.7 : max(0, 0.7 * (1 - (phase - 0.15) / 0.85)))
        return Ellipse()
            .stroke(ForecastPalette.cyanSoft, lineWidth: 1)
            .frame(width: 12 * scale, height: 4 * scale)
            .opacity(opacity)
            .position(x: width * sp.left / 100, y: height - 4)
    }
}
