import AppKit
import Compression
import SwiftUI
import UniformTypeIdentifiers

/// Spreadsheet with a formula bar, editing toolbar, and a cell grid.
struct SpreadsheetView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = SpreadsheetSession()
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            fileBar
            Divider().overlay(appearance.themeTemplate.hairline)
            toolBar
            Divider().overlay(appearance.themeTemplate.hairline)
            formulaBar
            Divider().overlay(appearance.themeTemplate.hairline)
            ZStack {
                grid
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
        }
        .opacity(isWorkspaceVisible ? 1 : 1)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            session.openDropped(providers)
        }
        .onAppear { openPendingSheet() }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenSheetFile)) { note in
            if openPendingSheet() { return }
            guard let path = note.userInfo?["path"] as? String else { return }
            if session.fileURL?.path == path { return }
            session.open(url: URL(fileURLWithPath: path))
        }
    }

    @discardableResult
    private func openPendingSheet() -> Bool {
        guard let url = OfficeOpenRequest.shared.take(for: .spreadsheet) else { return false }
        session.open(url: url)
        return true
    }

    private var fileBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "tablecells")
                .foregroundStyle(appearance.mailboxIconColor)
            Text(session.fileName)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)
            if session.isDirty {
                Text("Edited")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("New") { session.newSheet() }
            Button("Open…") { session.openFromPanel() }
            Button("Save") { session.save() }
            Button("Save As…") { session.saveAs() }
            Button("Save as PDF") { session.saveAsPDF() }
            Menu("Export") {
                Button("Export to PDF") { session.saveAsPDF() }
                Button("Export to Word") { session.exportToWord() }
            }
            if let status = session.status {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var toolBar: some View {
        HStack(spacing: 8) {
            Button("Bold") { session.toggleBold() }
            Button("Left") { session.setAlign(.leading) }
            Button("Center") { session.setAlign(.center) }
            Button("Right") { session.setAlign(.trailing) }
            Divider().frame(height: 16)
            Button("Insert Row") { session.insertRow() }
            Button("Insert Column") { session.insertColumn() }
            Button("Delete Row") { session.deleteRow() }
            Button("Delete Column") { session.deleteColumn() }
            Spacer(minLength: 0)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var formulaBar: some View {
        HStack(spacing: 8) {
            Text(session.selectedAddress)
                .font(appearance.uiFontCaption.monospaced())
                .frame(width: 48, alignment: .leading)
            TextField("Formula or value", text: $session.formulaText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.commitFormula() }
            Button("Enter") { session.commitFormula() }
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var grid: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    headerCell("", width: 42)
                    ForEach(0..<session.columnCount, id: \.self) { column in
                        headerCell(SpreadsheetSession.columnName(column), width: 88)
                    }
                }
                ForEach(0..<session.rowCount, id: \.self) { row in
                    HStack(spacing: 0) {
                        headerCell("\(row + 1)", width: 42)
                        ForEach(0..<session.columnCount, id: \.self) { column in
                            cell(row: row, column: column)
                        }
                    }
                }
            }
        }
        .background(appearance.windowBackground)
    }

    private func headerCell(_ title: String, width: CGFloat) -> some View {
        Text(title)
            .font(appearance.uiFontCaption.weight(.semibold))
            .frame(width: width, height: 24)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    private func cell(row: Int, column: Int) -> some View {
        let selected = session.selectedRow == row && session.selectedColumn == column
        let style = session.style(row: row, column: column)
        return Text(session.display(row: row, column: column))
            .font(.system(size: 12, weight: style.bold ? .semibold : .regular))
            .frame(width: 88, height: 24, alignment: style.alignment)
            .padding(.horizontal, 4)
            .background(selected ? appearance.mailboxIconColor.opacity(0.18) : Color.clear)
            .overlay(
                Rectangle().strokeBorder(
                    selected ? appearance.mailboxIconColor : Color.primary.opacity(0.12),
                    lineWidth: selected ? 1.5 : 0.5
                )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                session.select(row: row, column: column)
            }
    }
}

struct SpreadsheetCellStyle: Codable, Equatable {
    var bold = false
    var alignmentRaw = "leading"

    var alignment: Alignment {
        switch alignmentRaw {
        case "center": return .center
        case "trailing": return .trailing
        default: return .leading
        }
    }
}

@MainActor
final class SpreadsheetSession: ObservableObject {
    @Published var fileName = "Untitled"
    @Published var fileURL: URL?
    @Published var isDirty = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published var rowCount = 40
    @Published var columnCount = 12
    @Published var selectedRow = 0
    @Published var selectedColumn = 0
    @Published var formulaText = ""
    @Published private var values: [String: String] = [:]
    @Published private var styles: [String: SpreadsheetCellStyle] = [:]

    private var accessedURL: URL?

    var selectedAddress: String {
        Self.address(row: selectedRow, column: selectedColumn)
    }

    func select(row: Int, column: Int) {
        commitFormula()
        selectedRow = row
        selectedColumn = column
        formulaText = values[Self.address(row: row, column: column)] ?? ""
    }

    func commitFormula() {
        let key = selectedAddress
        let trimmed = formulaText
        if (values[key] ?? "") != trimmed {
            if trimmed.isEmpty {
                values.removeValue(forKey: key)
            } else {
                values[key] = trimmed
            }
            isDirty = true
        }
    }

    func display(row: Int, column: Int) -> String {
        let raw = values[Self.address(row: row, column: column)] ?? ""
        guard raw.hasPrefix("=") else { return raw }
        return evaluate(String(raw.dropFirst()), visiting: [])
    }

    func style(row: Int, column: Int) -> SpreadsheetCellStyle {
        styles[Self.address(row: row, column: column)] ?? SpreadsheetCellStyle()
    }

    func toggleBold() {
        commitFormula()
        var style = style(row: selectedRow, column: selectedColumn)
        style.bold.toggle()
        styles[selectedAddress] = style
        isDirty = true
    }

    func setAlign(_ alignment: Alignment) {
        commitFormula()
        var style = style(row: selectedRow, column: selectedColumn)
        switch alignment {
        case .center: style.alignmentRaw = "center"
        case .trailing: style.alignmentRaw = "trailing"
        default: style.alignmentRaw = "leading"
        }
        styles[selectedAddress] = style
        isDirty = true
    }

    func insertRow() {
        commitFormula()
        rowCount += 1
        isDirty = true
    }

    func insertColumn() {
        commitFormula()
        columnCount = min(columnCount + 1, 26)
        isDirty = true
    }

    func deleteRow() {
        commitFormula()
        guard rowCount > 1 else { return }
        rowCount -= 1
        selectedRow = min(selectedRow, rowCount - 1)
        isDirty = true
    }

    func deleteColumn() {
        commitFormula()
        guard columnCount > 1 else { return }
        columnCount -= 1
        selectedColumn = min(selectedColumn, columnCount - 1)
        isDirty = true
    }

    func newSheet() {
        if isDirty { save() }
        stopAccessing()
        values = [:]
        styles = [:]
        rowCount = 40
        columnCount = 12
        selectedRow = 0
        selectedColumn = 0
        formulaText = ""
        fileURL = nil
        fileName = "Untitled"
        isDirty = false
        status = nil
    }

    func openFromPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.message = "Choose a spreadsheet"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func openDropped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            DispatchQueue.main.async { self.open(url: url) }
        }
        return true
    }

    func open(url: URL) {
        if isDirty { save() }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        do {
            try loadSpreadsheet(url)
            if accessed { accessedURL = url }
            fileURL = url
            fileName = url.lastPathComponent
            selectedRow = 0
            selectedColumn = 0
            formulaText = values[selectedAddress] ?? ""
            isDirty = false
            setStatus("Opened \(url.lastPathComponent).", error: false)
        } catch {
            if accessed { url.stopAccessingSecurityScopedResource() }
            setStatus("Could not open \(url.lastPathComponent).", error: true)
        }
    }

    func save() {
        guard let fileURL else {
            saveAs()
            return
        }
        let ext = fileURL.pathExtension.lowercased()
        let writable: Set<String> = ["csv", "tsv", "tab", "dagosheet"]
        guard writable.contains(ext) else {
            saveAs()
            return
        }
        write(to: fileURL)
    }

    func saveAs() {
        commitFormula()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileURL?.deletingPathExtension().lastPathComponent.appending(".dagosheet") ?? "Sheet.dagosheet"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(to: url)
        stopAccessing()
        if url.startAccessingSecurityScopedResource() {
            accessedURL = url
        }
        fileURL = url
        fileName = url.lastPathComponent
    }

    /// Saves the sheet as a PDF and opens that PDF in the PDF viewer.
    func saveAsPDF() {
        commitFormula()
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Sheet" : stem) + ".pdf"
        OfficePDFExport.saveAndOpen(suggestedName: suggested) { url in
            let wrote = OfficePDFExport.writeSheetPDF(
                rowCount: rowCount,
                columnCount: columnCount,
                display: { self.display(row: $0, column: $1) },
                bold: { self.style(row: $0, column: $1).bold },
                to: url
            )
            setStatus(wrote ? "Saved \(url.lastPathComponent)." : "Could not save \(url.lastPathComponent).", error: !wrote)
            return wrote
        }
    }

    /// Saves the sheet as a word-processor document and opens it in Word.
    func exportToWord() {
        commitFormula()
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Sheet" : stem) + ".rtf"
        let rows = OfficeExport.trimmed(currentRows())
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .rtf,
            message: "Export this spreadsheet to Word"
        ) { url in
            let text = NSAttributedString(
                string: OfficeExport.documentText(from: rows),
                attributes: [.font: NSFont.systemFont(ofSize: 12)]
            )
            do {
                let data = try text.data(
                    from: NSRange(location: 0, length: text.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
                )
                try data.write(to: url, options: .atomic)
                setStatus("Exported \(url.lastPathComponent).", error: false)
                return true
            } catch {
                setStatus("Could not export \(url.lastPathComponent).", error: true)
                return false
            }
        }
    }

    private func currentRows() -> [[String]] {
        (0..<rowCount).map { row in
            (0..<columnCount).map { column in display(row: row, column: column) }
        }
    }

    private func write(to url: URL) {
        commitFormula()
        do {
            let started = accessedURL?.standardizedFileURL == url.standardizedFileURL
                ? false
                : url.startAccessingSecurityScopedResource()
            let ext = url.pathExtension.lowercased()
            if ext == "csv" || ext == "tsv" || ext == "tab" {
                let separator = (ext == "tsv" || ext == "tab") ? "\t" : ","
                try csvText(separator: separator).write(to: url, atomically: true, encoding: .utf8)
            } else {
                let saved = SavedSheet(rowCount: rowCount, columnCount: columnCount, values: values, styles: styles)
                let data = try JSONEncoder().encode(saved)
                try data.write(to: url, options: .atomic)
            }
            if started { url.stopAccessingSecurityScopedResource() }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
        } catch {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
        }
    }

    private func loadSpreadsheet(_ url: URL) throws {
        let ext = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)
        if ext == "dagosheet" {
            let saved = try JSONDecoder().decode(SavedSheet.self, from: data)
            values = saved.values
            styles = saved.styles
            rowCount = max(saved.rowCount, 1)
            columnCount = min(max(saved.columnCount, 1), 26)
            return
        }
        if ["xlsx", "xlsm", "xltx", "xltm"].contains(ext) || data.starts(with: [0x50, 0x4B]) && ext == "xls" {
            guard let rows = OfficeSpreadsheetXLSX.rows(from: data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(rows)
            return
        }
        if ["ods", "ots"].contains(ext) {
            guard let rows = OfficeSpreadsheetODS.rows(fromPackage: data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(rows)
            return
        }
        if ext == "fods" {
            guard let xml = Self.readText(data), let rows = OfficeSpreadsheetODS.rows(fromXML: xml) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            loadRows(rows)
            return
        }
        if ext == "slk" {
            guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(OfficeSpreadsheetText.sylkRows(text))
            return
        }
        if ext == "dif" {
            guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(OfficeSpreadsheetText.difRows(text))
            return
        }
        if ext == "xls", let xml = Self.readText(data), xml.contains("<Workbook") || xml.contains("<ss:Workbook") {
            loadRows(OfficeSpreadsheetText.spreadsheetMLRows(xml))
            return
        }
        guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
        let separator: Character
        if ext == "tsv" || ext == "tab" {
            separator = "\t"
        } else {
            separator = OfficeSpreadsheetText.separator(in: text)
        }
        loadDelimited(text, separator: separator)
    }

    private static func readText(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return nil
    }

    private func loadDelimited(_ text: String, separator: Character) {
        let rows = text.split(whereSeparator: \.isNewline).map { line in
            line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        }
        loadRows(rows)
    }

    private func loadRows(_ rows: [[String]]) {
        values = [:]
        styles = [:]
        rowCount = max(rows.count, 40)
        var widest = 1
        for (row, cells) in rows.enumerated() {
            widest = max(widest, cells.count)
            for (column, cell) in cells.enumerated() where column < 26 {
                if !cell.isEmpty {
                    values[Self.address(row: row, column: column)] = cell
                }
            }
        }
        columnCount = min(max(widest, 12), 26)
    }

    private func csvText(separator: String) -> String {
        (0..<rowCount).map { row in
            (0..<columnCount).map { column in
                display(row: row, column: column)
            }.joined(separator: separator)
        }.joined(separator: "\n")
    }

    private func evaluate(_ expression: String, visiting: Set<String>) -> String {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        if let range = Self.functionRange(upper) {
            let numbers = range.compactMap { numericValue(of: $0, visiting: visiting) }
            if upper.hasPrefix("SUM") { return Self.format(numbers.reduce(0, +)) }
            if upper.hasPrefix("AVERAGE") { return numbers.isEmpty ? "0" : Self.format(numbers.reduce(0, +) / Double(numbers.count)) }
            if upper.hasPrefix("MIN") { return Self.format(numbers.min() ?? 0) }
            if upper.hasPrefix("MAX") { return Self.format(numbers.max() ?? 0) }
            if upper.hasPrefix("COUNT") { return "\(numbers.count)" }
        }
        if let value = arithmetic(trimmed, visiting: visiting) {
            return Self.format(value)
        }
        return "#ERR"
    }

    private func arithmetic(_ expression: String, visiting: Set<String>) -> Double? {
        var tokens: [String] = []
        var current = ""
        for character in expression {
            if "+-*/".contains(character) {
                if !current.isEmpty { tokens.append(current) }
                tokens.append(String(character))
                current = ""
            } else if !character.isWhitespace {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        guard !tokens.isEmpty else { return nil }
        var values: [Double] = []
        var ops: [String] = []
        for (index, token) in tokens.enumerated() {
            if index % 2 == 0 {
                guard let number = tokenNumber(token, visiting: visiting) else { return nil }
                values.append(number)
            } else {
                ops.append(token)
            }
        }
        guard values.count == ops.count + 1 else { return nil }
        var index = 0
        while index < ops.count {
            if ops[index] == "*" || ops[index] == "/" {
                let rhs = values[index + 1]
                if ops[index] == "/" && rhs == 0 { return nil }
                values[index] = ops[index] == "*" ? values[index] * rhs : values[index] / rhs
                values.remove(at: index + 1)
                ops.remove(at: index)
            } else {
                index += 1
            }
        }
        var result = values[0]
        for (offset, op) in ops.enumerated() {
            result = op == "+" ? result + values[offset + 1] : result - values[offset + 1]
        }
        return result
    }

    private func tokenNumber(_ token: String, visiting: Set<String>) -> Double? {
        if let number = Double(token) { return number }
        return numericValue(of: token.uppercased(), visiting: visiting)
    }

    private func numericValue(of address: String, visiting: Set<String>) -> Double? {
        guard !visiting.contains(address) else { return nil }
        let raw = values[address] ?? ""
        if raw.hasPrefix("=") {
            let shown = evaluate(String(raw.dropFirst()), visiting: visiting.union([address]))
            return Double(shown)
        }
        return Double(raw)
    }

    private static func functionRange(_ expression: String) -> [String]? {
        guard let open = expression.firstIndex(of: "("), expression.hasSuffix(")") else { return nil }
        let inside = expression[expression.index(after: open)..<expression.index(before: expression.endIndex)]
        let parts = inside.split(separator: ":")
        guard parts.count == 2,
              let start = parseAddress(String(parts[0])),
              let end = parseAddress(String(parts[1])) else { return nil }
        var addresses: [String] = []
        for row in min(start.row, end.row)...max(start.row, end.row) {
            for column in min(start.column, end.column)...max(start.column, end.column) {
                addresses.append(address(row: row, column: column))
            }
        }
        return addresses
    }

    private static func parseAddress(_ raw: String) -> (row: Int, column: Int)? {
        let letters = raw.prefix(while: { $0.isLetter })
        let digits = raw.drop(while: { $0.isLetter })
        guard letters.count == 1, let column = letters.first?.asciiValue, let row = Int(digits), row > 0 else { return nil }
        let index = Int(column - 65)
        guard index >= 0, index < 26 else { return nil }
        return (row - 1, index)
    }

    nonisolated static func columnName(_ column: Int) -> String {
        String(UnicodeScalar(65 + column)!)
    }

    nonisolated static func address(row: Int, column: Int) -> String {
        columnName(column) + String(row + 1)
    }

    private static func format(_ value: Double) -> String {
        if value.rounded() == value { return String(Int(value)) }
        return String(format: "%.4g", value)
    }

    private func stopAccessing() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    private func setStatus(_ message: String?, error: Bool) {
        status = message
        statusIsError = error
    }
}

private struct SavedSheet: Codable {
    var rowCount: Int
    var columnCount: Int
    var values: [String: String]
    var styles: [String: SpreadsheetCellStyle]
}

/// Reads the first worksheet of an .xlsx file into rows of cell text.
enum OfficeSpreadsheetXLSX {
    static func rows(from data: Data) -> [[String]]? {
        guard let sheetXML = firstSheet(in: data) else { return nil }
        let shared = zipEntry(named: "xl/sharedStrings.xml", in: data).map(sharedStrings(from:)) ?? []
        return sheetRows(from: sheetXML, shared: shared)
    }

    static func packageFile(named name: String, in data: Data) -> Data? {
        zipEntry(named: name, in: data)
    }

    private static func firstSheet(in data: Data) -> Data? {
        if let sheet = zipEntry(named: "xl/worksheets/sheet1.xml", in: data) {
            return sheet
        }
        return zipEntry(prefix: "xl/worksheets/sheet", suffix: ".xml", in: data)
    }

    private static func sharedStrings(from data: Data) -> [String] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        var strings: [String] = []
        var search = xml.startIndex
        while let start = xml.range(of: "<si", range: search..<xml.endIndex),
              let end = xml.range(of: "</si>", range: start.upperBound..<xml.endIndex) {
            let block = String(xml[start.lowerBound..<end.upperBound])
            strings.append(textRuns(in: block))
            search = end.upperBound
        }
        return strings
    }

    private static func sheetRows(from data: Data, shared: [String]) -> [[String]]? {
        guard let xml = String(data: data, encoding: .utf8) else { return nil }
        var cells: [String: String] = [:]
        var maxRow = 0
        var maxColumn = 0
        var search = xml.startIndex
        while let start = xml.range(of: "<c ", range: search..<xml.endIndex) {
            let tail = xml[start.lowerBound...]
            guard let close = tail.range(of: "</c>") ?? tail.range(of: "/>") else { break }
            let block = String(xml[start.lowerBound..<close.upperBound])
            if let address = attribute("r", in: block),
               let parsed = parseAddress(address) {
                cells[address] = cellValue(block, shared: shared)
                maxRow = max(maxRow, parsed.row)
                maxColumn = max(maxColumn, parsed.column)
            }
            search = close.upperBound
        }
        guard maxRow > 0, maxColumn > 0 else { return [] }
        var rows: [[String]] = []
        for row in 1...maxRow {
            var line: [String] = []
            for column in 1...maxColumn {
                line.append(cells[columnName(column) + String(row)] ?? "")
            }
            rows.append(line)
        }
        return rows
    }

    private static func cellValue(_ block: String, shared: [String]) -> String {
        let type = attribute("t", in: block) ?? ""
        if type == "inlineStr" {
            return textRuns(in: block)
        }
        guard let raw = element("v", in: block) else { return "" }
        if type == "s", let index = Int(raw), shared.indices.contains(index) {
            return shared[index]
        }
        return raw
    }

    private static func textRuns(in xml: String) -> String {
        var text = ""
        var search = xml.startIndex
        while let start = xml.range(of: "<t", range: search..<xml.endIndex),
              let openEnd = xml.range(of: ">", range: start.upperBound..<xml.endIndex),
              let end = xml.range(of: "</t>", range: openEnd.upperBound..<xml.endIndex) {
            text += decode(String(xml[openEnd.upperBound..<end.lowerBound]))
            search = end.upperBound
        }
        return text
    }

    private static func element(_ name: String, in xml: String) -> String? {
        guard let start = xml.range(of: "<\(name)"),
              let openEnd = xml.range(of: ">", range: start.upperBound..<xml.endIndex),
              let end = xml.range(of: "</\(name)>", range: openEnd.upperBound..<xml.endIndex) else { return nil }
        return decode(String(xml[openEnd.upperBound..<end.lowerBound]))
    }

    private static func attribute(_ name: String, in xml: String) -> String? {
        let key = name + "=\""
        guard let start = xml.range(of: key) else { return nil }
        let rest = xml[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func decode(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func parseAddress(_ raw: String) -> (row: Int, column: Int)? {
        let letters = raw.prefix(while: { $0.isLetter })
        let digits = raw.drop(while: { $0.isLetter })
        guard !letters.isEmpty, let row = Int(digits), row > 0 else { return nil }
        var column = 0
        for scalar in letters.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            column = column * 26 + Int(scalar.value - 64)
        }
        return (row, column)
    }

    private static func columnName(_ column: Int) -> String {
        var value = column
        var name = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            name = String(UnicodeScalar(65 + remainder)!) + name
            value = (value - 1) / 26
        }
        return name
    }

    private static func zipEntry(named name: String, in data: Data) -> Data? {
        zipEntries(in: data).first(where: { $0.name == name })?.data
    }

    private static func zipEntry(prefix: String, suffix: String, in data: Data) -> Data? {
        zipEntries(in: data).first(where: { $0.name.hasPrefix(prefix) && $0.name.hasSuffix(suffix) })?.data
    }

    private static func zipEntries(in data: Data) -> [(name: String, data: Data)] {
        guard data.count > 22 else { return [] }
        var eocd = data.count - 22
        let minimum = max(0, data.count - 22 - 65_535)
        while eocd >= minimum {
            if readUInt32(data, eocd) == 0x06054b50 { break }
            eocd -= 1
        }
        guard eocd >= minimum, readUInt32(data, eocd) == 0x06054b50 else { return [] }
        let count = Int(readUInt16(data, eocd + 10))
        var offset = Int(readUInt32(data, eocd + 16))
        var entries: [(name: String, data: Data)] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, readUInt32(data, offset) == 0x02014b50 else { break }
            let method = readUInt16(data, offset + 10)
            let compressed = Int(readUInt32(data, offset + 20))
            let uncompressed = Int(readUInt32(data, offset + 24))
            let nameLength = Int(readUInt16(data, offset + 28))
            let extraLength = Int(readUInt16(data, offset + 30))
            let commentLength = Int(readUInt16(data, offset + 32))
            let localOffset = Int(readUInt32(data, offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else { break }
            let name = String(data: data.subdata(in: nameStart..<(nameStart + nameLength)), encoding: .utf8) ?? ""
            if let extracted = extract(data, localOffset: localOffset, method: method, compressed: compressed, uncompressed: uncompressed) {
                entries.append((name, extracted))
            }
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    private static func extract(_ data: Data, localOffset: Int, method: UInt16, compressed: Int, uncompressed: Int) -> Data? {
        guard localOffset + 30 <= data.count, readUInt32(data, localOffset) == 0x04034b50 else { return nil }
        let nameLength = Int(readUInt16(data, localOffset + 26))
        let extraLength = Int(readUInt16(data, localOffset + 28))
        let start = localOffset + 30 + nameLength + extraLength
        guard start + compressed <= data.count else { return nil }
        let payload = data.subdata(in: start..<(start + compressed))
        if method == 0 { return payload }
        guard method == 8, uncompressed > 0 else { return nil }
        var output = Data(count: uncompressed)
        let decoded = output.withUnsafeMutableBytes { outputBytes in
            payload.withUnsafeBytes { inputBytes in
                compression_decode_buffer(
                    outputBytes.bindMemory(to: UInt8.self).baseAddress!,
                    uncompressed,
                    inputBytes.bindMemory(to: UInt8.self).baseAddress!,
                    compressed,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decoded == uncompressed else { return nil }
        return output
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16
            | UInt32(data[offset + 3]) << 24
    }
}

/// Reads the first sheet of an OpenDocument spreadsheet.
enum OfficeSpreadsheetODS {
    static func rows(fromPackage data: Data) -> [[String]]? {
        guard let xmlData = OfficeSpreadsheetXLSX.packageFile(named: "content.xml", in: data),
              let xml = String(data: xmlData, encoding: .utf8) else { return nil }
        return rows(fromXML: xml)
    }

    static func rows(fromXML xml: String) -> [[String]]? {
        guard let tableStart = xml.range(of: "<table:table") else { return nil }
        let tableEnd = xml.range(of: "</table:table>", range: tableStart.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
        let table = String(xml[tableStart.lowerBound..<tableEnd])
        var rows: [[String]] = []
        var search = table.startIndex
        while let rowStart = table.range(of: "<table:table-row", range: search..<table.endIndex) {
            let rowClose = table.range(of: "</table:table-row>", range: rowStart.upperBound..<table.endIndex)
            let rowEnd = rowClose?.upperBound ?? table.endIndex
            let rowXML = String(table[rowStart.lowerBound..<rowEnd])
            let cells = cells(in: rowXML)
            let repeated = min(repeatCount(named: "table:number-rows-repeated", in: rowXML), cells.allSatisfy(\.isEmpty) ? 1 : 20)
            for _ in 0..<max(repeated, 1) {
                rows.append(cells)
                if rows.count >= 5000 { return rows }
            }
            search = rowEnd
            if rowClose == nil { break }
        }
        return rows
    }

    private static func cells(in rowXML: String) -> [String] {
        var cells: [String] = []
        var search = rowXML.startIndex
        while let start = rowXML.range(of: "<table:table-cell", range: search..<rowXML.endIndex)
                ?? rowXML.range(of: "<table:covered-table-cell", range: search..<rowXML.endIndex) {
            let slice = rowXML[start.lowerBound...]
            let close = slice.range(of: "</table:table-cell>") ?? slice.range(of: "</table:covered-table-cell>") ?? slice.range(of: "/>")
            guard let close else { break }
            let cellXML = String(rowXML[start.lowerBound..<close.upperBound])
            let text = paragraphText(in: cellXML)
            let repeated = min(repeatCount(named: "table:number-columns-repeated", in: cellXML), text.isEmpty ? 1 : 26)
            for _ in 0..<max(repeated, 1) {
                cells.append(text)
                if cells.count >= 26 { return cells }
            }
            search = close.upperBound
        }
        return cells
    }

    private static func paragraphText(in xml: String) -> String {
        var text = ""
        var search = xml.startIndex
        while let start = xml.range(of: "<text:p", range: search..<xml.endIndex),
              let openEnd = xml.range(of: ">", range: start.upperBound..<xml.endIndex),
              let end = xml.range(of: "</text:p>", range: openEnd.upperBound..<xml.endIndex) {
            if !text.isEmpty { text += "\n" }
            text += decode(String(xml[openEnd.upperBound..<end.lowerBound]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
            search = end.upperBound
        }
        if text.isEmpty, let value = attribute("office:value", in: xml) ?? attribute("office:date-value", in: xml) ?? attribute("office:string-value", in: xml) {
            return decode(value)
        }
        return text
    }

    private static func repeatCount(named name: String, in xml: String) -> Int {
        Int(attribute(name, in: xml) ?? "1") ?? 1
    }

    private static func attribute(_ name: String, in xml: String) -> String? {
        let key = name + "=\""
        guard let start = xml.range(of: key) else { return nil }
        let rest = xml[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func decode(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// Reads delimited text and a few older spreadsheet text formats.
enum OfficeSpreadsheetText {
    static func separator(in text: String) -> Character {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let tabs = line.filter { $0 == "\t" }.count
        let semis = line.filter { $0 == ";" }.count
        let commas = line.filter { $0 == "," }.count
        if tabs > 0 && tabs >= commas && tabs >= semis { return "\t" }
        if semis > commas { return ";" }
        return ","
    }

    static func sylkRows(_ text: String) -> [[String]] {
        var cells: [String: String] = [:]
        var maxRow = 0
        var maxColumn = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard parts.first == "C" else { continue }
            var column = 0
            var row = 0
            var value = ""
            for part in parts.dropFirst() {
                if part.hasPrefix("X") { column = Int(part.dropFirst()) ?? 0 }
                if part.hasPrefix("Y") { row = Int(part.dropFirst()) ?? 0 }
                if part.hasPrefix("K") {
                    value = String(part.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
            }
            guard row > 0, column > 0 else { continue }
            cells["\(row),\(column)"] = value
            maxRow = max(maxRow, row)
            maxColumn = max(maxColumn, column)
        }
        return grid(cells: cells, maxRow: maxRow, maxColumn: maxColumn)
    }

    static func difRows(_ text: String) -> [[String]] {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let dataIndex = lines.firstIndex(of: "DATA") else { return [] }
        var rows: [[String]] = []
        var current: [String] = []
        var index = dataIndex + 1
        while index + 1 < lines.count {
            let header = lines[index]
            let value = lines[index + 1]
            index += 2
            if header.hasPrefix("-1,0") {
                if !current.isEmpty { rows.append(current) }
                current = []
                if value == "EOD" { break }
                continue
            }
            if header.hasPrefix("1,0") {
                current.append(value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            } else if header.hasPrefix("0,") {
                current.append(header.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    static func spreadsheetMLRows(_ xml: String) -> [[String]] {
        var rows: [[String]] = []
        var search = xml.startIndex
        while let rowStart = xml.range(of: "<Row", range: search..<xml.endIndex) ?? xml.range(of: "<ss:Row", range: search..<xml.endIndex) {
            let rowEnd = xml.range(of: "</Row>", range: rowStart.upperBound..<xml.endIndex)?.upperBound
                ?? xml.range(of: "</ss:Row>", range: rowStart.upperBound..<xml.endIndex)?.upperBound
                ?? xml.endIndex
            let rowXML = String(xml[rowStart.lowerBound..<rowEnd])
            var cells: [String] = []
            var cellSearch = rowXML.startIndex
            while let dataStart = rowXML.range(of: "<Data", range: cellSearch..<rowXML.endIndex) ?? rowXML.range(of: "<ss:Data", range: cellSearch..<rowXML.endIndex) {
                guard let openEnd = rowXML.range(of: ">", range: dataStart.upperBound..<rowXML.endIndex),
                      let dataEnd = rowXML.range(of: "</Data>", range: openEnd.upperBound..<rowXML.endIndex)
                        ?? rowXML.range(of: "</ss:Data>", range: openEnd.upperBound..<rowXML.endIndex) else { break }
                cells.append(String(rowXML[openEnd.upperBound..<dataEnd.lowerBound]))
                cellSearch = dataEnd.upperBound
            }
            rows.append(cells)
            search = rowEnd
        }
        return rows
    }

    private static func grid(cells: [String: String], maxRow: Int, maxColumn: Int) -> [[String]] {
        guard maxRow > 0, maxColumn > 0 else { return [] }
        return (1...maxRow).map { row in
            (1...maxColumn).map { column in cells["\(row),\(column)"] ?? "" }
        }
    }
}
