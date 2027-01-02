import AppKit
import PDFKit
import SwiftUI

/// Draws a spreadsheet chart with Core Graphics, for the grid and for printed pages.
enum SheetChartRenderer {
    static let palette: [NSColor] = [
        NSColor(srgbRed: 0.13, green: 0.45, blue: 0.85, alpha: 1),
        NSColor(srgbRed: 0.93, green: 0.49, blue: 0.13, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.62, blue: 0.30, alpha: 1),
        NSColor(srgbRed: 0.80, green: 0.20, blue: 0.24, alpha: 1),
        NSColor(srgbRed: 0.55, green: 0.30, blue: 0.72, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.60, blue: 0.65, alpha: 1),
        NSColor(srgbRed: 0.85, green: 0.35, blue: 0.60, alpha: 1),
        NSColor(srgbRed: 0.55, green: 0.50, blue: 0.15, alpha: 1)
    ]

    static func color(_ index: Int) -> NSColor { palette[index % palette.count] }

    /// Draws into a context whose origin is the top-left corner of `size`.
    static func draw(_ chart: SheetChart, data: SheetChartData, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        NSColor.white.setFill()
        bounds.fill()
        NSColor(white: 0.72, alpha: 1).setStroke()
        let frame = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        frame.lineWidth = 1
        frame.stroke()

        var top: CGFloat = 10
        if !chart.title.isEmpty {
            SheetPrintText.draw(chart.title, in: CGRect(x: 10, y: top, width: size.width - 20, height: 20),
                                font: .boldSystemFont(ofSize: 14), align: .center)
            top += 26
        }
        guard !data.isEmpty, size.width > 120, size.height > 90 else {
            SheetPrintText.draw("No numbers in \(chart.range.text)", in: CGRect(x: 10, y: size.height / 2 - 8, width: size.width - 20, height: 16),
                                font: .systemFont(ofSize: 11), color: .gray, align: .center)
            return
        }
        let legend = chart.kind == .pie ? data.labels : data.series.map(\.name)
        let legendHeight: CGFloat = legend.count > 1 || chart.kind == .pie ? 22 : 0
        let area = CGRect(x: 12, y: top, width: size.width - 24, height: size.height - top - legendHeight - 10)
        switch chart.kind {
        case .pie: drawPie(data, in: area)
        case .bar: drawBars(data, in: area)
        case .column, .line: drawColumns(data, line: chart.kind == .line, in: area)
        }
        if legendHeight > 0 { drawLegend(legend, in: CGRect(x: 12, y: size.height - legendHeight - 6, width: size.width - 24, height: legendHeight)) }
    }

    private static func scale(_ data: SheetChartData) -> (low: Double, high: Double) {
        let all = data.series.flatMap(\.values)
        let low = min(0, all.min() ?? 0)
        var high = max(0, all.max() ?? 0)
        if high == low { high = low + 1 }
        return (low, high)
    }

    private static func ticks(_ low: Double, _ high: Double) -> [Double] {
        (0...4).map { low + (high - low) * Double($0) / 4 }
    }

    private static func tickLabel(_ value: Double) -> String {
        if abs(value) >= 1_000_000 { return SpreadsheetSession.plainNumber((value / 100_000).rounded() / 10) + "M" }
        if abs(value) >= 10_000 { return SpreadsheetSession.plainNumber((value / 100).rounded() / 10) + "k" }
        return SpreadsheetSession.plainNumber((value * 100).rounded() / 100)
    }

    private static func stroke(_ a: CGPoint, _ b: CGPoint, color: NSColor = NSColor(white: 0.86, alpha: 1)) {
        color.setStroke()
        let path = NSBezierPath()
        path.move(to: a)
        path.line(to: b)
        path.lineWidth = 0.8
        path.stroke()
    }

    private static let axisFont = NSFont.systemFont(ofSize: 9)

