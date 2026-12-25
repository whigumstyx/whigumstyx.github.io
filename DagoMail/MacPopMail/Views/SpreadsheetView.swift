import AppKit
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
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenSheetFile)) { note in
            guard let path = note.userInfo?["path"] as? String else { return }
            session.open(url: URL(fileURLWithPath: path))
        }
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
            if url.pathExtension.lowercased() == "dagosheet" {
                let data = try Data(contentsOf: url)
                let saved = try JSONDecoder().decode(SavedSheet.self, from: data)
                values = saved.values
                styles = saved.styles
                rowCount = max(saved.rowCount, 1)
                columnCount = min(max(saved.columnCount, 1), 26)
            } else {
                let text = try String(contentsOf: url, encoding: .utf8)
                loadDelimited(text, separator: url.pathExtension.lowercased() == "tsv" ? "\t" : ",")
            }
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

    private func write(to url: URL) {
        commitFormula()
        do {
            let started = accessedURL?.standardizedFileURL == url.standardizedFileURL
                ? false
                : url.startAccessingSecurityScopedResource()
            if url.pathExtension.lowercased() == "csv" || url.pathExtension.lowercased() == "tsv" {
                let separator = url.pathExtension.lowercased() == "tsv" ? "\t" : ","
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

    private func loadDelimited(_ text: String, separator: Character) {
        values = [:]
        styles = [:]
        let lines = text.split(whereSeparator: \.isNewline)
        rowCount = max(lines.count, 40)
        var widest = 1
        for (row, line) in lines.enumerated() {
            let cells = line.split(separator: separator, omittingEmptySubsequences: false)
            widest = max(widest, cells.count)
            for (column, cell) in cells.enumerated() where column < 26 {
                let value = String(cell)
                if !value.isEmpty {
                    values[Self.address(row: row, column: column)] = value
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

    static func columnName(_ column: Int) -> String {
        String(UnicodeScalar(65 + column)!)
    }

    static func address(row: Int, column: Int) -> String {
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
