import Foundation
import SwiftUI

struct ForecastDay: Identifiable, Hashable {
    var id: String { dateISO }
    var dateISO: String
    var weatherCode: Int
    var highF: Double
    var lowF: Double
    var precipChance: Int
    var precipInches: Double
    var windMph: Double
    var gustMph: Double

    var weekdayShort: String {
        guard let date = Self.isoDate(dateISO) else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    var dayMonthLabel: String {
        guard let date = Self.isoDate(dateISO) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    var symbolName: String {
        switch weatherCode {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67: return "cloud.rain.fill"
        case 71, 73, 75, 77: return "cloud.snow.fill"
        case 80, 81, 82: return "cloud.heavyrain.fill"
        case 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    var conditionLabel: String {
        switch weatherCode {
        case 0: return "Clear sky"
        case 1: return "Mainly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55, 56, 57: return "Drizzle"
        case 61, 63, 65, 66, 67: return "Rain"
        case 71, 73, 75, 77: return "Snow"
        case 80, 81, 82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95, 96, 99: return "Thunderstorm"
        default: return "Forecast"
        }
    }

    /// Matches weather-page 7-day boxes: precip FX when chance ≥ 10% or measurable precip.
    var showsPrecipFx: Bool { precipChance >= 10 || precipInches > 0 }

    var isSnowPrecip: Bool {
        switch weatherCode {
        case 66, 67, 71, 73, 75, 77, 85, 86: return true
        default: return false
        }
    }

    /// Clear / mainly clear with no precip FX → animated sun slot (weather page).
    var isSunnyClear: Bool {
        (weatherCode == 0 || weatherCode == 1) && !showsPrecipFx
    }

    private static func isoDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }
}

enum ForecastPalette {
    static let cyan = Color(red: 0, green: 0.898, blue: 1)
    static let cyanSoft = Color(red: 0.4, green: 1, blue: 1)
    static let muted = Color(red: 0.498, green: 0.639, blue: 0.702)
    static let ink = Color(red: 0.902, green: 0.984, blue: 1)
    static let panel = Color(red: 0.008, green: 0.031, blue: 0.055)
    static let line = Color(red: 0, green: 0.898, blue: 1).opacity(0.45)
    static let orange = Color(red: 1, green: 0.604, blue: 0)

    /// Canvas temperature scale (°F) → color.
    static func tempColor(fahrenheit: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (-10, (122 / 255, 60 / 255, 1)),
            (10, (47 / 255, 91 / 255, 1)),
            (32, (0, 200 / 255, 1)),
            (50, (0, 1, 179 / 255)),
            (70, (1, 176 / 255, 0)),
            (90, (1, 42 / 255, 69 / 255)),
            (110, (1, 31 / 255, 106 / 255)),
        ]
        if fahrenheit <= stops[0].0 {
            let c = stops[0].1
            return Color(red: c.0, green: c.1, blue: c.2)
        }
        for index in 1..<stops.count {
            let previous = stops[index - 1]
            let next = stops[index]
            if fahrenheit <= next.0 || index == stops.count - 1 {
                let span = max(0.0001, next.0 - previous.0)
                let t = min(1, max(0, (fahrenheit - previous.0) / span))
                return Color(
                    red: previous.1.0 + (next.1.0 - previous.1.0) * t,
                    green: previous.1.1 + (next.1.1 - previous.1.1) * t,
                    blue: previous.1.2 + (next.1.2 - previous.1.2) * t
                )
            }
        }
        let last = stops.last?.1 ?? (1, 31 / 255, 106 / 255)
        return Color(red: last.0, green: last.1, blue: last.2)
    }
}

/// Open-Meteo forecast for Reno, NV (no API key).
@MainActor
final class RenoWeatherService: ObservableObject {
    static let shared = RenoWeatherService()

    @Published private(set) var days: [ForecastDay] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var updatedAt: Date?

    private let latitude = 39.5296
    private let longitude = -119.8138

    private init() {}

    var rangeBounds: (low: Double, high: Double) {
        let lows = days.map(\.lowF)
        let highs = days.map(\.highF)
        guard let minLow = lows.min(), let maxHigh = highs.max() else {
            return (20, 70)
        }
        let pad = max(2, (maxHigh - minLow) * 0.06)
        return (minLow - pad, maxHigh + pad)
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        guard var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else {
            lastError = "Bad weather URL"
            return
        }
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(
                name: "daily",
                value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,wind_gusts_10m_max"
            ),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "wind_speed_unit", value: "mph"),
            URLQueryItem(name: "precipitation_unit", value: "inch"),
            URLQueryItem(name: "timezone", value: "America/Los_Angeles"),
            URLQueryItem(name: "forecast_days", value: "7"),
        ]
        guard let url = components.url else {
            lastError = "Bad weather URL"
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let decoded = try JSONDecoder().decode(OpenMeteoDailyResponse.self, from: data)
            let daily = decoded.daily
            let count = min(
                daily.time.count,
                daily.weather_code.count,
                daily.temperature_2m_max.count,
                daily.temperature_2m_min.count
            )
            days = (0..<count).map { index in
                ForecastDay(
                    dateISO: daily.time[index],
                    weatherCode: daily.weather_code[index],
                    highF: daily.temperature_2m_max[index],
                    lowF: daily.temperature_2m_min[index],
                    precipChance: Int(daily.precipitation_probability_max?[safe: index] ?? 0),
                    precipInches: daily.precipitation_sum?[safe: index] ?? 0,
                    windMph: daily.wind_speed_10m_max?[safe: index] ?? 0,
                    gustMph: daily.wind_gusts_10m_max?[safe: index] ?? 0
                )
            }
            updatedAt = Date()
        } catch {
            lastError = error.localizedDescription
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct OpenMeteoDailyResponse: Decodable {
    var daily: OpenMeteoDaily
}

private struct OpenMeteoDaily: Decodable {
    var time: [String]
    var weather_code: [Int]
    var temperature_2m_max: [Double]
    var temperature_2m_min: [Double]
    var precipitation_probability_max: [Double]?
    var precipitation_sum: [Double]?
    var wind_speed_10m_max: [Double]?
    var wind_gusts_10m_max: [Double]?
}
