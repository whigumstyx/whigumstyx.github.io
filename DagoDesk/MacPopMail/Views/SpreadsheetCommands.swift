import AppKit
import SwiftUI

/// A block of cells on one sheet.
struct SheetRange: Codable, Equatable {
    var minRow: Int
    var maxRow: Int
    var minColumn: Int
    var maxColumn: Int

    var rowCount: Int { maxRow - minRow + 1 }
    var columnCount: Int { maxColumn - minColumn + 1 }
    var rows: ClosedRange<Int> { minRow...max(minRow, maxRow) }
    var columns: ClosedRange<Int> { minColumn...max(minColumn, maxColumn) }
    var isSingleCell: Bool { minRow == maxRow && minColumn == maxColumn }

    var text: String {
        let start = SpreadsheetSession.address(row: minRow, column: minColumn)
        if isSingleCell { return start }
        return start + ":" + SpreadsheetSession.address(row: maxRow, column: maxColumn)
    }

    func contains(row: Int, column: Int) -> Bool {
        row >= minRow && row <= maxRow && column >= minColumn && column <= maxColumn
    }

    static func parse(_ raw: String) -> SheetRange? {
        let cleaned = raw.replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces).uppercased()
        let parts = cleaned.split(separator: ":").map(String.init)
        guard parts.count == 1 || parts.count == 2, let first = SpreadsheetSession.parseAddress(parts[0]) else { return nil }
        let second = parts.count == 2 ? SpreadsheetSession.parseAddress(parts[1]) : first
        guard let last = second, max(first.row, last.row) < 20_000, max(first.column, last.column) < 500 else { return nil }
        return SheetRange(
            minRow: min(first.row, last.row),
            maxRow: max(first.row, last.row),
            minColumn: min(first.column, last.column),
            maxColumn: max(first.column, last.column)
        )
    }

    /// Moves this range with inserted or deleted rows or columns. Nil when the whole range was deleted.
    func shifted(rowsOnAxis: Bool, startingAt start: Int, by delta: Int) -> SheetRange? {
        var next = self
        var low = rowsOnAxis ? minRow : minColumn
        var high = rowsOnAxis ? maxRow : maxColumn
        if delta > 0 {
            if low >= start { low += delta }
            if high >= start { high += delta }
        } else {
            let deleteFrom = start + delta
            func move(_ index: Int, isEnd: Bool) -> Int {
                if index >= start { return index + delta }
                if index >= deleteFrom { return isEnd ? deleteFrom - 1 : deleteFrom }
                return index
            }
            low = move(low, isEnd: false)
            high = move(high, isEnd: true)
            if high < low { return nil }
        }
        if rowsOnAxis {
            next.minRow = low
            next.maxRow = high
        } else {
            next.minColumn = low
            next.maxColumn = high
        }
        return next
    }
}

enum SheetChartKind: String, Codable, CaseIterable, Identifiable {
    case column = "Column"
    case bar = "Bar"
    case line = "Line"
    case pie = "Pie"
    var id: String { rawValue }
}

struct SheetChart: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind = SheetChartKind.column
    var title = ""
    var range: SheetRange
    var headerRow = true
    var labelColumn = true
    var x: Double = 80
    var y: Double = 60
    var width: Double = 380
    var height: Double = 250
}

