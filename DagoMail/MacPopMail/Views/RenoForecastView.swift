import SwiftUI

/// Horizontal 7-day forecast strip for Reno, NV (right side of the main window).
struct RenoForecastView: View {
    @ObservedObject private var weather = RenoWeatherService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "cloud.sun.fill")
                    .foregroundStyle(.orange)
                Text("Reno, NV")
                    .font(.headline)
                Spacer(minLength: 0)
                if weather.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await weather.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .help("Refresh forecast")
                }
            }

            if let error = weather.lastError, weather.days.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(weather.days) { day in
                        dayCell(day)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
        .task {
            if weather.days.isEmpty {
                await weather.refresh()
            }
        }
    }

    private func dayCell(_ day: ForecastDay) -> some View {
        VStack(spacing: 4) {
            Text(day.weekdayShort)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Image(systemName: day.symbolName)
                .font(.title3)
                .foregroundStyle(.primary)
                .frame(height: 22)
                .help(day.conditionLabel)
            Text("\(Int(day.highF.rounded()))°")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            Text("\(Int(day.lowF.rounded()))°")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(day.weekdayShort), \(day.conditionLabel), high \(Int(day.highF.rounded())) Fahrenheit, low \(Int(day.lowF.rounded()))")
    }
}
