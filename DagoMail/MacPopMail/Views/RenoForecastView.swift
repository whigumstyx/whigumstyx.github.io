import SwiftUI

/// Compact horizontal 7-day strip styled like the Weather canvas ForecastStrip.
/// Designed for the top bar beside the menu icons (full strip stays on-screen).
struct RenoForecastView: View {
    @ObservedObject private var weather = RenoWeatherService.shared

    /// Slightly tighter than the old right-rail half-size so seven days fit beside the top menu.
    private let cardMinWidth: CGFloat = 48
    private let cardGap: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("SEVEN-DAY")
                    .font(.system(size: 7, weight: .semibold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(ForecastPalette.cyan)
                Text("Reno, NV")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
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
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(ForecastPalette.cyanSoft)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh forecast")
                }
            }

            if let error = weather.lastError, weather.days.isEmpty {
                Text(error)
                    .font(.system(size: 8))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else {
                // Prefer showing all seven days without clipping; scroll only if the window is narrow.
                ViewThatFits(in: .horizontal) {
                    dayRow(spacing: cardGap)
                    ScrollView(.horizontal, showsIndicators: false) {
                        dayRow(spacing: cardGap)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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

    private func dayRow(spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                dayCard(day, isToday: index == 0)
            }
        }
        .padding(.vertical, 1)
    }

    private func dayCard(_ day: ForecastDay, isToday: Bool) -> some View {
        let bounds = weather.rangeBounds
        let span = max(1, bounds.high - bounds.low)
        let left = ((day.lowF - bounds.low) / span) * 100
        let width = max(8, ((day.highF - day.lowF) / span) * 100)
        let highColor = ForecastPalette.tempColor(fahrenheit: day.highF)
        let lowColor = ForecastPalette.tempColor(fahrenheit: day.lowF)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Text(day.weekdayShort.uppercased())
                    .font(.system(size: 7, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(ForecastPalette.cyan)
                Spacer(minLength: 0)
                Text(day.dayMonthLabel)
                    .font(.system(size: 6, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .lineLimit(1)
            }

            Image(systemName: day.symbolName)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft)
                .frame(maxWidth: .infinity)
                .frame(height: 12)
                .help(day.conditionLabel)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(day.highF.rounded()))°")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(highColor)
                Spacer(minLength: 0)
                Text("\(Int(day.lowF.rounded()))°")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(lowColor)
            }

            GeometryReader { geo in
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
                        .frame(
                            width: max(4, geo.size.width * CGFloat(width / 100)),
                            height: 3
                        )
                        .offset(x: geo.size.width * CGFloat(left / 100))
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 6)

            HStack(spacing: 2) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(ForecastPalette.cyanSoft)
                Text("\(day.precipChance)%")
                    .font(.system(size: 7, design: .monospaced))
                    .foregroundStyle(ForecastPalette.cyanSoft)
            }

            Text("\(Int(day.windMph.rounded()))/\(Int(day.gustMph.rounded()))")
                .font(.system(size: 6, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .help("Wind / gusts mph")
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 3)
        .frame(minWidth: cardMinWidth, idealWidth: cardMinWidth)
        .background(isToday ? ForecastPalette.cyan.opacity(0.08) : ForecastPalette.panel.opacity(0.95))
        .overlay {
            Rectangle()
                .stroke(isToday ? ForecastPalette.cyan : ForecastPalette.line, lineWidth: 0.8)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(day.weekdayShort), \(day.conditionLabel), high \(Int(day.highF.rounded())), low \(Int(day.lowF.rounded())), \(day.precipChance) percent chance of precipitation")
    }
}
