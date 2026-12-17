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

            if let error = weather.lastError, weather.days.isEmpty {
                Text(error)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if layout == .vertical {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: cardGap) {
                        ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                            dayCard(day, isToday: index == 0, fillWidth: true)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    dayRow
                    ScrollView(.horizontal, showsIndicators: false) {
                        dayRow
                    }
                }
            }
        }
        .padding(.horizontal, layout == .vertical ? 8 : 8)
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
                dayCard(day, isToday: index == 0, fillWidth: false)
            }
        }
        .padding(.vertical, 1)
    }

    private func dayCard(_ day: ForecastDay, isToday: Bool, fillWidth: Bool) -> some View {
        let bounds = weather.rangeBounds
        let span = max(1, bounds.high - bounds.low)
        let left = ((day.lowF - bounds.low) / span) * 100
        let width = max(8, ((day.highF - day.lowF) / span) * 100)
        let highColor = ForecastPalette.tempColor(fahrenheit: day.highF)
        let lowColor = ForecastPalette.tempColor(fahrenheit: day.lowF)

        return VStack(alignment: .leading, spacing: 3) {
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

            HStack(spacing: 8) {
                Image(systemName: day.symbolName)
                    .font(.system(size: fillWidth ? 14 : 10, weight: .regular))
                    .foregroundStyle(isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft)
                    .frame(width: fillWidth ? 22 : nil)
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

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(day.highF.rounded()))°")
                    .font(.system(size: fillWidth ? 16 : 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(highColor)
                Spacer(minLength: 0)
                Text("\(Int(day.lowF.rounded()))°")
                    .font(.system(size: fillWidth ? 12 : 8, design: .monospaced))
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
        .padding(.horizontal, fillWidth ? 8 : 3)
        .padding(.vertical, fillWidth ? 8 : 3)
        .frame(minWidth: fillWidth ? nil : cardMinWidth, idealWidth: fillWidth ? nil : cardMinWidth)
        .frame(maxWidth: fillWidth ? .infinity : nil, alignment: .leading)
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