    private static func drawColumns(_ data: SheetChartData, line: Bool, in area: CGRect) {
        let (low, high) = scale(data)
        let plot = CGRect(x: area.minX + 40, y: area.minY + 4, width: area.width - 44, height: area.height - 22)
        func y(_ v: Double) -> CGFloat { plot.maxY - CGFloat((v - low) / (high - low)) * plot.height }
        for tick in ticks(low, high) {
            stroke(CGPoint(x: plot.minX, y: y(tick)), CGPoint(x: plot.maxX, y: y(tick)))
            SheetPrintText.draw(tickLabel(tick), in: CGRect(x: area.minX, y: y(tick) - 6, width: 36, height: 12), font: axisFont, color: .darkGray, align: .right)
        }
        let slot = plot.width / CGFloat(data.labels.count)
        let every = max(1, Int(ceil(48 / max(slot, 1))))
        for (index, label) in data.labels.enumerated() where index % every == 0 {
            let width = slot * CGFloat(every)
            let mid = plot.minX + slot * (CGFloat(index) + 0.5)
            SheetPrintText.draw(label, in: CGRect(x: mid - width / 2, y: plot.maxY + 4, width: width, height: 12), font: axisFont, color: .darkGray, align: .center)
        }
        for (s, series) in data.series.enumerated() {
            let tint = color(s)
            tint.set()
            if line {
                let path = NSBezierPath()
                for (i, v) in series.values.enumerated() {
                    let p = CGPoint(x: plot.minX + slot * (CGFloat(i) + 0.5), y: y(v))
                    if i == 0 { path.move(to: p) } else { path.line(to: p) }
                    NSBezierPath(ovalIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)).fill()
                }
                path.lineWidth = 2
                path.stroke()
            } else {
                let group = slot * 0.72
                let bar = group / CGFloat(data.series.count)
                for (i, v) in series.values.enumerated() {
                    let x = plot.minX + slot * CGFloat(i) + (slot - group) / 2 + bar * CGFloat(s)
                    let top = min(y(v), y(0))
                    CGRect(x: x, y: top, width: max(bar - 1, 0.5), height: abs(y(v) - y(0))).fill()
                }
            }
        }
        stroke(CGPoint(x: plot.minX, y: y(0)), CGPoint(x: plot.maxX, y: y(0)), color: .gray)
    }

    private static func drawBars(_ data: SheetChartData, in area: CGRect) {
        let (low, high) = scale(data)
        let gutter = min(90, area.width * 0.25)
        let plot = CGRect(x: area.minX + gutter, y: area.minY + 2, width: area.width - gutter - 14, height: area.height - 18)
        func x(_ v: Double) -> CGFloat { plot.minX + CGFloat((v - low) / (high - low)) * plot.width }
        for tick in ticks(low, high) {
            stroke(CGPoint(x: x(tick), y: plot.minY), CGPoint(x: x(tick), y: plot.maxY))
            SheetPrintText.draw(tickLabel(tick), in: CGRect(x: x(tick) - 20, y: plot.maxY + 3, width: 40, height: 12), font: axisFont, color: .darkGray, align: .center)
        }
        let slot = plot.height / CGFloat(data.labels.count)
        let every = max(1, Int(ceil(12 / max(slot, 1))))
        for (index, label) in data.labels.enumerated() where index % every == 0 {
            let mid = plot.minY + slot * (CGFloat(index) + 0.5)
            SheetPrintText.draw(label, in: CGRect(x: area.minX, y: mid - 6, width: gutter - 5, height: 12), font: axisFont, color: .darkGray, align: .right)
        }
        let group = slot * 0.72
        let bar = group / CGFloat(data.series.count)
        for (s, series) in data.series.enumerated() {
            color(s).setFill()
            for (i, v) in series.values.enumerated() {
                let top = plot.minY + slot * CGFloat(i) + (slot - group) / 2 + bar * CGFloat(s)
                CGRect(x: min(x(v), x(0)), y: top, width: abs(x(v) - x(0)), height: max(bar - 1, 0.5)).fill()
            }
        }
        stroke(CGPoint(x: x(0), y: plot.minY), CGPoint(x: x(0), y: plot.maxY), color: .gray)
    }

    private static func drawPie(_ data: SheetChartData, in area: CGRect) {
        let values = (data.series.first?.values ?? []).map { max($0, 0) }
        let total = values.reduce(0, +)
        let radius = min(area.width, area.height) / 2 - 4
        let center = CGPoint(x: area.midX, y: area.midY)
        guard total > 0, radius > 0 else { return }
        var angle: CGFloat = -90
        for (index, value) in values.enumerated() where value > 0 {
            let sweep = CGFloat(value / total) * 360
            let path = NSBezierPath()
            path.move(to: center)
            path.appendArc(withCenter: center, radius: radius, startAngle: angle, endAngle: angle + sweep, clockwise: false)
            path.close()
            color(index).setFill()
            path.fill()
            NSColor.white.setStroke()
            path.lineWidth = 1
            path.stroke()
            if sweep > 18 {
                let mid = (angle + sweep / 2) * .pi / 180
                let p = CGPoint(x: center.x + cos(mid) * radius * 0.65, y: center.y + sin(mid) * radius * 0.65)
                SheetPrintText.draw("\(Int((value / total * 100).rounded()))%", in: CGRect(x: p.x - 20, y: p.y - 6, width: 40, height: 12),
                                    font: .boldSystemFont(ofSize: 9), color: .white, align: .center)
            }
            angle += sweep
        }
    }

    private static func drawLegend(_ names: [String], in rect: CGRect) {
        var x = rect.minX
        for (index, name) in names.enumerated() {
            let width = min(110, (name as NSString).size(withAttributes: [.font: axisFont]).width + 4)
            guard x + width + 14 <= rect.maxX else { break }
            color(index).setFill()
            CGRect(x: x, y: rect.midY - 4, width: 8, height: 8).fill()
            SheetPrintText.draw(name, in: CGRect(x: x + 11, y: rect.midY - 6, width: width, height: 12), font: axisFont, color: .darkGray)
            x += width + 22
        }
    }
}

