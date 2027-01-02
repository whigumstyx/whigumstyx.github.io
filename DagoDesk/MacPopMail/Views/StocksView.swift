import SwiftUI

/// Top-tab workspace for saved stock tickers. Each stock has a tab that shows its one-year graph.
struct StocksView: View {
    var isWorkspaceVisible: Bool = true

    @ObservedObject private var board = StockBoard.shared
    @State private var stockTabWidthEaseReady = false
    @State private var collapsingTickers: Set<String> = []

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
            StockMarketStatus(isVisible: isWorkspaceVisible)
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
                            .tabWidthEase(
                                collapsed: collapsingTickers.contains(symbol),
                                animateFromZero: stockTabWidthEaseReady
                            )
                            .zIndex(Double(board.tickers.count - index))
                    }
                }
                .padding(.top, 2)
                .padding(.trailing, 8)
            }
            .scrollClipDisabled()
            .onAppear {
                DispatchQueue.main.async {
                    stockTabWidthEaseReady = true
                }
            }
        }
    }

    private func removeTickerEasing(_ symbol: String) {
        guard !collapsingTickers.contains(symbol) else { return }
        collapsingTickers.insert(symbol)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            board.removeTicker(symbol)
            collapsingTickers.remove(symbol)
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
                removeTickerEasing(symbol)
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
        .folderTabRightShadow()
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
                    showsClock: graphRange == .day,
                    currency: quote.currency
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
        .folderTabRightShadow()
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

/// Price line in the weather-page colors. Hovering shows the price at that point with a light ball.
private struct StockPriceChart: View {
    let points: [StockPoint]
    let previousClose: Double
    var showsClock: Bool = false
    var currency: String = "USD"

    @State private var hoverIndex: Int?

    var body: some View {
        GeometryReader { geo in
            let plot = chartPlot(in: geo.size)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(ForecastPalette.panel.opacity(0.9))
                chartGrid(plot: plot, size: geo.size)
                axisUnits(plot: plot, size: geo.size)
                if plot.line.count > 1 {
                    chartFill(plot)
                    chartLine(plot)
                }
                if let last = plot.line.last, hoverIndex == nil {
                    Circle()
                        .fill(ForecastPalette.orange)
                        .frame(width: 7, height: 7)
                        .position(last)
                }
                if let hoverIndex, points.indices.contains(hoverIndex), plot.line.indices.contains(hoverIndex) {
                    hoverMarker(index: hoverIndex, plot: plot, size: geo.size)
                }
                if plot.line.isEmpty {
                    Text("No prices yet")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ForecastPalette.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoverIndex = nearestIndex(to: location.x, plot: plot)
                case .ended:
                    hoverIndex = nil
                }
            }
            .onChange(of: points) { _, _ in
                hoverIndex = nil
            }
        }
        .overlay(
            Rectangle()
                .stroke(ForecastPalette.line.opacity(0.7), lineWidth: 0.8)
        )
    }

    private func chartGrid(plot: ChartPlot, size: CGSize) -> some View {
        Path { path in
            for tick in plot.ticks {
                path.move(to: CGPoint(x: plot.padLeft, y: tick.y))
                path.addLine(to: CGPoint(x: size.width - plot.padRight, y: tick.y))
            }
        }
        .stroke(ForecastPalette.cyan.opacity(0.12), lineWidth: 1)
    }

    private func axisUnits(plot: ChartPlot, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(plot.ticks.enumerated()), id: \.offset) { _, tick in
                Text(priceLabel(tick.price))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .lineLimit(1)
                    .frame(width: plot.padLeft - 6, alignment: .trailing)
                    .position(x: (plot.padLeft - 4) / 2, y: tick.y)
            }
            Text(currency)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(ForecastPalette.cyanSoft)
                .frame(width: plot.padLeft - 6, alignment: .trailing)
                .position(x: (plot.padLeft - 4) / 2, y: 8)
            if let first = points.first, let last = points.last {
                Text(labelText(first.time))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .position(x: plot.padLeft + 28, y: size.height - 8)
                Text(labelText(last.time))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
                    .position(x: size.width - plot.padRight - 28, y: size.height - 8)
                Text(showsClock ? "Time" : "Date")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ForecastPalette.cyanSoft)
                    .position(x: size.width / 2, y: size.height - 8)
            }
        }
        .allowsHitTesting(false)
    }

    private func hoverMarker(index: Int, plot: ChartPlot, size: CGSize) -> some View {
        let point = plot.line[index]
        let sample = points[index]
        let tipOnLeft = point.x > size.width * 0.62
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: point.x, y: plot.padTop))
                path.addLine(to: CGPoint(x: point.x, y: size.height - plot.padBottom))
            }
            .stroke(ForecastPalette.cyanSoft, lineWidth: 1.2)
            ZStack {
                Circle()
                    .fill(ForecastPalette.cyan.opacity(0.28))
                    .frame(width: 18, height: 18)
                Circle()
                    .stroke(ForecastPalette.cyanSoft, lineWidth: 1.6)
                    .frame(width: 10, height: 10)
                Circle()
                    .fill(Color.white)
                    .frame(width: 4, height: 4)
            }
            .shadow(color: ForecastPalette.cyan.opacity(0.9), radius: 6)
            .position(point)
            VStack(alignment: .leading, spacing: 2) {
                Text(labelText(sample.time))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ForecastPalette.cyanSoft)
                Text(priceLabel(sample.price))
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ForecastPalette.ink)
                Text(currency)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(ForecastPalette.muted)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.86))
            .overlay(
                Rectangle()
                    .stroke(ForecastPalette.cyan, lineWidth: 1)
            )
            .fixedSize()
            .offset(
                x: tipOnLeft ? point.x - 128 : point.x + 12,
                y: max(4, point.y - 52)
            )
        }
        .allowsHitTesting(false)
    }

    private func nearestIndex(to x: CGFloat, plot: ChartPlot) -> Int? {
        guard !plot.line.isEmpty else { return nil }
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, point) in plot.line.enumerated() {
            let distance = abs(point.x - x)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    private func priceLabel(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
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
        let padLeft: CGFloat = 72
        let padRight: CGFloat = 10
        let padTop: CGFloat = 22
        let padBottom: CGFloat = 20
        guard let minPrice = prices.min(), let maxPrice = prices.max(), points.count > 0 else {
            return ChartPlot(line: [], baseline: size.height, ticks: [], padLeft: padLeft, padRight: padRight, padTop: padTop, padBottom: padBottom)
        }
        let pad = max(0.01, (maxPrice - minPrice) * 0.08)
        let low = minPrice - pad
        let high = maxPrice + pad
        let span = max(0.0001, high - low)
        let width = max(1, size.width - padLeft - padRight)
        let height = max(1, size.height - padTop - padBottom)
        let line = points.enumerated().map { index, point -> CGPoint in
            let x: CGFloat
            if points.count == 1 {
                x = padLeft + width / 2
            } else {
                x = padLeft + width * CGFloat(index) / CGFloat(points.count - 1)
            }
            let y = padTop + height * CGFloat(1 - ((point.price - low) / span))
            return CGPoint(x: x, y: y)
        }
        let baselinePrice = previousClose > 0 ? previousClose : low
        let baseline = padTop + height * CGFloat(1 - ((baselinePrice - low) / span))
        let ticks = (0..<4).map { step -> ChartTick in
            let price = high - (span * Double(step) / 3)
            let y = padTop + height * CGFloat(step) / 3
            return ChartTick(price: price, y: y)
        }
        return ChartPlot(
            line: line,
            baseline: min(size.height - padBottom, max(padTop, baseline)),
            ticks: ticks,
            padLeft: padLeft,
            padRight: padRight,
            padTop: padTop,
            padBottom: padBottom
        )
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
    var ticks: [ChartTick]
    var padLeft: CGFloat
    var padRight: CGFloat
    var padTop: CGFloat
    var padBottom: CGFloat
}

private struct ChartTick {
    var price: Double
    var y: CGFloat
}

/// Market status that refreshes once a minute while the Stocks page is shown.
private struct StockMarketStatus: View {
    var isVisible: Bool
    @State private var now = Date()

    var body: some View {
        Text(StockMarketCalendar.statusText(now))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(ForecastPalette.ink)
            .task(id: isVisible) {
                guard isVisible else { return }
                now = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    guard !Task.isCancelled else { return }
                    now = Date()
                }
            }
    }
}
