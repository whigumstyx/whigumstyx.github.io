import Foundation
import SwiftUI

struct StockPoint: Identifiable, Hashable, Codable {
    var time: Date
    var price: Double

    var id: Date { time }
}

struct StockQuote: Identifiable, Hashable, Codable {
    var symbol: String
    var name: String
    var currency: String
    var price: Double
    var previousClose: Double
    var dayHigh: Double
    var dayLow: Double
    /// Daily closes from one year ago through today.
    var points: [StockPoint]
    /// Intraday prices for the current or latest market session. Missing on quotes cached before the Daily tab.
    var dayPoints: [StockPoint]? = nil
    var updatedAt: Date
    var error: String?
    /// Yahoo sector name, such as Technology. Missing on quotes cached before sector comparison.
    var sector: String? = nil
    /// Sector fund used as the sector average, such as XLK.
    var sectorSymbol: String? = nil
    var sectorChangePercent: Double? = nil
    var sectorPoints: [StockPoint]? = nil

    var id: String { symbol }

    var change: Double { price - previousClose }

    var changePercent: Double {
        guard previousClose != 0 else { return 0 }
        return (change / previousClose) * 100
    }

    /// How far the stock's day move is from its sector average, in percentage points.
    var sectorGap: Double? {
        guard let sectorChangePercent else { return nil }
        return changePercent - sectorChangePercent
    }
}

/// Maps a Yahoo sector to the fund that tracks that sector's average move.
enum StockSectorAverage {
    static func symbol(for sector: String) -> String? {
        switch sector {
        case "Technology": return "XLK"
        case "Financial Services", "Financial": return "XLF"
        case "Healthcare": return "XLV"
        case "Consumer Cyclical": return "XLY"
        case "Consumer Defensive": return "XLP"
        case "Energy": return "XLE"
        case "Industrials": return "XLI"
        case "Basic Materials": return "XLB"
        case "Real Estate": return "XLRE"
        case "Utilities": return "XLU"
        case "Communication Services": return "XLC"
        default: return nil
        }
    }
}

/// US cash-session calendar used for the hourly refresh.
enum StockMarketCalendar {
    static let timeZone = TimeZone(identifier: "America/New_York") ?? .gmt

    private static let holidays: Set<String> = [
        "2025-01-01", "2025-01-20", "2025-02-17", "2025-04-18", "2025-05-26",
        "2025-06-19", "2025-07-04", "2025-09-01", "2025-11-27", "2025-12-25",
        "2026-01-01", "2026-01-19", "2026-02-16", "2026-04-03", "2026-05-25",
        "2026-06-19", "2026-07-03", "2026-09-07", "2026-11-26", "2026-12-25",
        "2027-01-01", "2027-01-18", "2027-02-15", "2027-03-26", "2027-05-31",
        "2027-06-18", "2027-07-05", "2027-09-06", "2027-11-25", "2027-12-24",
        "2027-12-31",
        "2028-01-17", "2028-02-21", "2028-04-14", "2028-05-29", "2028-06-19",
        "2028-07-04", "2028-09-04", "2028-11-23", "2028-12-25",
        "2029-01-01", "2029-01-15", "2029-02-19", "2029-03-30", "2029-05-28",
        "2029-06-19", "2029-07-04", "2029-09-03", "2029-11-22", "2029-12-25",
        "2030-01-01", "2030-01-21", "2030-02-18", "2030-04-19", "2030-05-27",
        "2030-06-19", "2030-07-04", "2030-09-02", "2030-11-28", "2030-12-25",
    ]

    /// Regular session ends at 1:00 PM Eastern.
    private static let earlyCloses: Set<String> = [
        "2025-07-03", "2025-11-28", "2025-12-24",
        "2026-11-27", "2026-12-24",
        "2027-11-26",
        "2028-07-03", "2028-11-24",
        "2029-07-03", "2029-11-23", "2029-12-24",
        "2030-07-03", "2030-11-29", "2030-12-24",
    ]