enum SheetPrintText {
    static func draw(_ text: String, in rect: CGRect, font: NSFont, color: NSColor = .black, align: NSTextAlignment = .left) {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byClipping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let height = ceil(font.ascender - font.descender + font.leading)
        let target = CGRect(x: rect.minX, y: rect.minY + max(0, (rect.height - height) / 2), width: rect.width, height: height + 1)
        (text as NSString).draw(with: target, options: [.usesLineFragmentOrigin], attributes: attributes)
    }
}

/// Shows a chart on the grid.
struct SheetChartCanvas: NSViewRepresentable {
    var chart: SheetChart
    var data: SheetChartData

    func makeNSView(context: Context) -> SheetChartCanvasView { SheetChartCanvasView() }

    func updateNSView(_ view: SheetChartCanvasView, context: Context) {
        view.chart = chart
        view.data = data
        view.needsDisplay = true
    }
}

final class SheetChartCanvasView: NSView {
    var chart: SheetChart?
    var data = SheetChartData()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let chart else { return }
        SheetChartRenderer.draw(chart, data: data, size: bounds.size)
    }
}

/// Fills the header and footer fields for one page.
extension SheetPageText {
    func filled(page: Int, pages: Int, title: String, sheet: String, now: Date) -> SheetPageText {
        func fill(_ text: String) -> String {
            text.replacingOccurrences(of: "{pages}", with: String(pages))
                .replacingOccurrences(of: "{page}", with: String(page))
                .replacingOccurrences(of: "{title}", with: title)
                .replacingOccurrences(of: "{sheet}", with: sheet)
                .replacingOccurrences(of: "{date}", with: now.formatted(date: .numeric, time: .omitted))
                .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
        }
        return SheetPageText(left: fill(left), center: fill(center), right: fill(right))
    }
}

extension SpreadsheetSession {
    /// Rows and columns that print: the print area, or the part of the sheet in use.
    func printLines() -> (rows: [Int], columns: [Int]) {
        let range: SheetRange
        if let area = extras.printArea {
            range = area
        } else if let used = usedRange {
            range = SheetRange(minRow: 0, maxRow: used.maxRow, minColumn: 0, maxColumn: used.maxColumn)
        } else {
            return ([], [])
        }
        let rows = range.rows.filter { $0 < rowCount && !isRowHidden($0) }
        let columns = range.columns.filter { $0 < columnCount && !isColumnHidden($0) }
        return (rows, columns)
    }

    /// The PDF that Print, Print Preview, and Export Directly as PDF all use.
    func sheetPDFData() -> Data {
        finishBandEdit()
        commitFormula()
        let page = CGRect(x: 0, y: 0, width: 792, height: 612)
        let margin: CGFloat = 32
        let bandHeight: CGFloat = 22
        let bands = extras.bands
        let body = CGRect(
            x: margin,
            y: margin + (bands.header.isEmpty ? 0 : bandHeight),
            width: page.width - margin * 2,
            height: page.height - margin * 2 - (bands.header.isEmpty ? 0 : bandHeight) - (bands.footer.isEmpty ? 0 : bandHeight)
        )

        let (rows, columns) = printLines()
        let headerWidth: CGFloat = 30
        let headerHeight: CGFloat = 16
        let widths = columns.map { columnWidths[$0] ?? 88 }
        let heights = rows.map { baseRowHeight($0) * 0.8 }
        let natural = widths.reduce(0, +)
        let fit = natural > 0 ? min(1, (body.width - headerWidth) / natural) : 1

        var chunks: [[Int]] = []
        var current: [Int] = []
        var used: CGFloat = headerHeight
        for (index, height) in heights.enumerated() {
            let h = height * fit
            if !current.isEmpty, used + h > body.height {
                chunks.append(current)
                current = []
                used = headerHeight
            }
            current.append(index)
            used += h
        }
        if !current.isEmpty { chunks.append(current) }
        let gridPages = columns.isEmpty ? [] : chunks
        let charts = extras.printArea == nil ? extras.charts : []
        let total = max(1, gridPages.count + charts.count)
        let now = Date()
        let title = (fileName as NSString).deletingPathExtension

        let data = NSMutableData()
        var media = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return Data() }

