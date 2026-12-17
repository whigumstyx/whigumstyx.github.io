import Foundation

struct ForecastDay: Identifiable, Hashable {
    var id: String { dateISO }
    var dateISO: String
    var weatherCode: Int
    var highF: Double
    var lowF: Double

    var weekdayShort: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: dateISO) else { return "—" }
        formatter.dateFormat = "EEE"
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
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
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
}

/// Open-Meteo forecast for Reno, NV (no API key).
@MainActor
final class RenoWeatherService: ObservableObject {
    static let shared = RenoWeatherService()

    @Published private(set) var days: [ForecastDay] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published private(set) var updatedAt: Date?

    /// Downtown Reno approx.
    private let latitude = 39.5296
    private let longitude = -119.8138

    private init() {}

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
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
                    lowF: daily.temperature_2m_min[index]
                )
            }
            updatedAt = Date()
        } catch {
            lastError = error.localizedDescription
        }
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
}