struct SheetPageText: Codable, Equatable {
    var left = ""
    var center = ""
    var right = ""
    var isEmpty: Bool {
        [left, center, right].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

struct SheetPageBands: Codable, Equatable {
    var header = SheetPageText()
    var footer = SheetPageText()
    var isEmpty: Bool { header.isEmpty && footer.isEmpty }
}

struct SheetAutoFilter: Codable, Equatable {
    var range: SheetRange
    /// Values hidden in each column.
    var hidden: [String: [String]] = [:]
}

/// Rows above and columns left of this point stay in place while the rest scrolls.
struct SheetPaneSplit: Codable, Equatable {
    var row: Int
    var column: Int
}

/// Document data added by the spreadsheet toolbar commands.
struct SheetExtras: Codable, Equatable {
    var hyperlinks: [String: String] = [:]
    var charts: [SheetChart] = []
    var printArea: SheetRange?
    var bands = SheetPageBands()
    var filter: SheetAutoFilter?
    var freeze: SheetPaneSplit?
    var split: SheetPaneSplit?
    var hiddenRows: [Int] = []
    var hiddenColumns: [Int] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hyperlinks = try c.decodeIfPresent([String: String].self, forKey: .hyperlinks) ?? [:]
        charts = try c.decodeIfPresent([SheetChart].self, forKey: .charts) ?? []
        printArea = try c.decodeIfPresent(SheetRange.self, forKey: .printArea)
        bands = try c.decodeIfPresent(SheetPageBands.self, forKey: .bands) ?? SheetPageBands()
        filter = try c.decodeIfPresent(SheetAutoFilter.self, forKey: .filter)
        freeze = try c.decodeIfPresent(SheetPaneSplit.self, forKey: .freeze)
        split = try c.decodeIfPresent(SheetPaneSplit.self, forKey: .split)
        hiddenRows = try c.decodeIfPresent([Int].self, forKey: .hiddenRows) ?? []
        hiddenColumns = try c.decodeIfPresent([Int].self, forKey: .hiddenColumns) ?? []
    }

    var isEmpty: Bool { self == SheetExtras() }

    mutating func shift(rowsOnAxis: Bool, startingAt start: Int, by delta: Int) {
        var links: [String: String] = [:]
        for (key, link) in hyperlinks {
            guard let cell = SpreadsheetSession.parseAddress(key) else { continue }
            let index = rowsOnAxis ? cell.row : cell.column
            let moved = index >= start ? index + delta : index
            guard moved >= 0 else { continue }
            let address = rowsOnAxis
                ? SpreadsheetSession.address(row: moved, column: cell.column)
                : SpreadsheetSession.address(row: cell.row, column: moved)
            links[address] = link
        }
        hyperlinks = links
        func moved(_ list: [Int]) -> [Int] {
            list.map { $0 >= start ? $0 + delta : $0 }.filter { $0 >= 0 }.sorted()
        }
        func movedSplit(_ value: SheetPaneSplit?) -> SheetPaneSplit? {
            guard var value else { return nil }
            let index = rowsOnAxis ? value.row : value.column
            if index > 0, index >= start || (delta < 0 && index > start + delta) {
                let next = index >= start ? index + delta : start + delta
                if rowsOnAxis { value.row = next } else { value.column = next }
            }
            return value.row == 0 && value.column == 0 ? nil : value
        }
        if rowsOnAxis { hiddenRows = moved(hiddenRows) } else { hiddenColumns = moved(hiddenColumns) }
        freeze = movedSplit(freeze)
        split = movedSplit(split)
        printArea = printArea?.shifted(rowsOnAxis: rowsOnAxis, startingAt: start, by: delta)
        charts = charts.map { chart in
            var next = chart
            if let range = chart.range.shifted(rowsOnAxis: rowsOnAxis, startingAt: start, by: delta) { next.range = range }
            return next
        }
        if var current = filter {
            if let range = current.range.shifted(rowsOnAxis: rowsOnAxis, startingAt: start, by: delta) {
                current.range = range
                if !rowsOnAxis {
                    var next: [String: [String]] = [:]
                    for (key, list) in current.hidden {
                        guard let column = Int(key) else { continue }
                        let to = column >= start ? column + delta : column
                        if to >= 0 { next[String(to)] = list }
                    }
                    current.hidden = next
                }
                filter = current
            } else {
                filter = nil
            }
        }
    }
}

enum SheetDialog: Identifiable, Equatable {
    case printPreview
    case spelling
    case sort(SheetRange)
    case chart(SheetChart, isNew: Bool)
    case pivot(SheetRange)
    case symbol
    case hyperlink
    case headerFooter
    case printArea
    case lineSize(rows: Bool)

    var id: String {
        switch self {
        case .printPreview: return "printPreview"
        case .spelling: return "spelling"
        case .sort: return "sort"
        case .chart(let chart, _): return "chart-\(chart.id)"
        case .pivot: return "pivot"
        case .symbol: return "symbol"
        case .hyperlink: return "hyperlink"
        case .headerFooter: return "headerFooter"
        case .printArea: return "printArea"
        case .lineSize(let rows): return rows ? "rowSize" : "columnSize"
        }
    }
}

struct SheetSortKey: Equatable {
    var column: Int
    var ascending = true
}

enum SheetAggregate: String, CaseIterable, Identifiable {
    case sum = "Sum"
    case count = "Count"
    case average = "Average"
    case min = "Min"
    case max = "Max"
    var id: String { rawValue }

    func value(of entries: [String]) -> Double? {
        if self == .count { return Double(entries.filter { !$0.isEmpty }.count) }
        let numbers = entries.compactMap(SpreadsheetSession.number(in:))
        guard !numbers.isEmpty else { return nil }
        switch self {
        case .sum, .count: return numbers.reduce(0, +)
        case .average: return numbers.reduce(0, +) / Double(numbers.count)
        case .min: return numbers.min()
        case .max: return numbers.max()
        }
    }
}

struct SheetChartSeries {
    var name: String
    var values: [Double]
}

struct SheetChartData {
    var labels: [String] = []
    var series: [SheetChartSeries] = []
    var isEmpty: Bool { series.isEmpty || labels.isEmpty }
}

extension SpreadsheetSession {
    nonisolated static func number(in text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let value = Double(trimmed) { return value.isFinite ? value : nil }
        var cleaned = trimmed.replacingOccurrences(of: ",", with: "")
        let percent = cleaned.hasSuffix("%")
        if percent { cleaned.removeLast() }
        if let first = cleaned.first, "$€£¥".contains(first) { cleaned.removeFirst() }
        if cleaned.hasPrefix("-$") { cleaned = "-" + cleaned.dropFirst(2) }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return percent ? value / 100 : value
    }

