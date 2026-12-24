import SwiftUI

/// Top-tab workspace for saved stock tickers. Each stock has a tab that shows its one-year graph.
struct StocksView: View {
    @ObservedObject private var board = StockBoard.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            entryRow
            if let error = board.lastError {
                Text(error)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ForecastPalette.orange)
            }
            sectorComparison
            stockTabs
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ForecastPalette.panel)
        .onAppear {
            board.start()
            if !board.tickers.contains(board.selectedTicker), let first = board.tickers.first {
                board.selectTicker(first)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("STOCKS")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.4)
                .foregroundStyle(ForecastPalette.cyan)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(StockMarketCalendar.statusText(context.date))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ForecastPalette.ink)
            }
            Spacer(minLength: 0)
            if board.isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    Task { await board.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ForecastPalette.cyanSoft)
                }
                .buttonStyle(.plain)
                .help("Refresh quotes")
                .disabled(board.tickers.isEmpty)
            }
        }
    }

    private var entryRow: some View {
        HStack(spacing: 8) {
            TextField("Ticker", text: $board.draftTicker)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(ForecastPalette.cyan.opacity(0.08))
                .overlay(
                    Rectangle()
                        .stroke(ForecastPalette.line, lineWidth: 1)
                )
                .onSubmit {
                    board.addDraftTicker()
                }
            Button("Add") {
                board.addDraftTicker()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(ForecastPalette.cyan)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(
                Rectangle()
                    .stroke(ForecastPalette.line, lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private var sectorComparison: some View {
        if !board.tickers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("SECTOR COMPARISON")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(ForecastPalette.cyan)
                Text("Each stock against the average move in its sector.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                ForEach(board.tickers, id: \.self) { symbol in
                    SectorComparisonRow(
                        symbol: symbol,
                        quote: board.quotes[symbol],
                        sectorAverage: board.sectorAverage(for: symbol)
                    )
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ForecastPalette.cyan.opacity(0.04))
            .overlay(
                Rectangle()
                    .stroke(ForecastPalette.line, lineWidth: 0.8)
            )
        }
    }

    @ViewBuilder
    private var stockTabs: some View {
        if !board.tickers.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                    ForEach(Array(board.tickers.enumerated()), id: \.element) { index, symbol in
                        stockTab(symbol)
                            .zIndex(Double(board.tickers.count - index))
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func stockTab(_ symbol: String) -> some View {
        let selected = board.selectedTicker == symbol
        let shape = FolderTabShape()
        return HStack(spacing: 6) {
            Button {
                board.selectTicker(symbol)
            } label: {
                Text(symbol)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(selected ? ForecastPalette.ink : ForecastPalette.muted)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Button {
                board.removeTicker(symbol)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(selected ? ForecastPalette.cyanSoft : ForecastPalette.muted)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove \(symbol)")
        }
        .padding(.leading, FolderTabShape.defaultFlare + 8)
        .padding(.trailing, FolderTabShape.defaultFlare + 8)
        .padding(.vertical, 7)
        .background {
            ZStack {
                shape.fill(ForecastPalette.panel)
                shape.fill(selected ? ForecastPalette.cyan.opacity(0.16) : ForecastPalette.cyan.opacity(0.05))
                shape.stroke(selected ? ForecastPalette.cyan : ForecastPalette.line, lineWidth: selected ? 1.4 : 0.8)
            }
        }
        .contentShape(shape)
        .help("Show \(symbol)")
    }

    @ViewBuilder
    private var content: some View {
        if board.tickers.isEmpty {
            Text("Enter a ticker to add its chart.")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .padding(.top, 8)
        } else if board.tickers.contains(board.selectedTicker) {
            ScrollView {
                StockQuoteCard(
                    symbol: board.selectedTicker,
                    quote: board.quotes[board.selectedTicker],
                    onRemove: { board.removeTicker(board.selectedTicker) }
                )
                .padding(.vertical, 2)
            }
        }
    }
}

private struct StockQuoteCard: View {
    let symbol: String
    let quote: StockQuote?
    let onRemove: () -> Void

    private enum GraphRange: String {
        case day = "Daily"
        case year = "Year"
    }

    @State private var graphRange: GraphRange = .day

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            titleRow
            if let quote, quote.price > 0 || !quote.points.isEmpty || !(quote.dayPoints ?? []).isEmpty {
                priceRow(quote)
                graphTabs
                StockPriceChart(
                    points: visiblePoints(quote),
                    previousClose: graphRange == .day ? quote.previousClose : (quote.points.first?.price ?? quote.previousClose),
                    showsClock: graphRange == .day
                )
                .frame(minHeight: 220, idealHeight: 280, maxHeight: 360)
                if graphRange == .year {
                    yearRow(quote)
                }
                rangeRow(quote)
                sectorLine(quote)
                footer(quote)
                if let error = quote.error {
                    Text(error)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ForecastPalette.orange)
                }
            } else if let error = quote?.error {
                Text(error)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ForecastPalette.orange)
            } else {
                Text("Loading chart…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ForecastPalette.cyan.opacity(0.04))
        .overlay(
            Rectangle()
                .stroke(ForecastPalette.line, lineWidth: 0.8)
        )
    }

    private var graphTabs: some View {
        HStack(spacing: 8) {
            graphTab(.day)
            graphTab(.year)
            Spacer(minLength: 0)
        }
    }

    private func graphTab(_ range: GraphRange) -> some View {
        let selected = graphRange == range
        let shape = FolderTabShape()
        return Button {
            graphRange = range
        } label: {
            Text(range.rawValue)
                .font(.system(size: 11, weight: selected ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(selected ? ForecastPalette.ink : ForecastPalette.muted)
                .padding(.leading, FolderTabShape.defaultFlare + 8)
                .padding(.trailing, FolderTabShape.defaultFlare + 8)
                .padding(.vertical, 6)
                .background {
                    ZStack {
                        shape.fill(ForecastPalette.panel)
                        shape.fill(selected ? ForecastPalette.cyan.opacity(0.16) : ForecastPalette.cyan.opacity(0.05))
                        shape.stroke(selected ? ForecastPalette.cyan : ForecastPalette.line, lineWidth: selected ? 1.4 : 0.8)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(range == .day ? "Show today's performance" : "Show the past year")
    }

    private func visiblePoints(_ quote: StockQuote) -> [StockPoint] {
        graphRange == .day ? (quote.dayPoints ?? []) : quote.points
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(symbol)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.cyan)
            Text(quote?.name ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ForecastPalette.cyanSoft)
            }
            .buttonStyle(.plain)
            .help("Remove \(symbol)")
        }
    }

    private func priceRow(_ quote: StockQuote) -> some View {
        let up = quote.change >= 0
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(priceText(quote.price, currency: quote.currency))
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.ink)
            Text(changeText(quote))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(up ? ForecastPalette.cyanSoft : ForecastPalette.orange)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func yearRow(_ quote: StockQuote) -> some View {
        if let first = quote.points.first, first.price > 0 {
            let change = quote.price - first.price
            let percent = (change / first.price) * 100
            let sign = change >= 0 ? "+" : ""
            Text("Past year \(sign)\(String(format: "%.2f", percent))% · from \(priceText(first.price, currency: quote.currency))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(change >= 0 ? ForecastPalette.cyanSoft : ForecastPalette.orange)
        }
    }

    private func rangeRow(_ quote: StockQuote) -> some View {
        let prices = visiblePoints(quote).map(\.price)
        let low = graphRange == .day ? min(quote.dayLow, prices.min() ?? quote.dayLow) : (prices.min() ?? quote.dayLow)
        let high = graphRange == .day ? max(quote.dayHigh, prices.max() ?? quote.dayHigh) : (prices.max() ?? quote.dayHigh)
        let span = max(0.0001, high - low)
        let left = ((quote.price - low) / span) * 100
        return VStack(alignment: .leading, spacing: 4) {
            StockRangeBar(markerPercent: left)
            HStack {
                Text("LOW \(priceText(low, currency: quote.currency))")
                Spacer(minLength: 0)
                Text("HIGH \(priceText(high, currency: quote.currency))")
            }
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(ForecastPalette.muted)
        }
    }

    @ViewBuilder
    private func sectorLine(_ quote: StockQuote) -> some View {
        if let sector = quote.sector, let sectorChange = quote.sectorChangePercent, let gap = quote.sectorGap {
            Text("\(sector) average \(signedPercent(sectorChange)) · stock \(signedPercent(quote.changePercent)) · \(gapText(gap))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(gap >= 0 ? ForecastPalette.cyanSoft : ForecastPalette.orange)
        } else if let sector = quote.sector {
            Text("\(sector) · sector average loading")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
        }
    }

    private func footer(_ quote: StockQuote) -> some View {
        Text("Updated \(timeText(quote.updatedAt)) · previous close \(priceText(quote.previousClose, currency: quote.currency))")
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(ForecastPalette.muted)
    }

    private func changeText(_ quote: StockQuote) -> String {
        let sign = quote.change >= 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", quote.change))  \(signedPercent(quote.changePercent))"
    }

    private func signedPercent(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", value))%"
    }

    private func gapText(_ gap: Double) -> String {
        if abs(gap) < 0.005 { return "even with the sector" }
        let amount = String(format: "%.2f", abs(gap))
        return gap > 0 ? "ahead by \(amount) pts" : "behind by \(amount) pts"
    }

    private func priceText(_ value: Double, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = StockMarketCalendar.timeZone
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date) + " ET"
    }
}

private struct SectorComparisonRow: View {
    let symbol: String
    let quote: StockQuote?
    let sectorAverage: StockQuote?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(symbol)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ForecastPalette.cyan)
                Text(quote?.sector ?? "Sector unavailable")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(gapLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(gapColor)
            }
            HStack(spacing: 12) {
                Text("Stock \(percentText(quote?.changePercent))")
                Text("Sector average \(percentText(sectorAverage?.changePercent ?? quote?.sectorChangePercent))")
                Spacer(minLength: 0)
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(ForecastPalette.ink)
            SectorComparisonBars(
                stockPercent: quote?.changePercent,
                sectorPercent: sectorAverage?.changePercent ?? quote?.sectorChangePercent
            )
        }
        .padding(.vertical, 2)
    }

    private var gapLabel: String {
        guard let gap = quote?.sectorGap else { return "—" }
        if abs(gap) < 0.005 { return "Even" }
        let amount = String(format: "%.2f", abs(gap))
        return gap > 0 ? "Ahead \(amount)" : "Behind \(amount)"
    }

    private var gapColor: Color {
        guard let gap = quote?.sectorGap else { return ForecastPalette.muted }
        return gap >= 0 ? ForecastPalette.cyanSoft : ForecastPalette.orange
    }

    private func percentText(_ value: Double?) -> String {
        guard let value else { return "—" }
        let sign = value >= 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", value))%"
    }
}

private struct SectorComparisonBars: View {
    let stockPercent: Double?
    let sectorPercent: Double?

    var body: some View {
        let scale = max(abs(stockPercent ?? 0), abs(sectorPercent ?? 0), 0.5)
        VStack(alignment: .leading, spacing: 3) {
            bar(label: "STOCK", percent: stockPercent, scale: scale, color: barColor(stockPercent))
            bar(label: "SECTOR", percent: sectorPercent, scale: scale, color: barColor(sectorPercent))
        }
    }

    private func bar(label: String, percent: Double?, scale: Double, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.muted)
                .frame(width: 42, alignment: .leading)
            GeometryReader { geo in
                let width = geo.size.width
                let fraction = CGFloat(min(1, abs(percent ?? 0) / scale))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ForecastPalette.cyan.opacity(0.12))
                        .frame(height: 4)
                    Capsule()
                        .fill(color)
                        .frame(width: max(percent == nil ? 0 : 4, width * fraction), height: 4)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 8)
        }
    }

    private func barColor(_ percent: Double?) -> Color {
        guard let percent else { return ForecastPalette.muted }
        return percent >= 0 ? ForecastPalette.cyanSoft : ForecastPalette.orange
    }
}

private struct StockRangeBar: View {
    let markerPercent: Double

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let x = width * CGFloat(min(100, max(0, markerPercent)) / 100)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ForecastPalette.cyan.opacity(0.12))
                    .frame(height: 3)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [ForecastPalette.cyanSoft, ForecastPalette.orange],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: width, height: 3)
                Circle()
                    .fill(ForecastPalette.ink)
                    .frame(width: 7, height: 7)
                    .offset(x: max(0, min(width - 7, x - 3.5)))
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 8)
    }
}