    static func isOpenDay(_ date: Date = Date()) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 { return false }
        return !holidays.contains(dayKey(date))
    }

    static func isRegularSessionOpen(_ date: Date = Date()) -> Bool {
        guard isOpenDay(date) else { return false }
        let minutes = minutesSinceMidnight(date)
        return minutes >= (9 * 60 + 30) && minutes < closeMinutes(on: date)
    }

    /// Hourly while the session is open, plus one refresh just after the close.
    static func shouldRefresh(_ date: Date = Date()) -> Bool {
        guard isOpenDay(date) else { return false }
        let minutes = minutesSinceMidnight(date)
        return minutes >= (9 * 60 + 30) && minutes <= closeMinutes(on: date) + 10
    }

    static func statusText(_ date: Date = Date()) -> String {
        if isRegularSessionOpen(date) {
            return "Market open · updates every hour"
        }
        if isOpenDay(date) {
            return "Market closed for today · showing the last session"
        }
        return "Market closed · showing the last session"
    }

    /// Seconds until the next hourly refresh, or until the next session opens.
    static func secondsUntilNextRefresh(_ date: Date = Date()) -> TimeInterval {
        if isRegularSessionOpen(date) {
            let close = sessionClose(on: date)
            let hourLater = date.addingTimeInterval(60 * 60)
            let target = min(hourLater, close.addingTimeInterval(60))
            return max(30, target.timeIntervalSince(date))
        }
        let nextOpen = nextSessionOpen(after: date)
        return max(60, nextOpen.timeIntervalSince(date))
    }

    private static func sessionClose(on date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let closeHour = closeMinutes(on: date) / 60
        return calendar.date(bySettingHour: closeHour, minute: 0, second: 0, of: date) ?? date
    }

    private static func closeMinutes(on date: Date) -> Int {
        earlyCloses.contains(dayKey(date)) ? 13 * 60 : 16 * 60
    }

    private static func nextSessionOpen(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var day = calendar.startOfDay(for: date)
        for _ in 0..<14 {
            if isOpenDay(day) {
                let open = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: day) ?? day
                if open > date { return open }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        }
        return date.addingTimeInterval(60 * 60)
    }

    private static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func minutesSinceMidnight(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Saved tickers, cached charts, and the hourly market-day refresh.
@MainActor
final class StockBoard: ObservableObject {
    static let shared = StockBoard()

    @Published private(set) var tickers: [String] = []
    /// Stock tab whose year graph is showing.
    @Published var selectedTicker: String = ""
    @Published private(set) var quotes: [String: StockQuote] = [:]
    /// Latest sector-average quotes, keyed by sector fund symbol.
    @Published private(set) var sectorAverages: [String: StockQuote] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    @Published var draftTicker = ""

    private let tickersKey = "dagomail.stocks.tickers"
    private let cacheKey = "dagomail.stocks.cache"
    private let sectorCacheKey = "dagomail.stocks.sectors"
    private let sectorAverageCacheKey = "dagomail.stocks.sectorAverages"
    private let selectedKey = "dagomail.stocks.selected"
    /// Ticker to Yahoo sector name.
    private var sectorByTicker: [String: String] = [:]
    private var refreshLoop: Task<Void, Never>?
    private var started = false

    private init() {
        tickers = UserDefaults.standard.stringArray(forKey: tickersKey) ?? []
        let savedSelection = UserDefaults.standard.string(forKey: selectedKey) ?? ""
        selectedTicker = tickers.contains(savedSelection) ? savedSelection : (tickers.first ?? "")
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode([StockQuote].self, from: data) {
            quotes = Dictionary(uniqueKeysWithValues: cached.map { ($0.symbol, $0) })
        }
        sectorByTicker = UserDefaults.standard.dictionary(forKey: sectorCacheKey) as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: sectorAverageCacheKey),
           let cached = try? JSONDecoder().decode([StockQuote].self, from: data) {
            sectorAverages = Dictionary(uniqueKeysWithValues: cached.map { ($0.symbol, $0) })
        }
    }

    func start() {
        guard !started else { return }
        started = true
        refreshLoop = Task { [weak self] in
            await self?.refreshAll()
            while !Task.isCancelled {
                let wait = StockMarketCalendar.secondsUntilNextRefresh()
                let nanos = UInt64(wait * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { return }
                if StockMarketCalendar.shouldRefresh() {
                    await self?.refreshAll()
                }
            }
        }
    }

    func addDraftTicker() {
        addTicker(draftTicker)
        draftTicker = ""
    }

    func addTicker(_ raw: String) {
        guard let symbol = Self.normalizedSymbol(raw) else {
            lastError = "Enter a ticker such as AAPL."
            return
        }
        lastError = nil
        if !tickers.contains(symbol) {
            tickers.append(symbol)
            saveTickers()
        }
        selectTicker(symbol)
        Task { await refresh(symbol) }
    }

    func selectTicker(_ symbol: String) {
        guard tickers.contains(symbol) else { return }
        selectedTicker = symbol
        UserDefaults.standard.set(symbol, forKey: selectedKey)
    }

    func removeTicker(_ symbol: String) {
        let removedIndex = tickers.firstIndex(of: symbol)
        tickers.removeAll { $0 == symbol }
        quotes[symbol] = nil
        sectorByTicker[symbol] = nil
        if selectedTicker == symbol {
            if let removedIndex, !tickers.isEmpty {
                selectTicker(tickers[min(removedIndex, tickers.count - 1)])
            } else {
                selectedTicker = ""
                UserDefaults.standard.removeObject(forKey: selectedKey)
            }
        }
        saveTickers()
        saveCache()
        saveSectors()
    }

    func refreshAll() async {
        guard !tickers.isEmpty else { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        for symbol in tickers {
            await fetchQuote(symbol)
        }
        await refreshSectorAverages()
    }

    func refresh(_ symbol: String) async {
        await fetchQuote(symbol)
        await refreshSectorAverages()
    }

    private func fetchQuote(_ symbol: String) async {
        do {
            var quote = try await StockQuoteClient.fetch(symbol)
            await attachSector(to: &quote)
            quotes[symbol] = quote
            lastError = nil
            saveCache()
        } catch {
            var failed = quotes[symbol] ?? StockQuote(
                symbol: symbol,
                name: symbol,
                currency: "USD",
                price: 0,
                previousClose: 0,
                dayHigh: 0,
                dayLow: 0,
                points: [],
                updatedAt: Date(),
                error: nil
            )
            failed.error = error.localizedDescription
            failed.updatedAt = Date()
            quotes[symbol] = failed
        }
    }

    func sectorAverage(for symbol: String) -> StockQuote? {
        guard let sectorSymbol = quotes[symbol]?.sectorSymbol else { return nil }
        return sectorAverages[sectorSymbol]
    }

    private func attachSector(to quote: inout StockQuote) async {
        let sector: String?
        if let cached = sectorByTicker[quote.symbol], !cached.isEmpty {
            sector = cached
        } else {
            sector = try? await StockQuoteClient.fetchSector(quote.symbol)
            if let sector, !sector.isEmpty {
                sectorByTicker[quote.symbol] = sector
                saveSectors()
            }
        }
        quote.sector = sector
        quote.sectorSymbol = sector.flatMap { StockSectorAverage.symbol(for: $0) }
        if let sectorSymbol = quote.sectorSymbol, let average = sectorAverages[sectorSymbol] {
            quote.sectorChangePercent = average.changePercent
            quote.sectorPoints = average.points
        }
    }

    private func refreshSectorAverages() async {
        let symbols = Set(tickers.compactMap { quotes[$0]?.sectorSymbol })
        guard !symbols.isEmpty else { return }
        for symbol in symbols.sorted() {
            do {
                let quote = try await StockQuoteClient.fetch(symbol, includeDay: false)
                sectorAverages[symbol] = quote
            } catch {
                continue
            }
        }
        for ticker in tickers {
            guard var quote = quotes[ticker], let sectorSymbol = quote.sectorSymbol,
                  let average = sectorAverages[sectorSymbol] else { continue }
            quote.sectorChangePercent = average.changePercent
            quote.sectorPoints = average.points
            quotes[ticker] = quote
        }
        saveCache()
        saveSectorAverages()
    }

    static func normalizedSymbol(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty, trimmed.count <= 12 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return trimmed
    }

    private func saveTickers() {
        UserDefaults.standard.set(tickers, forKey: tickersKey)
    }

    private func saveCache() {
        let cached = tickers.compactMap { quotes[$0] }
        if let data = try? JSONEncoder().encode(cached) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private func saveSectors() {
        UserDefaults.standard.set(sectorByTicker, forKey: sectorCacheKey)
    }

    private func saveSectorAverages() {
        let cached = Array(sectorAverages.values)
        if let data = try? JSONEncoder().encode(cached) {
            UserDefaults.standard.set(data, forKey: sectorAverageCacheKey)
        }
    }
}

private enum StockQuoteClient {
    static func fetchSector(_ symbol: String) async throws -> String? {
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: symbol),
            URLQueryItem(name: "quotesCount", value: "5"),
            URLQueryItem(name: "newsCount", value: "0"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw StockQuoteError.badResponse
        }
        let decoded = try JSONDecoder().decode(YahooSearchResponse.self, from: data)
        let match = decoded.quotes.first { $0.symbol?.uppercased() == symbol.uppercased() }
        let sector = match?.sector?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return sector.isEmpty ? nil : sector
    }

    static func fetch(_ symbol: String, includeDay: Bool = true) async throws -> StockQuote {
        let year = try await chart(symbol, interval: "1d", range: "1y")
        let yearPoints = pastYear(year.points, currentPrice: year.meta.regularMarketPrice)
        let price = year.meta.regularMarketPrice ?? yearPoints.last?.price ?? 0
        // A 1-year chart's chartPreviousClose is about a year ago, so the day change uses the prior daily close.
        let previous = year.meta.previousClose ?? priorClose(in: yearPoints, currentPrice: price) ?? price
        var dayPoints: [StockPoint] = []
        if includeDay {
            dayPoints = (try? await sessionPoints(symbol, currentPrice: price)) ?? []
        }
        return StockQuote(
            symbol: (year.meta.symbol ?? symbol).uppercased(),
            name: year.meta.shortName ?? year.meta.longName ?? symbol,
            currency: year.meta.currency ?? "USD",
            price: price,
            previousClose: previous,
            dayHigh: year.meta.regularMarketDayHigh ?? price,
            dayLow: year.meta.regularMarketDayLow ?? price,
            points: yearPoints,
            dayPoints: dayPoints,
            updatedAt: Date(),
            error: nil
        )
    }

    /// Today's session, or the latest session when today's prices are not in yet.
    private static func sessionPoints(_ symbol: String, currentPrice: Double) async throws -> [StockPoint] {
        let today = try await chart(symbol, interval: "5m", range: "1d")
        var points = today.points
        if points.isEmpty {
            let recent = try await chart(symbol, interval: "5m", range: "5d")
            points = latestSession(recent.points)
        }
        if currentPrice > 0 {
            if let last = points.last {
                points[points.count - 1] = StockPoint(time: last.time, price: currentPrice)
            } else {
                points = [StockPoint(time: Date(), price: currentPrice)]
            }
        }
        return points
    }

    private static func chart(_ symbol: String, interval: String, range: String) async throws -> (meta: YahooChartMeta, points: [StockPoint]) {
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)")
        components?.queryItems = [
            URLQueryItem(name: "interval", value: interval),
            URLQueryItem(name: "range", value: range),
            URLQueryItem(name: "includePrePost", value: "false"),
        ]
        guard let url = components?.url else {
            throw StockQuoteError.badSymbol
        }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 {
                throw StockQuoteError.unknownSymbol
            }
            if !(200..<300).contains(http.statusCode) {
                throw StockQuoteError.badResponse
            }
        }
        let decoded = try JSONDecoder().decode(YahooChartResponse.self, from: data)
        if let message = decoded.chart.error?.description, !message.isEmpty {
            throw StockQuoteError.message(message)
        }
        guard let result = decoded.chart.result?.first else {
            throw StockQuoteError.unknownSymbol
        }
        let timestamps = result.timestamp ?? []
        let closes = result.indicators.quote.first?.close ?? []
        var points: [StockPoint] = []
        let count = min(timestamps.count, closes.count)
        for index in 0..<count {
            guard let close = closes[index] else { continue }
            points.append(StockPoint(time: Date(timeIntervalSince1970: TimeInterval(timestamps[index])), price: close))
        }
        return (result.meta, points)
    }

    /// Keep the latest trading day's prices for the daily graph.
    private static func latestSession(_ points: [StockPoint]) -> [StockPoint] {
        guard let last = points.last else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = StockMarketCalendar.timeZone
        return points.filter { calendar.isDate($0.time, inSameDayAs: last.time) }
    }

    /// Daily closes from one year ago through the current date.
    private static func pastYear(_ points: [StockPoint], currentPrice: Double?) -> [StockPoint] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = StockMarketCalendar.timeZone
        let start = calendar.date(byAdding: .year, value: -1, to: Date()) ?? Date().addingTimeInterval(-365 * 24 * 60 * 60)
        var kept = points.filter { $0.time >= start }
        if let currentPrice, currentPrice > 0 {
            if let last = kept.last, calendar.isDate(last.time, inSameDayAs: Date()) {
                kept[kept.count - 1].price = currentPrice
            } else {
                kept.append(StockPoint(time: Date(), price: currentPrice))
            }
        }
        return kept
    }

    private static func priorClose(in points: [StockPoint], currentPrice: Double) -> Double? {
        guard points.count >= 2 else { return nil }
        let last = points[points.count - 1]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = StockMarketCalendar.timeZone
        if abs(last.price - currentPrice) < 0.0001 || calendar.isDate(last.time, inSameDayAs: Date()) {
            return points[points.count - 2].price
        }
        return last.price
    }
}