    nonisolated static func plainNumber(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value.rounded() == value, abs(value) < 1e15 { return String(Int(value)) }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    var selectionRange: SheetRange {
        let b = selectionBounds
        return SheetRange(minRow: b.minRow, maxRow: b.maxRow, minColumn: b.minColumn, maxColumn: b.maxColumn)
    }

    func selectRange(_ range: SheetRange) {
        commitFormula()
        selectedRow = range.minRow
        selectedColumn = range.minColumn
        selectionEndRow = range.maxRow
        selectionEndColumn = range.maxColumn
        selectionKind = range.isSingleCell ? .cell : .range
        formulaText = values[selectedAddress] ?? ""
    }

    /// Shift-click stretches the selection from the current cell to this one.
    func extendSelection(toRow row: Int, column: Int) {
        commitFormula()
        selectedImageID = nil
        selectionEndRow = row
        selectionEndColumn = column
        selectionKind = row == selectedRow && column == selectedColumn ? .cell : .range
        formulaText = values[selectedAddress] ?? ""
    }

    func begin(_ dialog: SheetDialog) {
        finishBandEdit()
        commitFormula()
        self.dialog = dialog
    }

    func changeExtras(_ change: (inout SheetExtras) -> Void) {
        commitFormula()
        var next = extras
        change(&next)
        guard next != extras else { return }
        recordUndo()
        extras = next
        isDirty = true
    }

    // MARK: Data regions

    func isFilled(row: Int, column: Int) -> Bool {
        !(values[Self.address(row: row, column: column)] ?? "").isEmpty
    }

    /// The unformatted result of a cell.
    func cellValue(row: Int, column: Int) -> String {
        let raw = rawText(row: row, column: column)
        return raw.hasPrefix("=") ? evaluate(String(raw.dropFirst()), visiting: []) : raw
    }

    var usedRange: SheetRange? {
        let cells = values.filter { !$0.value.isEmpty }.keys.compactMap(Self.parseAddress)
        guard let first = cells.first else { return nil }
        var range = SheetRange(minRow: first.row, maxRow: first.row, minColumn: first.column, maxColumn: first.column)
        for cell in cells {
            range.minRow = min(range.minRow, cell.row)
            range.maxRow = max(range.maxRow, cell.row)
            range.minColumn = min(range.minColumn, cell.column)
            range.maxColumn = max(range.maxColumn, cell.column)
        }
        return range
    }

    /// The connected block of data around a cell.
    func region(aroundRow row: Int, column: Int) -> SheetRange {
        var range = SheetRange(minRow: row, maxRow: row, minColumn: column, maxColumn: column)
        func rowHas(_ r: Int) -> Bool {
            guard r >= 0, r < rowCount else { return false }
            let low = max(range.minColumn - 1, 0)
            let high = min(range.maxColumn + 1, columnCount - 1)
            return (low...high).contains { isFilled(row: r, column: $0) }
        }
        func columnHas(_ c: Int) -> Bool {
            guard c >= 0, c < columnCount else { return false }
            let low = max(range.minRow - 1, 0)
            let high = min(range.maxRow + 1, rowCount - 1)
            return (low...high).contains { isFilled(row: $0, column: c) }
        }
        var grew = true
        while grew {
            grew = false
            if rowHas(range.minRow - 1) { range.minRow -= 1; grew = true }
            if rowHas(range.maxRow + 1) { range.maxRow += 1; grew = true }
            if columnHas(range.minColumn - 1) { range.minColumn -= 1; grew = true }
            if columnHas(range.maxColumn + 1) { range.maxColumn += 1; grew = true }
        }
        return range
    }

    /// The selected block, or the data around the selected cell.
    func dataRange() -> SheetRange? {
        let selection = selectionRange
        if selectionKind == .range, !selection.isSingleCell { return selection }
        if let filter = extras.filter, filter.range.contains(row: selectedRow, column: selectedColumn) {
            return filter.range
        }
        if selectionKind == .cell || selectionKind == .range {
            let around = region(aroundRow: selectedRow, column: selectedColumn)
            if !around.isSingleCell || isFilled(row: selectedRow, column: selectedColumn) { return around }
        }
        guard let used = usedRange else { return nil }
        if selectionKind == .row {
            return SheetRange(minRow: selection.minRow, maxRow: selection.maxRow, minColumn: used.minColumn, maxColumn: used.maxColumn)
        }
        return used
    }

    func looksLikeHeader(_ range: SheetRange) -> Bool {
        if let filter = extras.filter, filter.range.minRow == range.minRow { return true }
        guard range.rowCount > 1 else { return false }
        let header = range.columns.map { cellValue(row: range.minRow, column: $0) }
        guard header.allSatisfy({ Self.number(in: $0) == nil }), header.contains(where: { !$0.isEmpty }) else { return false }
        for column in range.columns {
            let below = cellValue(row: range.minRow + 1, column: column)
            if !header[column - range.minColumn].isEmpty, Self.number(in: below) != nil { return true }
            let top = style(row: range.minRow, column: column)
            let under = style(row: range.minRow + 1, column: column)
            if top.bold && !under.bold { return true }
        }
        return false
    }

    func fieldName(column: Int, in range: SheetRange, usesHeader: Bool = true) -> String {
        let title = usesHeader ? display(row: range.minRow, column: column).trimmingCharacters(in: .whitespaces) : ""
        return title.isEmpty ? "Column \(Self.columnName(column))" : title
    }

    // MARK: Find and Replace

    func replaceCurrent(_ query: String, with replacement: String, matchCase: Bool) {
        commitFormula()
        guard !query.isEmpty else { return }
        let key = selectedAddress
        let raw = values[key] ?? ""
        let options: String.CompareOptions = matchCase ? [] : [.caseInsensitive]
        if raw.range(of: query, options: options) != nil {
            recordUndo()
            setRaw(raw.replacingOccurrences(of: query, with: replacement, options: options), at: key)
            isDirty = true
            formulaText = values[key] ?? ""
        }
        find(query, matchCase: matchCase)
    }

    func replaceAll(_ query: String, with replacement: String, matchCase: Bool) {
        commitFormula()
        guard !query.isEmpty else { return }
        let options: String.CompareOptions = matchCase ? [] : [.caseInsensitive]
        let keys = values.filter { $0.value.range(of: query, options: options) != nil }.map(\.key)
        guard !keys.isEmpty else {
            setStatus("No cell contains \(query).", error: true)
            return
        }
        recordUndo()
        for key in keys {
            setRaw((values[key] ?? "").replacingOccurrences(of: query, with: replacement, options: options), at: key)
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Replaced \(query) in \(keys.count) \(keys.count == 1 ? "cell" : "cells").", error: false)
    }

    func setRaw(_ text: String, at key: String) {
        if text.isEmpty { values.removeValue(forKey: key) } else { values[key] = text }
    }

    func writeCell(_ text: String, row: Int, column: Int) {
        commitFormula()
        let key = Self.address(row: row, column: column)
        guard (values[key] ?? "") != text else { return }
        recordUndo()
        setRaw(text, at: key)
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
    }

    func reveal(row: Int, column: Int) {
        formatPainterActive = false
        select(row: row, column: column)
        revealToken += 1
    }

    /// Text cells in reading order, starting at the selection.
    func spellingCells() -> [(row: Int, column: Int)] {
        let selection = selectionRange
        let limited = selectionKind != .cell && !selection.isSingleCell
        let cells = values.keys.compactMap(Self.parseAddress)
            .filter { !limited || selection.contains(row: $0.row, column: $0.column) }
            .sorted { ($0.row, $0.column) < ($1.row, $1.column) }
        let start = (selectedRow, selectedColumn)
        return cells.filter { ($0.row, $0.column) >= start } + cells.filter { ($0.row, $0.column) < start }
    }

    // MARK: Rows and columns

    var selectedRowSpan: ClosedRange<Int> {
        let b = selectionBounds
        if selectionKind == .column { return selectedRow...selectedRow }
        return b.minRow...b.maxRow
    }

    var selectedColumnSpan: ClosedRange<Int> {
        let b = selectionBounds
        if selectionKind == .row { return selectedColumn...selectedColumn }
        return b.minColumn...b.maxColumn
    }

    func insertRows(below: Bool) {
        commitFormula()
        let span = selectedRowSpan
        let count = span.count
        recordUndo()
        let start = below ? span.upperBound + 1 : span.lowerBound
        shiftRows(startingAt: start, by: count)
        rowCount += count
        if below {
            selectedRow = start
            selectionEndRow = selectionKind == .row || selectionKind == .range ? start + count - 1 : selectionEndRow
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Inserted \(count) \(count == 1 ? "row" : "rows") \(below ? "below" : "above").", error: false)
    }

    func insertColumns(after: Bool) {
        commitFormula()
        let span = selectedColumnSpan
        let count = span.count
        recordUndo()
        let start = after ? span.upperBound + 1 : span.lowerBound
        shiftColumns(startingAt: start, by: count)
        columnCount += count
        if after {
            selectedColumn = start
            if selectionKind != .row { selectionEndColumn = selectionKind == .range ? start + count - 1 : start }
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Inserted \(count) \(count == 1 ? "column" : "columns") \(after ? "after" : "before").", error: false)
    }

    func deleteSelectedColumns() {
        commitFormula()
        let span = selectedColumnSpan
        guard columnCount > span.count else {
            setStatus("A sheet needs at least one column.", error: true)
            return
        }
        recordUndo()
        for column in span.reversed() {
            clearColumn(column)
            columnWidths.removeValue(forKey: column)
            shiftColumns(startingAt: column + 1, by: -1)
            columnCount -= 1
        }
        selectedColumn = min(span.lowerBound, columnCount - 1)
        selectionEndColumn = selectedColumn
        if selectionKind == .range { selectionKind = .cell; selectionEndRow = selectedRow }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
    }

    func lineSize(rows: Bool) -> Double {
        if rows { return Double(rowHeights[selectedRow] ?? baseRowHeight(selectedRow)) }
        return Double(columnWidths[selectedColumn] ?? 88)
    }

    func setLineSize(_ size: Double?, rows: Bool) {
        commitFormula()
        recordUndo()
        if rows {
            for row in selectedRowSpan { rowHeights[row] = size.map { CGFloat(min(max($0, 16), 400)) } }
        } else {
            for column in selectedColumnSpan { columnWidths[column] = size.map { CGFloat(min(max($0, 36), 800)) } }
        }
        isDirty = true
    }

    func fitLineSize(rows: Bool) {
        commitFormula()
        recordUndo()
        if rows {
            for row in selectedRowSpan {
                var tallest: CGFloat = 24
                for column in 0..<columnCount where isFilled(row: row, column: column) {
                    let look = style(row: row, column: column)
                    let lines = display(row: row, column: column).split(separator: "\n").count
                    let wanted = CGFloat(look.fontSize) * 1.35 * CGFloat(max(lines, 1)) + 8
                    tallest = max(tallest, look.wrap ? max(wanted, 40) : wanted)
                }
                rowHeights[row] = min(tallest, 400)
            }
        } else {
            for column in selectedColumnSpan {
                var widest: CGFloat = 36
                for row in 0..<rowCount where isFilled(row: row, column: column) {
                    let look = style(row: row, column: column)
                    let base = NSFont(name: look.fontName, size: look.fontSize) ?? NSFont.systemFont(ofSize: look.fontSize)
                    let font = look.bold ? NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) : base
                    let width = (display(row: row, column: column) as NSString).size(withAttributes: [.font: font]).width
                    widest = max(widest, ceil(width) + 16)
                }
                columnWidths[column] = min(widest, 800)
            }
        }
        isDirty = true
    }

    func hideLines(rows: Bool) {
        let span = Set(rows ? selectedRowSpan : selectedColumnSpan)
        let total = rows ? rowCount : columnCount
        let existing = Set(rows ? extras.hiddenRows : extras.hiddenColumns)
        let next = existing.union(span)
        guard let visible = (0..<total).first(where: { !next.contains($0) && $0 > (span.max() ?? 0) })
                ?? (0..<total).last(where: { !next.contains($0) }) else {
            setStatus("At least one \(rows ? "row" : "column") has to stay visible.", error: true)
            return
        }
        changeExtras { if rows { $0.hiddenRows = next.sorted() } else { $0.hiddenColumns = next.sorted() } }
        formatPainterActive = false
        select(row: rows ? visible : selectedRow, column: rows ? selectedColumn : visible)
        setStatus("Hid \(span.count) \(rows ? "row" : "column")\(span.count == 1 ? "" : "s"). Choose Show to bring them back.", error: false)
    }

    func showLines(rows: Bool) {
        let span = rows ? selectedRowSpan : selectedColumnSpan
        let hidden = rows ? extras.hiddenRows : extras.hiddenColumns
        let inside = hidden.filter { span.contains($0) }
        let shown = Set(inside.isEmpty ? hidden : inside)
        changeExtras {
            if rows { $0.hiddenRows.removeAll { shown.contains($0) } } else { $0.hiddenColumns.removeAll { shown.contains($0) } }
        }
    }

    // MARK: Sort

    func sortSelectedColumn(ascending: Bool) {
        commitFormula()
        guard let range = dataRange() else {
            setStatus("There is nothing to sort.", error: true)
            return
        }
        let column = min(max(selectedColumn, range.minColumn), range.maxColumn)
        sort(range, keys: [SheetSortKey(column: column, ascending: ascending)], hasHeader: looksLikeHeader(range))
    }

    func beginSort() {
        commitFormula()
        guard let range = dataRange(), range.rowCount > 1 else {
            setStatus("Select a range with at least two rows to sort.", error: true)
            return
        }
        dialog = .sort(range)
    }

    func sort(_ range: SheetRange, keys: [SheetSortKey], hasHeader: Bool) {
        commitFormula()
        let firstRow = range.minRow + (hasHeader ? 1 : 0)
        let active = keys.filter { range.columns.contains($0.column) }
        guard firstRow < range.maxRow, !active.isEmpty else {
            setStatus("There is nothing to sort.", error: true)
            return
        }
        let source = Array(firstRow...range.maxRow)
        var table: [Int: [String]] = [:]
        for row in source { table[row] = active.map { cellValue(row: row, column: $0.column) } }
        let order = source.sorted { left, right in
            let l = table[left] ?? []
            let r = table[right] ?? []
            for (index, key) in active.enumerated() {
                let a = l[index].trimmingCharacters(in: .whitespaces)
                let b = r[index].trimmingCharacters(in: .whitespaces)
                if a.isEmpty != b.isEmpty { return b.isEmpty }
                let result = Self.compare(a, b)
                if result != .orderedSame { return key.ascending ? result == .orderedAscending : result == .orderedDescending }
            }
            return left < right
        }
        guard order != source else {
            setStatus("The range is already sorted.", error: false)
            return
        }
        recordUndo()
        var nextValues = values
        var nextStyles = styles
        var nextNotes = notes
        var nextLinks = extras.hyperlinks
        for (offset, oldRow) in order.enumerated() {
            let newRow = firstRow + offset
            for column in range.columns {
                let from = Self.address(row: oldRow, column: column)
                let to = Self.address(row: newRow, column: column)
                nextValues[to] = values[from].map { Self.shiftedFormula($0, rows: newRow - oldRow) }
                nextStyles[to] = styles[from]
                nextNotes[to] = notes[from]
                nextLinks[to] = extras.hyperlinks[from]
            }
        }
        values = nextValues
        styles = nextStyles
        notes = nextNotes
        extras.hyperlinks = nextLinks
        if let used = usedRange, range.minColumn <= used.minColumn, range.maxColumn >= used.maxColumn {
            let old = rowHeights
            for (offset, oldRow) in order.enumerated() { rowHeights[firstRow + offset] = old[oldRow] }
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Sorted \(range.text).", error: false)
    }

    nonisolated static func compare(_ a: String, _ b: String) -> ComparisonResult {
        switch (number(in: a), number(in: b)) {
        case let (x?, y?):
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case (_?, nil): return .orderedAscending
        case (nil, _?): return .orderedDescending
        default: return a.localizedStandardCompare(b)
        }
    }

    /// Keeps relative references in a formula that moved to another row.
    static func shiftedFormula(_ text: String, rows delta: Int) -> String {
        guard delta != 0, text.hasPrefix("=") else { return text }
        let ns = NSMutableString(string: text)
        guard let regex = try? NSRegularExpression(pattern: "([A-Za-z]+)([0-9]+)") else { return text }
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let digits = ns.substring(with: match.range(at: 2))
            guard let row = Int(digits) else { continue }
            ns.replaceCharacters(in: match.range(at: 2), with: String(max(1, row + delta)))
        }
        return ns as String
    }

    // MARK: AutoFilter

    func toggleAutoFilter() {
        commitFormula()
        if extras.filter != nil {
            changeExtras { $0.filter = nil }
            setStatus("Removed AutoFilter.", error: false)
            return
        }
        guard let range = dataRange(), range.rowCount > 1 else {
            setStatus("Select a cell in data with a header row to use AutoFilter.", error: true)
            return
        }
        changeExtras { $0.filter = SheetAutoFilter(range: range) }
        setStatus("AutoFilter is on \(range.text).", error: false)
    }

    func hasFilterButton(row: Int, column: Int) -> Bool {
        guard let filter = extras.filter else { return false }
        return filter.range.minRow == row && filter.range.columns.contains(column)
    }

    func filterValues(column: Int) -> [String] {
        guard let filter = extras.filter, filter.range.rowCount > 1 else { return [] }
        let found = Set(((filter.range.minRow + 1)...filter.range.maxRow).map { display(row: $0, column: column) })
        return found.sorted { a, b in
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            return Self.compare(a, b) == .orderedAscending
        }
    }

    func hiddenFilterValues(column: Int) -> Set<String> {
        Set(extras.filter?.hidden[String(column)] ?? [])
    }

    func setFilter(column: Int, hidden: Set<String>) {
        changeExtras {
            $0.filter?.hidden[String(column)] = hidden.isEmpty ? nil : hidden.sorted()
        }
    }

    func clearFilters() {
        changeExtras { $0.filter?.hidden = [:] }
    }

    func computeFilteredRows() -> Set<Int> {
        guard let filter = extras.filter, !filter.hidden.isEmpty, filter.range.rowCount > 1 else { return [] }
        let rules: [(Int, Set<String>)] = filter.hidden.compactMap { key, list in
            guard let column = Int(key) else { return nil }
            return (column, Set(list))
        }
        var rows = Set<Int>()
        for row in (filter.range.minRow + 1)...filter.range.maxRow {
            if rules.contains(where: { $0.1.contains(display(row: row, column: $0.0)) }) { rows.insert(row) }
        }
        return rows
    }

    // MARK: Charts

    func beginChart() {
        commitFormula()
        guard let range = dataRange() else {
            setStatus("Select cells with numbers to chart.", error: true)
            return
        }
        var chart = SheetChart(range: range)
        chart.headerRow = looksLikeHeader(range)
        chart.labelColumn = range.columnCount > 1
            && range.rows.dropFirst(chart.headerRow ? 1 : 0).contains { Self.number(in: cellValue(row: $0, column: range.minColumn)) == nil }
        let data = chartData(chart)
        guard !data.isEmpty else {
            setStatus("The selection has no numbers to chart.", error: true)
            return
        }
        chart.title = data.series.count == 1 ? data.series[0].name : "Chart"
        let anchorX = (0...range.maxColumn).reduce(CGFloat(42)) { $0 + columnWidth($1) }
        let anchorY = (0..<range.minRow).reduce(CGFloat(24)) { $0 + rowHeight($1) }
        let nudge = Double(extras.charts.count % 6) * 18
        let scale = Double(max(zoom, 0.1))
        chart.x = Double(anchorX) / scale + 16 + nudge
        chart.y = Double(anchorY) / scale + 8 + nudge
        dialog = .chart(chart, isNew: true)
    }

    func chartData(_ chart: SheetChart) -> SheetChartData {
        let range = chart.range
        let firstRow = range.minRow + (chart.headerRow && range.rowCount > 1 ? 1 : 0)
        let usesLabels = chart.labelColumn && range.columnCount > 1
        let firstColumn = range.minColumn + (usesLabels ? 1 : 0)
        var rows = Array(firstRow...range.maxRow).filter { row in range.columns.contains { isFilled(row: row, column: $0) } }
        if rows.count > 200 { rows = Array(rows.prefix(200)) }
        var data = SheetChartData()
        data.labels = rows.enumerated().map { index, row in
            usesLabels ? display(row: row, column: range.minColumn) : String(index + 1)
        }
        for column in firstColumn...range.maxColumn {
            let numbers = rows.map { Self.number(in: cellValue(row: $0, column: column)) }
            guard numbers.contains(where: { $0 != nil }) else { continue }
            let name = fieldName(column: column, in: range, usesHeader: firstRow > range.minRow)
            data.series.append(SheetChartSeries(name: name, values: numbers.map { $0 ?? 0 }))
            if data.series.count >= 8 { break }
        }
        return data
    }

    func saveChart(_ chart: SheetChart) {
        changeExtras { next in
            if let index = next.charts.firstIndex(where: { $0.id == chart.id }) {
                next.charts[index] = chart
            } else {
                next.charts.append(chart)
            }
        }
        selectedImageID = nil
        selectedChartID = chart.id
    }

    func deleteChart(_ id: UUID) {
        changeExtras { $0.charts.removeAll { $0.id == id } }
        if selectedChartID == id { selectedChartID = nil }
    }

    // MARK: Pivot table

    func beginPivot() {
        commitFormula()
        guard let range = dataRange(), range.rowCount > 1 else {
            setStatus("Select a range with a header row and data to make a pivot table.", error: true)
            return
        }
        dialog = .pivot(range)
    }

    func pivotTable(range: SheetRange, rows rowField: Int, columns columnField: Int?, values valueField: Int, aggregate: SheetAggregate) -> [[String]] {
        guard range.rowCount > 1 else { return [] }
        func label(_ row: Int, _ column: Int) -> String {
            let text = display(row: row, column: column).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? "(empty)" : text
        }
        var rowKeys: [String] = []
        var columnKeys: [String] = []
        var buckets: [String: [String: [String]]] = [:]
        for row in (range.minRow + 1)...range.maxRow where range.columns.contains(where: { isFilled(row: row, column: $0) }) {
            let r = label(row, rowField)
            let c = columnField.map { label(row, $0) } ?? ""
            if buckets[r] == nil { rowKeys.append(r) }
            if !columnKeys.contains(c) { columnKeys.append(c) }
            buckets[r, default: [:]][c, default: []].append(cellValue(row: row, column: valueField))
        }
        let ascending: (String, String) -> Bool = { Self.compare($0, $1) == .orderedAscending }
        rowKeys.sort(by: ascending)
        columnKeys.sort(by: ascending)
        func text(_ entries: [String]?) -> String {
            guard let entries, let value = aggregate.value(of: entries) else { return "" }
            return Self.plainNumber(value)
        }
        let valueTitle = "\(aggregate.rawValue) - \(fieldName(column: valueField, in: range))"
        var table: [[String]] = []
        if let columnField {
            table.append([valueTitle, fieldName(column: columnField, in: range)])
            table.append([fieldName(column: rowField, in: range)] + columnKeys + ["Total Result"])
            for r in rowKeys {
                let group = buckets[r] ?? [:]
                table.append([r] + columnKeys.map { text(group[$0]) } + [text(columnKeys.flatMap { group[$0] ?? [] })])
            }
            let totals = columnKeys.map { c in text(rowKeys.flatMap { buckets[$0]?[c] ?? [] }) }
            let all = rowKeys.flatMap { r in columnKeys.flatMap { buckets[r]?[$0] ?? [] } }
            table.append(["Total Result"] + totals + [text(all)])
        } else {
            table.append([fieldName(column: rowField, in: range), valueTitle])
            for r in rowKeys { table.append([r, text(buckets[r]?[""])]) }
            table.append(["Total Result", text(rowKeys.flatMap { buckets[$0]?[""] ?? [] })])
        }
        return table
    }

    func insertPivot(_ table: [[String]]) {
        guard table.count > 1 else { return }
        let source = currentSheetName
        addSheet()
        var number = 1
        var name = "Pivot Table \(source)"
        while sheetTabs.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            number += 1
            name = "Pivot Table \(source) \(number)"
        }
        renameSheet(selectedSheetID, to: name)
        let headerRows = table.first?.count == 2 && (table.count > 1 && table[1].count > 2) ? 2 : 1
        let width = table.map(\.count).max() ?? 1
        rowCount = max(rowCount, table.count)
        columnCount = max(columnCount, width)
        for (row, line) in table.enumerated() {
            for (column, entry) in line.enumerated() where !entry.isEmpty {
                let key = Self.address(row: row, column: column)
                values[key] = entry
                var look = SpreadsheetCellStyle()
                look.bordered = true
                look.bold = row < headerRows || row == table.count - 1
                if row < headerRows { look.fillColorHex = "DDE6F3" }
                styles[key] = look
            }
        }
        for column in 0..<width {
            let longest = table.compactMap { column < $0.count ? $0[column].count : nil }.max() ?? 0
            columnWidths[column] = CGFloat(min(max(longest * 8 + 16, 88), 260))
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Added \(name).", error: false)
    }

    var currentSheetName: String {
        sheetTabs.first(where: { $0.id == selectedSheetID })?.name ?? "Sheet1"
    }

    // MARK: Symbol, hyperlink, comment

    func insertSymbol(_ symbol: String) {
        commitFormula()
        if selectionKind != .cell { select(row: selectedRow, column: selectedColumn) }
        writeCell(rawText(row: selectedRow, column: selectedColumn) + symbol, row: selectedRow, column: selectedColumn)
    }

    func hyperlink(row: Int, column: Int) -> String? {
        guard !extras.hyperlinks.isEmpty else { return nil }
        return extras.hyperlinks[Self.address(row: row, column: column)]
    }

    nonisolated static func normalizedLink(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if text.hasPrefix("#") {
            return parseAddress(String(text.dropFirst()).uppercased()).map { "#" + address(row: $0.row, column: $0.column) }
        }
        let scheme = (URL(string: text)?.scheme ?? "").lowercased()
        let link: String
        if ["http", "https", "mailto", "tel"].contains(scheme) {
            link = text
        } else if text.contains("@"), scheme.isEmpty {
            link = "mailto:" + text
        } else if text.contains("://") || !text.contains(".") {
            return nil
        } else {
            link = "https://" + text
        }
        return URL(string: link) == nil ? nil : link
    }

    func setHyperlink(_ link: String, text: String) {
        commitFormula()
        let key = selectedAddress
        recordUndo()
        extras.hyperlinks[key] = link
        let label = text.isEmpty ? ((values[key] ?? "").isEmpty ? link : (values[key] ?? "")) : text
        setRaw(label, at: key)
        formulaText = label
        isDirty = true
        setStatus("Added a hyperlink on \(key). Command-click it to open.", error: false)
    }

    func removeHyperlink(address: String) {
        changeExtras { $0.hyperlinks.removeValue(forKey: address) }
    }

    func openHyperlink(row: Int, column: Int) {
        guard let link = hyperlink(row: row, column: column) else { return }
        if link.hasPrefix("#"), let target = Self.parseAddress(String(link.dropFirst())), target.row < 20_000, target.column < 500 {
            growGrid(toRow: target.row, column: target.column)
            reveal(row: target.row, column: target.column)
            return
        }
        if !DagoDeskLinkOpening.open(urlString: link) {
            setStatus("Could not open \(link).", error: true)
        }
    }

    func growGrid(toRow row: Int, column: Int) {
        if row >= rowCount { rowCount = row + 1 }
        if column >= columnCount { columnCount = column + 1 }
    }

    // MARK: Page setup and panes

    func definePrintArea() {
        commitFormula()
        var range = selectionRange
        if range.isSingleCell {
            let around = region(aroundRow: selectedRow, column: selectedColumn)
            range = around.isSingleCell && !isFilled(row: selectedRow, column: selectedColumn) ? range : around
        }
        setPrintArea(range)
    }

    func setPrintArea(_ range: SheetRange?) {
        if let range { growGrid(toRow: range.maxRow, column: range.maxColumn) }
        changeExtras { $0.printArea = range }
        setStatus(range.map { "Print area set to \($0.text)." } ?? "Cleared the print area.", error: false)
    }

    func setBands(_ bands: SheetPageBands) {
        changeExtras { $0.bands = bands }
        setStatus(bands.isEmpty ? "Removed headers and footers." : "Headers and footers saved for printing.", error: false)
    }

    private func paneSplitPoint() -> SheetPaneSplit {
        if selectedRow == 0, selectedColumn == 0 {
            let size = gridViewport
            let middle = cellIndex(at: CGPoint(x: max(size.width / 2, 50), y: max(size.height / 2, 30))) ?? (1, 1)
            return SheetPaneSplit(row: max(middle.row, 1), column: max(middle.column, 1))
        }
        return SheetPaneSplit(row: selectedRow, column: selectedColumn)
    }

    func toggleFreezePanes() {
        commitFormula()
        if extras.freeze != nil {
            changeExtras { $0.freeze = nil }
            setStatus("Unfroze the panes.", error: false)
            return
        }
        let point = paneSplitPoint()
        changeExtras {
            $0.split = nil
            $0.freeze = point
        }
        setStatus("Froze panes at \(Self.address(row: point.row, column: point.column)).", error: false)
    }

    func toggleSplitWindow() {
        commitFormula()
        if extras.split != nil {
            changeExtras { $0.split = nil }
            setStatus("Removed the split.", error: false)
            return
        }
        let point = paneSplitPoint()
        changeExtras {
            $0.freeze = nil
            $0.split = point
        }
        setStatus("Split the window at \(Self.address(row: point.row, column: point.column)).", error: false)
    }

    /// Carries comments and hyperlinks along with moved cells.
    func moveCellExtras(_ range: SheetRange, rowDelta: Int, columnDelta: Int) {
        let oldNotes = notes
        let oldLinks = extras.hyperlinks
        var nextNotes = notes
        var nextLinks = oldLinks
        for row in range.rows {
            for column in range.columns {
                let from = Self.address(row: row, column: column)
                nextNotes[from] = nil
                nextLinks[from] = nil
            }
        }
        for row in range.rows {
            for column in range.columns {
                let from = Self.address(row: row, column: column)
                let to = Self.address(row: row + rowDelta, column: column + columnDelta)
                nextNotes[to] = oldNotes[from]
                nextLinks[to] = oldLinks[from]
            }
        }
        if nextNotes != notes { notes = nextNotes }
        if nextLinks != oldLinks { extras.hyperlinks = nextLinks }
    }
}
