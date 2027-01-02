import SwiftUI

/// Compact 7-day strip styled like the Weather canvas ForecastStrip.
struct RenoForecastView: View {
    enum Layout {
        case horizontal
        case vertical
    }

    var layout: Layout = .horizontal
    /// Extra space inside the panel on its trailing side.
    var trailingInset: CGFloat = 0

    @ObservedObject private var weather = RenoWeatherService.shared
    @EnvironmentObject private var appearance: AppearanceSettings

    private let cardMinWidth: CGFloat = 48
    private let cardGap: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content
        }
        .padding(EdgeInsets(
            top: layout == .vertical ? 8 : 5,
            leading: 8,
            bottom: layout == .vertical ? 8 : 5,
            trailing: 8 + trailingInset
        ))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ForecastPalette.panel)
        .overlay(panelBorder)
        .task {
            if weather.days.isEmpty {
                await weather.refresh()
            }
        }
    }

    private var panelBorder: some View {
        RoundedRectangle(cornerRadius: 0)
            .stroke(ForecastPalette.line, lineWidth: 1)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var content: some View {
        if let error = weather.lastError, weather.days.isEmpty {
            Text(error)
                .font(appearance.sidebarListFont(.rightRailWeather))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if layout == .vertical {
            verticalDays
        } else {
            horizontalDays
        }
    }

    private var verticalDays: some View {
        let bounds = weather.rangeBounds
        return ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: cardGap) {
                ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                    ForecastDayCard(
                        day: day,
                        isToday: index == 0,
                        fillWidth: true,
                        cardMinWidth: cardMinWidth,
                        rangeLow: bounds.low,
                        rangeHigh: bounds.high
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
                .font(appearance.sidebarTitleFont(.rightRailWeather, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(ForecastPalette.cyan)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("Reno, NV")
                .font(appearance.sidebarTitleFont(.rightRailWeather, weight: .semibold))
                .foregroundStyle(ForecastPalette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            refreshControl
        }
    }

    @ViewBuilder
    private var refreshControl: some View {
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

    private var dayRow: some View {
        let bounds = weather.rangeBounds
        return HStack(alignment: .top, spacing: cardGap) {
            ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                ForecastDayCard(
                    day: day,
                    isToday: index == 0,
                    fillWidth: false,
                    cardMinWidth: cardMinWidth,
                    rangeLow: bounds.low,
                    rangeHigh: bounds.high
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
    let rangeLow: Double
    let rangeHigh: Double
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        Group {
            if fillWidth {
                wideCard
            } else {
                compactCard
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var wideCard: some View {
        cardStack(highFont: 16, lowFont: 12, iconSize: 14, sunnySize: 16, hPad: 8, vPad: 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
            .clipped()
            .overlay(cardStroke)
    }

    private var compactCard: some View {
        cardStack(highFont: 10, lowFont: 8, iconSize: 10, sunnySize: 12, hPad: 3, vPad: 3)
            .frame(minWidth: cardMinWidth, idealWidth: cardMinWidth, alignment: .leading)
            .background(cardBackground)
            .clipped()
            .overlay(cardStroke)
    }

    private func cardStack(
        highFont: CGFloat,
        lowFont: CGFloat,
        iconSize: CGFloat,
        sunnySize: CGFloat,
        hPad: CGFloat,
        vPad: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            weekdayRow
            conditionRow(iconSize: iconSize, sunnySize: sunnySize)
            tempRow(highFont: highFont, lowFont: lowFont)
            ForecastRangeBar(
                leftPercent: rangeLeftPercent,
                widthPercent: rangeWidthPercent,
                lowColor: ForecastPalette.tempColor(fahrenheit: day.lowF),
                highColor: ForecastPalette.tempColor(fahrenheit: day.highF)
            )
            precipWindRow
        }
        .padding(.horizontal, hPad)
        .padding(.vertical, vPad)
    }

    private var rangeLeftPercent: Double {
        let span = max(1, rangeHigh - rangeLow)
        return ((day.lowF - rangeLow) / span) * 100
    }

    private var rangeWidthPercent: Double {
        let span = max(1, rangeHigh - rangeLow)
        return max(8, ((day.highF - day.lowF) / span) * 100)
    }

    private var weekdayRow: some View {
        HStack(spacing: 2) {
            Text(day.weekdayShort.uppercased())
                .font(appearance.sidebarListFont(.rightRailWeather, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(ForecastPalette.cyan)
            Spacer(minLength: 0)
            Text(day.dayMonthLabel)
                .font(appearance.sidebarListFont(.rightRailWeather, delta: -1))
                .foregroundStyle(ForecastPalette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    private func conditionRow(iconSize: CGFloat, sunnySize: CGFloat) -> some View {
        if fillWidth {
            HStack(spacing: 8) {
                conditionIcon(iconSize: iconSize, sunnySize: sunnySize, frameWidth: 22)
                    .help(day.conditionLabel)
                Text(day.conditionLabel)
                    .font(appearance.sidebarListFont(.rightRailWeather))
                    .foregroundStyle(ForecastPalette.ink.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                conditionIcon(iconSize: iconSize, sunnySize: sunnySize, frameWidth: max(sunnySize * 1.2, iconSize + 2))
                    .help(day.conditionLabel)
            }
            .frame(height: 12, alignment: .leading)
        }
    }

    @ViewBuilder
    private func conditionIcon(iconSize: CGFloat, sunnySize: CGFloat, frameWidth: CGFloat) -> some View {
        if day.isSunnyClear {
            ForecastSunnyIcon(
                size: sunnySize,
                accent: isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft
            )
            .frame(width: frameWidth)
        } else {
            Image(systemName: day.symbolName)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(isToday ? ForecastPalette.orange : ForecastPalette.cyanSoft)
                .frame(width: frameWidth)
        }
    }

    private func tempRow(highFont: CGFloat, lowFont: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(Int(day.highF.rounded()))°")
                .font(appearance.sidebarListFont(.rightRailWeather, weight: .semibold))
                .foregroundStyle(ForecastPalette.tempColor(fahrenheit: day.highF))
            Spacer(minLength: 0)
            Text("\(Int(day.lowF.rounded()))°")
                .font(appearance.sidebarListFont(.rightRailWeather, delta: -1))
                .foregroundStyle(ForecastPalette.tempColor(fahrenheit: day.lowF))
        }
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

    @ViewBuilder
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
}

private struct ForecastRangeBar: View {
    let leftPercent: Double
    let widthPercent: Double
    let lowColor: Color
    let highColor: Color

    var body: some View {
        GeometryReader { geo in
            ForecastRangeBarTrack(
                width: geo.size.width,
                leftPercent: leftPercent,
                widthPercent: widthPercent,
                lowColor: lowColor,
                highColor: highColor
            )
        }
        .frame(height: 6)
    }
}

private struct ForecastRangeBarTrack: View {
    let width: CGFloat
    let leftPercent: Double
    let widthPercent: Double
    let lowColor: Color
    let highColor: Color

    var body: some View {
        let barWidth = max(4, width * CGFloat(widthPercent / 100))
        let barOffset = width * CGFloat(leftPercent / 100)
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(ForecastPalette.cyan.opacity(0.12))
                .frame(height: 3)
            Capsule()
                .fill(LinearGradient(colors: [lowColor, highColor], startPoint: .leading, endPoint: .trailing))
                .frame(width: barWidth, height: 3)
                .offset(x: barOffset)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}
