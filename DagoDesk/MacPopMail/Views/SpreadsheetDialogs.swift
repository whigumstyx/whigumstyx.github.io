import AppKit
import PDFKit
import SwiftUI

/// Presents the dialog for a spreadsheet toolbar command.
struct SheetDialogHost: View {
    @ObservedObject var session: SpreadsheetSession
    var isActive: Bool

    var body: some View {
        Color.clear
            .sheet(item: $session.dialog) { dialog in
                content(dialog)
            }
            .onChange(of: isActive) { _, active in
                if !active { session.dialog = nil }
            }
    }

    @ViewBuilder
    private func content(_ dialog: SheetDialog) -> some View {
        switch dialog {
        case .printPreview: SheetPrintPreviewDialog(session: session)
        case .spelling: SheetSpellingDialog(session: session)
        case .sort(let range): SheetSortDialog(session: session, range: range)
        case .chart(let chart, let isNew): SheetChartDialog(session: session, chart: chart, isNew: isNew)
        case .pivot(let range): SheetPivotDialog(session: session, range: range)
        case .symbol: SheetSymbolDialog(session: session)
        case .hyperlink: SheetHyperlinkDialog(session: session)
        case .headerFooter: SheetHeaderFooterDialog(session: session)
        case .printArea: SheetPrintAreaDialog(session: session)
        case .lineSize(let rows): SheetLineSizeDialog(session: session, rows: rows)
        }
    }
}

private struct SheetDialogFrame<Content: View>: View {
    var title: String
    var confirm = "OK"
    var canConfirm = true
    var width: CGFloat = 400
    var extra: AnyView? = nil
    var onConfirm: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            content()
            HStack {
                        extra
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirm) {
                    onConfirm()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(20)
        .frame(width: width)
    }
}

private struct SheetPDFPages: NSViewRepresentable {
    var document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.autoScales = true
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

private struct SheetPrintPreviewDialog: View {
    let session: SpreadsheetSession
    @State private var data = Data()
    @State private var document = PDFDocument()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Print Preview").font(.headline)
                Text("\(document.pageCount) \(document.pageCount == 1 ? "page" : "pages")").foregroundStyle(.secondary)
                Spacer()
                Button("Export as PDF…") { afterClose { session.saveAsPDF() } }
                Button("Print…") {
                    let pdf = data
                    afterClose { session.printPDF(pdf) }
                }
                .keyboardShortcut(.defaultAction)
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            SheetPDFPages(document: document)
        }
        .frame(width: 860, height: 640)
        .onAppear {
            guard data.isEmpty else { return }
            data = session.sheetPDFData()
            document = PDFDocument(data: data) ?? PDFDocument()
        }
    }

    private func afterClose(_ action: @escaping @MainActor () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            MainActor.assumeIsolated { action() }
        }
    }
}

private struct SheetSpellingDialog: View {
    struct Issue: Equatable {
        var row: Int
        var column: Int
        var range: NSRange
        var word: String
        var guesses: [String]
    }

    @ObservedObject var session: SpreadsheetSession
    @Environment(\.dismiss) private var dismiss
    @State private var cells: [(row: Int, column: Int)] = []
    @State private var index = 0
    @State private var offset = 0
    @State private var issue: Issue?
    @State private var replacement = ""
    @State private var ignored: Set<String> = []
    @State private var replacements: [String: String] = [:]
    @State private var started = false
    @State private var tag = NSSpellChecker.uniqueSpellDocumentTag()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Spelling").font(.headline)
            if let issue {
                Text("Not in dictionary in \(SpreadsheetSession.address(row: issue.row, column: issue.column)): \(issue.word)")
                    .fontWeight(.semibold)
                Text(session.rawText(row: issue.row, column: issue.column))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                TextField("Change to", text: $replacement).textFieldStyle(.roundedBorder)
                guesses(issue)
                actions
            } else {
                Text("The spelling check is complete.")
            }
            HStack {
                Spacer()
                Button(issue == nil ? "Done" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            guard !started else { return }
            started = true
            cells = session.spellingCells()
            advance()
        }
    }