/// One-year price line in the weather-page colors.
private struct StockPriceChart: View {
    let points: [StockPoint]
    let previousClose: Double
    var showsClock: Bool = false

    var body: some View {
        GeometryReader { geo in
            let plot = chartPlot(in: geo.size)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(ForecastPalette.panel.opacity(0.9))
                chartGrid(size: geo.size)
                if plot.line.count > 1 {
                    chartFill(plot)
                    chartLine(plot)
                }
                if let last = plot.line.last {
                    Circle()
                        .fill(ForecastPalette.orange)
                        .frame(width: 7, height: 7)
                        .position(last)
                }
                if plot.line.isEmpty {
                    Text("No prices yet")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ForecastPalette.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let first = points.first, let last = points.last {
                    HStack {
                        Text(labelText(first.time))
                        Spacer(minLength: 0)
                        Text(labelText(last.time))
                    }
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                }
            }
        }
        .overlay(
            Rectangle()
                .stroke(ForecastPalette.line.opacity(0.7), lineWidth: 0.8)
        )
    }

    private func chartGrid(size: CGSize) -> some View {
        Path { path in
            for step in 1..<4 {
                let y = size.height * CGFloat(step) / 4
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(ForecastPalette.cyan.opacity(0.12), lineWidth: 1)
    }

    private func chartLine(_ plot: ChartPlot) -> some View {
        Path { path in
            guard let first = plot.line.first else { return }
            path.move(to: first)
            for point in plot.line.dropFirst() {
                path.addLine(to: point)
            }
        }
        .stroke(ForecastPalette.cyan, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    }

    private func chartFill(_ plot: ChartPlot) -> some View {
        Path { path in
            guard let first = plot.line.first, let last = plot.line.last else { return }
            path.move(to: CGPoint(x: first.x, y: plot.baseline))
            path.addLine(to: first)
            for point in plot.line.dropFirst() {
                path.addLine(to: point)
            }
            path.addLine(to: CGPoint(x: last.x, y: plot.baseline))
            path.closeSubpath()
        }
        .fill(ForecastPalette.cyan.opacity(0.16))
    }

    private func chartPlot(in size: CGSize) -> ChartPlot {
        let prices = points.map(\.price) + (previousClose > 0 ? [previousClose] : [])
        guard let minPrice = prices.min(), let maxPrice = prices.max(), points.count > 0 else {
            return ChartPlot(line: [], baseline: size.height)
        }
        let pad = max(0.01, (maxPrice - minPrice) * 0.08)
        let low = minPrice - pad
        let high = maxPrice + pad
        let span = max(0.0001, high - low)
        let inset: CGFloat = 8
        let width = max(1, size.width - inset * 2)
        let height = max(1, size.height - inset * 2)
        let line = points.enumerated().map { index, point -> CGPoint in
            let x: CGFloat
            if points.count == 1 {
                x = inset + width / 2
            } else {
                x = inset + width * CGFloat(index) / CGFloat(points.count - 1)
            }
            let y = inset + height * CGFloat(1 - ((point.price - low) / span))
            return CGPoint(x: x, y: y)
        }
        let baselinePrice = previousClose > 0 ? previousClose : low
        let baseline = inset + height * CGFloat(1 - ((baselinePrice - low) / span))
        return ChartPlot(line: line, baseline: min(size.height - 2, max(2, baseline)))
    }

    private func labelText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = StockMarketCalendar.timeZone
        formatter.dateFormat = showsClock ? "h:mm a" : "MMM d, yyyy"
        return formatter.string(from: date)
    }
}

private struct ChartPlot {
    var line: [CGPoint]
    var baseline: CGFloat
}