        for number in 0..<total {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

            if !bands.header.isEmpty {
                drawBand(bands.header.filled(page: number + 1, pages: total, title: title, sheet: currentSheetName, now: now),
                         in: CGRect(x: margin, y: margin - 8, width: body.width, height: 14))
            }
            if !bands.footer.isEmpty {
                drawBand(bands.footer.filled(page: number + 1, pages: total, title: title, sheet: currentSheetName, now: now),
                         in: CGRect(x: margin, y: page.height - margin - 6, width: body.width, height: 14))
            }

            if number < gridPages.count {
                context.saveGState()
                context.translateBy(x: body.minX, y: body.minY)
                context.scaleBy(x: fit, y: fit)
                let font = NSFont.systemFont(ofSize: 9)
                drawGridHeader("", CGRect(x: 0, y: 0, width: headerWidth, height: headerHeight / fit), font: font)
                var x = headerWidth
                for (i, column) in columns.enumerated() {
                    drawGridHeader(Self.columnName(column), CGRect(x: x, y: 0, width: widths[i], height: headerHeight / fit), font: font)
                    x += widths[i]
                }
                var y = headerHeight / fit
                for index in gridPages[number] {
                    let h = heights[index]
                    drawGridHeader("\(rows[index] + 1)", CGRect(x: 0, y: y, width: headerWidth, height: h), font: font)
                    x = headerWidth
                    for (i, column) in columns.enumerated() {
                        drawPrintCell(row: rows[index], column: column, in: CGRect(x: x, y: y, width: widths[i], height: h))
                        x += widths[i]
                    }
                    y += h
                }
                context.restoreGState()
            } else if number - gridPages.count < charts.count {
                let chart = charts[number - gridPages.count]
                let size = CGSize(width: min(body.width, max(chart.width, 560)), height: min(body.height, max(chart.height, 360)))
                context.saveGState()
                context.translateBy(x: body.midX - size.width / 2, y: body.midY - size.height / 2)
                SheetChartRenderer.draw(chart, data: chartData(chart), size: size)
                context.restoreGState()
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func drawBand(_ text: SheetPageText, in rect: CGRect) {
        let font = NSFont.systemFont(ofSize: 9)
        let third = rect.width / 3
        SheetPrintText.draw(text.left, in: CGRect(x: rect.minX, y: rect.minY, width: third, height: rect.height), font: font)
        SheetPrintText.draw(text.center, in: CGRect(x: rect.minX + third, y: rect.minY, width: third, height: rect.height), font: font, align: .center)
        SheetPrintText.draw(text.right, in: CGRect(x: rect.minX + third * 2, y: rect.minY, width: third, height: rect.height), font: font, align: .right)
    }

    private func drawGridHeader(_ text: String, _ rect: CGRect, font: NSFont) {
        NSColor(white: 0.93, alpha: 1).setFill()
        rect.fill()
        strokeRect(rect, color: NSColor(white: 0.6, alpha: 1), width: 0.4)
        SheetPrintText.draw(text, in: rect.insetBy(dx: 2, dy: 0), font: font, color: .darkGray, align: .center)
    }

    private func strokeRect(_ rect: CGRect, color: NSColor, width: CGFloat) {
        color.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = width
        path.stroke()
    }

    private func drawPrintCell(row: Int, column: Int, in rect: CGRect) {
        let look = style(row: row, column: column)
        if let fill = SpreadsheetCellStyle.color(from: look.fillColorHex) {
            NSColor(fill).setFill()
            rect.fill()
        }
        strokeRect(rect, color: look.bordered ? .black : NSColor(white: 0.7, alpha: 1), width: look.bordered ? 1 : 0.3)
        let text = display(row: row, column: column)
        guard !text.isEmpty else { return }
        let size = CGFloat(look.fontSize) * 0.8
        var font = NSFont(name: look.fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        if look.bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if look.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        var color = SpreadsheetCellStyle.color(from: look.textColorHex).map { NSColor($0) } ?? .black
        if hyperlink(row: row, column: column) != nil { color = NSColor(srgbRed: 0.05, green: 0.35, blue: 0.8, alpha: 1) }
        let align: NSTextAlignment = look.alignmentRaw == "center" ? .center : (look.alignmentRaw == "trailing" ? .right : .left)
        SheetPrintText.draw(text, in: rect.insetBy(dx: 3, dy: 0), font: font, color: color, align: align)
    }

    func printPDF(_ data: Data) {
        guard let document = PDFDocument(data: data) else {
            setStatus("Could not prepare this sheet for printing.", error: true)
            return
        }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = .landscape
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else {
            setStatus("Could not prepare this sheet for printing.", error: true)
            return
        }
        operation.jobTitle = fileName
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    func printSheet() {
        printPDF(sheetPDFData())
    }
}