    private func guesses(_ issue: Issue) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if issue.guesses.isEmpty { Text("No suggestions").foregroundStyle(.secondary) }
                ForEach(issue.guesses, id: \.self) { guess in
                    Button { replacement = guess } label: {
                        Text(guess)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(replacement == guess ? Color.accentColor.opacity(0.25) : Color.clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
        }
        .frame(height: 140)
        .background(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4)))
    }

    private var actions: some View {
        HStack {
            Button("Change") { change(all: false) }
                .keyboardShortcut(.defaultAction)
            Button("Change All") { change(all: true) }
            Spacer()
            Button("Ignore") { skip(all: false) }
            Button("Ignore All") { skip(all: true) }
        }
    }

    private func change(all: Bool) {
        guard let issue else { return }
        if all { replacements[issue.word] = replacement }
        let raw = session.rawText(row: issue.row, column: issue.column) as NSString
        session.writeCell(raw.replacingCharacters(in: issue.range, with: replacement), row: issue.row, column: issue.column)
        offset = issue.range.location + (replacement as NSString).length
        advance()
    }

    private func skip(all: Bool) {
        guard let issue else { return }
        if all { ignored.insert(issue.word) }
        offset = NSMaxRange(issue.range)
        advance()
    }

    private func advance() {
        let checker = NSSpellChecker.shared
        while index < cells.count {
            let cell = cells[index]
            var raw = session.rawText(row: cell.row, column: cell.column)
            if !raw.hasPrefix("="), SpreadsheetSession.number(in: raw) == nil {
                while offset < (raw as NSString).length {
                    let range = checker.checkSpelling(of: raw, startingAt: offset)
                    guard range.location != NSNotFound, range.length > 0, range.location >= offset else { break }
                    let word = (raw as NSString).substring(with: range)
                    if ignored.contains(word) {
                        offset = NSMaxRange(range)
                        continue
                    }
                    if let fixed = replacements[word] {
                        raw = (raw as NSString).replacingCharacters(in: range, with: fixed)
                        session.writeCell(raw, row: cell.row, column: cell.column)
                        offset = range.location + (fixed as NSString).length
                        continue
                    }
                    let list = checker.guesses(forWordRange: range, in: raw, language: nil, inSpellDocumentWithTag: tag) ?? []
                    issue = Issue(row: cell.row, column: cell.column, range: range, word: word, guesses: Array(list.prefix(12)))
                    replacement = list.first ?? word
                    session.reveal(row: cell.row, column: cell.column)
                    return
                }
            }
            index += 1
            offset = 0
        }
        issue = nil
    }
}

private struct SheetSortDialog: View {
    let session: SpreadsheetSession
    let range: SheetRange
    @State private var keys: [SheetSortKey]
    @State private var hasHeader: Bool

    init(session: SpreadsheetSession, range: SheetRange) {
        self.session = session
        self.range = range
        let column = min(max(session.selectedColumn, range.minColumn), range.maxColumn)
        _keys = State(initialValue: [SheetSortKey(column: column), SheetSortKey(column: -1), SheetSortKey(column: -1)])
        _hasHeader = State(initialValue: session.looksLikeHeader(range))
    }

    var body: some View {
        SheetDialogFrame(title: "Sort \(range.text)", confirm: "Sort", width: 480, onConfirm: {
            session.sort(range, keys: keys, hasHeader: hasHeader)
        }) {
            ForEach(keys.indices, id: \.self) { index in
                keyRow(index)
            }
            Toggle("Range contains column labels", isOn: $hasHeader)
        }
    }

    private func keyRow(_ index: Int) -> some View {
        HStack {
            Picker(index == 0 ? "Sort by" : "Then by", selection: $keys[index].column) {
                if index > 0 { Text("None").tag(-1) }
                ForEach(Array(range.columns), id: \.self) { column in
                    Text(session.fieldName(column: column, in: range, usesHeader: hasHeader)).tag(column)
                }
            }
            Picker("", selection: $keys[index].ascending) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }
            .labelsHidden()
            .frame(width: 130)
            .disabled(keys[index].column < 0)
        }
    }
}

private struct SheetChartDialog: View {
    let session: SpreadsheetSession
    let isNew: Bool
    @State private var chart: SheetChart
    @State private var rangeText: String

    init(session: SpreadsheetSession, chart: SheetChart, isNew: Bool) {
        self.session = session
        self.isNew = isNew
        _chart = State(initialValue: chart)
        _rangeText = State(initialValue: chart.range.text)
    }

    private var data: SheetChartData {
        SheetRange.parse(rangeText) == nil ? SheetChartData() : session.chartData(chart)
    }