private enum StockQuoteError: LocalizedError {
    case badSymbol
    case badResponse
    case unknownSymbol
    case message(String)

    var errorDescription: String? {
        switch self {
        case .badSymbol: return "That ticker could not be read."
        case .badResponse: return "The quote service did not answer."
        case .unknownSymbol: return "No quote was found for that ticker."
        case .message(let text): return text
        }
    }
}

private struct YahooChartResponse: Decodable {
    var chart: YahooChart
}

private struct YahooChart: Decodable {
    var result: [YahooChartResult]?
    var error: YahooChartError?
}

private struct YahooChartError: Decodable {
    var description: String?
}

private struct YahooChartResult: Decodable {
    var meta: YahooChartMeta
    var timestamp: [Int]?
    var indicators: YahooChartIndicators
}

private struct YahooChartMeta: Decodable {
    var symbol: String?
    var shortName: String?
    var longName: String?
    var currency: String?
    var regularMarketPrice: Double?
    var previousClose: Double?
    var chartPreviousClose: Double?
    var regularMarketDayHigh: Double?
    var regularMarketDayLow: Double?
}

private struct YahooChartIndicators: Decodable {
    var quote: [YahooChartQuote]
}

private struct YahooChartQuote: Decodable {
    var close: [Double?]?
}

private struct YahooSearchResponse: Decodable {
    var quotes: [YahooSearchQuote]
}

private struct YahooSearchQuote: Decodable {
    var symbol: String?
    var sector: String?
}