    var body: some View {
        SheetDialogFrame(title: isNew ? "Insert Chart" : "Edit Chart", confirm: isNew ? "Insert" : "Apply",
                         canConfirm: !data.isEmpty, width: 460, onConfirm: { session.saveChart(chart) }) {
            Picker("Type", selection: $chart.kind) {
                ForEach(SheetChartKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            TextField("Title", text: $chart.title).textFieldStyle(.roundedBorder)
            HStack {
                Text("Data range")
                TextField("A1:C5", text: $rangeText).textFieldStyle(.roundedBorder)
            }
            .onChange(of: rangeText) { _, text in
                if let range = SheetRange.parse(text) { chart.range = range }
            }
            HStack {
                Toggle("First row as label", isOn: $chart.headerRow)
                Toggle("First column as label", isOn: $chart.labelColumn)
            }
            SheetChartCanvas(chart: chart, data: data)
                .frame(width: 420, height: 230)
        }
    }
}

private struct SheetPivotDialog: View {
    let session: SpreadsheetSession
    let range: SheetRange
    @State private var rowField: Int
    @State private var columnField = -1
    @State private var valueField: Int
    @State private var aggregate = SheetAggregate.sum

    init(session: SpreadsheetSession, range: SheetRange) {
        self.session = session
        self.range = range
        _rowField = State(initialValue: range.minColumn)
        let numeric = range.columns.first { column in
            column != range.minColumn && SpreadsheetSession.number(in: session.cellValue(row: range.minRow + 1, column: column)) != nil
        }
        _valueField = State(initialValue: numeric ?? range.maxColumn)
        _aggregate = State(initialValue: numeric == nil ? .count : .sum)
    }

    var body: some View {
        SheetDialogFrame(title: "Pivot Table from \(range.text)", confirm: "Create", width: 440, onConfirm: {
            session.insertPivot(session.pivotTable(range: range, rows: rowField, columns: columnField < 0 ? nil : columnField,
                                                   values: valueField, aggregate: aggregate))
        }) {
            Text("The first row of the range supplies the field names. The result goes on a new sheet.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            field("Rows", $rowField)
            field("Columns", $columnField, optional: true)
            field("Values", $valueField)
            Picker("Function", selection: $aggregate) {
                ForEach(SheetAggregate.allCases) { Text($0.rawValue).tag($0) }
            }
        }
    }

    private func field(_ title: String, _ selection: Binding<Int>, optional: Bool = false) -> some View {
        Picker(title, selection: selection) {
            if optional { Text("None").tag(-1) }
            ForEach(Array(range.columns), id: \.self) { column in
                Text(session.fieldName(column: column, in: range)).tag(column)
            }
        }
    }
}

private struct SheetSymbolDialog: View {
    let session: SpreadsheetSession
    @State private var picked = ""
    @State private var group = 0

    static let groups: [(String, String)] = [
        ("Common", "© ® ™ § ¶ † • … – — « » ‘ ’ “ ” ° ± × ÷ ½ ¼ ¾ ⅓ ⅔"),
        ("Currency", "$ € £ ¥ ¢ ₹ ₩ ₽ ₺ ₿ ₫ ₱ ₴ ₦"),
        ("Greek", "α β γ δ ε ζ η θ ι κ λ μ ν ξ ο π ρ σ τ υ φ χ ψ ω Α Β Γ Δ Θ Λ Π Σ Φ Ψ Ω"),
        ("Math", "∑ ∏ √ ∞ ≠ ≈ ≤ ≥ ∫ ∂ ∆ ∈ ∩ ∪ ∴ ‰ ‰ ′ ″ ¹ ² ³ µ"),
        ("Arrows", "← → ↑ ↓ ↔ ↕ ⇐ ⇒ ⇑ ⇓ ⇔ ↩ ↪ ↗ ↘ ↙ ↖"),
        ("Marks", "✓ ✗ ★ ★ ☆ ● ○ ■ □ ▲ ▼ ◆ ◇ ♥ ♣ ♠ ♦ ☐ ☑ ⚠ ✉ ☎")
    ]

    private var symbols: [String] {
        var seen = Set<String>()
        return Self.groups[group].1.split(separator: " ").map(String.init).filter { seen.insert($0).inserted }
    }

    var body: some View {
        SheetDialogFrame(title: "Insert Symbol in \(session.selectedAddress)", confirm: "Insert", canConfirm: !picked.isEmpty,
                         width: 500, onConfirm: { session.insertSymbol(picked) }) {
            Picker("", selection: $group) {
                ForEach(Self.groups.indices, id: \.self) { Text(Self.groups[$0].0).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 12), alignment: .leading, spacing: 4) {
                ForEach(symbols, id: \.self) { symbol in
                    Button(symbol) { picked += symbol }
                        .buttonStyle(.plain)
                        .font(.system(size: 17))
                        .frame(width: 32, height: 30)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                }
            }
            .frame(height: 140, alignment: .top)
            TextField("Click symbols to add them", text: $picked)
                .textFieldStyle(.roundedBorder)
        }
    }
}

private struct SheetHyperlinkDialog: View {
    let session: SpreadsheetSession
    let existing: String?
    @State private var link: String
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(session: SpreadsheetSession) {
        self.session = session
        let current = session.hyperlink(row: session.selectedRow, column: session.selectedColumn)
        existing = current
        _link = State(initialValue: current ?? "")
        _text = State(initialValue: session.rawText(row: session.selectedRow, column: session.selectedColumn))
    }

    var body: some View {
        let target = SpreadsheetSession.normalizedLink(link)
        SheetDialogFrame(title: "Hyperlink on \(session.selectedAddress)", canConfirm: target != nil, width: 420,
                         extra: existing == nil ? nil : AnyView(Button("Remove") {
                             session.removeHyperlink(address: session.selectedAddress)
                             dismiss()
                         }),
                         onConfirm: { if let target { session.setHyperlink(target, text: text) } }) {
            TextField("Web address, email, or #B4", text: $link).textFieldStyle(.roundedBorder)
            TextField("Text to show", text: $text).textFieldStyle(.roundedBorder)
            Text("Command-click a hyperlink on the sheet to open it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SheetHeaderFooterDialog: View {
    let session: SpreadsheetSession
    @State private var bands: SheetPageBands
    @State private var showingFooter = false
    @State private var area = 1

    init(session: SpreadsheetSession) {
        self.session = session
        _bands = State(initialValue: session.extras.bands)
    }

    private var current: Binding<SheetPageText> {
        showingFooter ? $bands.footer : $bands.header
    }

    var body: some View {
        SheetDialogFrame(title: "Headers and Footers", width: 500, onConfirm: { session.setBands(bands); session.showsPageLayout = true }) {
            Picker("", selection: $showingFooter) {
                Text("Header").tag(false)
                Text("Footer").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            line("Left", current.left, 0)
            line("Center", current.center, 1)
            line("Right", current.right, 2)
            fields
        }
    }

    private func line(_ title: String, _ text: Binding<String>, _ index: Int) -> some View {
        HStack {
            Button(title) { area = index }
                .buttonStyle(.plain)
                .fontWeight(area == index ? .bold : .regular)
                .frame(width: 54, alignment: .leading)
            TextField(title, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = $0; area = index }))
                .textFieldStyle(.roundedBorder)
        }
    }

    private var fields: some View {
        HStack(spacing: 6) {
            Text("Insert").foregroundStyle(.secondary)
            ForEach([("Page", "{page}"), ("Pages", "{pages}"), ("Date", "{date}"), ("Time", "{time}"), ("Title", "{title}"), ("Sheet", "{sheet}")], id: \.0) { name, token in
                Button(name) { insert(token) }
                    .controlSize(.small)
            }
        }
    }

    private func insert(_ token: String) {
        var value = current.wrappedValue
        switch area {
        case 0: value.left += token
        case 2: value.right += token
        default: value.center += token
        }
        current.wrappedValue = value
    }
}

private struct SheetPrintAreaDialog: View {
    let session: SpreadsheetSession
    @State private var text: String

    init(session: SpreadsheetSession) {
        self.session = session
        _text = State(initialValue: (session.extras.printArea ?? session.selectionRange).text)
    }

    var body: some View {
        let range = SheetRange.parse(text)
        SheetDialogFrame(title: "Edit Print Area", canConfirm: range != nil, width: 340, onConfirm: { session.setPrintArea(range) }) {
            TextField("A1:F20", text: $text).textFieldStyle(.roundedBorder)
        }
    }
}

private struct SheetLineSizeDialog: View {
    let session: SpreadsheetSession
    let rows: Bool
    @State private var size: String
    @Environment(\.dismiss) private var dismiss

    init(session: SpreadsheetSession, rows: Bool) {
        self.session = session
        self.rows = rows
        _size = State(initialValue: String(Int(session.lineSize(rows: rows).rounded())))
    }

    var body: some View {
        let value = Double(size.trimmingCharacters(in: .whitespaces))
        SheetDialogFrame(title: rows ? "Row Height" : "Column Width", canConfirm: (value ?? 0) > 0, width: 320,
                         extra: AnyView(Button("Default") {
                             session.setLineSize(nil, rows: rows)
                             dismiss()
                         }),
                         onConfirm: { if let value { session.setLineSize(value, rows: rows) } }) {
            TextField("Points", text: $size).textFieldStyle(.roundedBorder)
        }
    }
}
