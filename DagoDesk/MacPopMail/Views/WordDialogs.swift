import AppKit
import SwiftUI

struct WordDialogHost: View {
    var dialog: WordDialog
    let session: WordProcessorSession

    var body: some View {
        switch dialog {
        case .hyperlink:
            WordHyperlinkDialog(session: session)
        case .note(let endnote):
            WordTextDialog(session: session, title: endnote ? "Insert Endnote" : "Insert Footnote",
                           prompt: endnote ? "Endnote text" : "Footnote text", action: "Insert", initial: "") {
                session.insertNote($0, endnote: endnote)
            }
        case .comment(let id):
            WordTextDialog(session: session, title: id == nil ? "Insert Comment" : "Edit Comment",
                           prompt: "Comment", action: id == nil ? "Insert" : "Save",
                           initial: id.flatMap { session.extras.comments[$0]?.text } ?? "") {
                session.saveComment(id: id, text: $0)
            }
        case .title:
            WordTextDialog(session: session, title: "Document Title", prompt: "Title", action: "Save", initial: session.documentTitle) {
                session.setDocumentTitle($0)
            }
        case .bookmark:
            WordBookmarkDialog(session: session)
        case .crossReference:
            WordCrossReferenceDialog(session: session)
        case .chart(let id):
            WordChartDialog(session: session, drawingID: id)
        case .symbol:
            WordSymbolDialog(session: session)
        case .table:
            WordTableDialog(session: session)
        case .outline:
            WordOutlineDialog(session: session)
        case .manageChanges:
            WordChangesDialog(session: session, extras: session.extras)
        }
    }
}

private struct WordDialogButtons: View {
    let session: WordProcessorSession
    var action: String
    var enabled = true
    var submit: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Cancel") { session.finishDialog() }
                .keyboardShortcut(.cancelAction)
            Button(action) {
                guard session.extras.dialog != nil else { return }
                submit()
                session.finishDialog()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!enabled)
        }
    }
}

private struct WordTextDialog: View {
    let session: WordProcessorSession
    var title: String
    var prompt: String
    var action: String
    var submit: (String) -> Void
    @State private var text: String

    init(session: WordProcessorSession, title: String, prompt: String, action: String, initial: String, submit: @escaping (String) -> Void) {
        self.session = session
        self.title = title
        self.prompt = prompt
        self.action = action
        self.submit = submit
        _text = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, session.extras.dialog != nil else { return }
                    submit(text)
                    session.finishDialog()
                }
            WordDialogButtons(session: session, action: action,
                              enabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { submit(text) }
        }
        .padding(20)
        .frame(width: 380)
    }
}

private struct WordHyperlinkDialog: View {
    let session: WordProcessorSession
    @State private var url: String
    @State private var text: String
    private let existing: Bool

    init(session: WordProcessorSession) {
        self.session = session
        let link = session.currentLink()
        existing = !(link?.url.isEmpty ?? true)
        _url = State(initialValue: link?.url ?? "")
        _text = State(initialValue: link?.text ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hyperlink").font(.headline)
            Form {
                TextField("URL", text: $url, prompt: Text("https://example.com"))
                TextField("Text", text: $text, prompt: Text("Text to show"))
            }
            .onSubmit {
                guard !url.trimmingCharacters(in: .whitespaces).isEmpty, session.extras.dialog != nil else { return }
                session.applyHyperlink(url: url, text: text)
                session.finishDialog()
            }
            Text("Command-click a link to open it.").font(.caption).foregroundStyle(.secondary)
            HStack {
                if existing {
                    Button("Remove Link") {
                        session.removeHyperlink()
                        session.finishDialog()
                    }
                    Button("Open Link") {
                        if let target = URL(string: url) { _ = DagoDeskLinkOpening.open(target) }
                        session.finishDialog()
                    }
                }
                WordDialogButtons(session: session, action: existing ? "Apply" : "Insert",
                                  enabled: !url.trimmingCharacters(in: .whitespaces).isEmpty) {
                    session.applyHyperlink(url: url, text: text)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

private struct WordBookmarkDialog: View {
    let session: WordProcessorSession
    @State private var name: String
    @State private var list: [WordMark.Span]
    @State private var selected: String?

    init(session: WordProcessorSession) {
        self.session = session
        let current = session.bookmarks()
        _list = State(initialValue: current)
        _name = State(initialValue: "Bookmark \(current.count + 1)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bookmark").font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    guard !name.trimmingCharacters(in: .whitespaces).isEmpty, session.extras.dialog != nil else { return }
                    session.addBookmark(name)
                    session.finishDialog()
                }
            List(list, id: \.value, selection: $selected) { span in
                Text(span.value).tag(span.value)
            }
            .frame(height: 160)
            controls
        }
        .padding(20)
        .frame(width: 420)
    }

    private var controls: some View {
        HStack {
            Button("Go to") {
                guard let span = list.first(where: { $0.value == selected }) else { return }
                session.extras.dialog = nil
                DispatchQueue.main.async { session.go(to: span.range) }
            }
            .disabled(selected == nil)
            Button("Delete") {
                guard let selected else { return }
                session.removeBookmark(selected)
                list = session.bookmarks()
                self.selected = nil
            }
            .disabled(selected == nil)
            WordDialogButtons(session: session, action: "Insert",
                              enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) { session.addBookmark(name) }
        }
    }
}

private struct WordCrossReferenceDialog: View {
    let session: WordProcessorSession
    @State private var type = "heading"
    @State private var selected: String?
    @State private var mode = "text"
    @State private var targets: [WordReferenceTarget] = []

    private let types: [(String, String)] = [
        ("heading", "Headings"), ("bookmark", "Bookmarks"), ("footnote", "Footnotes"), ("endnote", "Endnotes")
    ]

    private var modes: [(String, String)] {
        var list: [(String, String)] = [("text", "Reference text"), ("page", "Page"), ("above", "Above/Below")]
        if type == "footnote" || type == "endnote" { list.insert(("number", "Number"), at: 0) }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cross-reference").font(.headline)
            Picker("Type", selection: $type) {
                ForEach(types, id: \.0) { Text($0.1).tag($0.0) }
            }
            List(targets, selection: $selected) { target in
                Text(target.label).lineLimit(1).tag(target.id)
            }
            .frame(height: 180)
            .overlay {
                if targets.isEmpty {
                    Text(type == "heading" ? "No headings. Apply a Heading style to a paragraph first." : "Nothing to refer to yet.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            Picker("Refer using", selection: $mode) {
                ForEach(modes, id: \.0) { Text($0.1).tag($0.0) }
            }
            WordDialogButtons(session: session, action: "Insert", enabled: chosen != nil) {
                if let chosen { session.insertCrossReference(chosen, mode: mode) }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if session.referenceTargets("heading").isEmpty,
               let found = types.first(where: { !session.referenceTargets($0.0).isEmpty }) {
                type = found.0
            }
            reload()
        }
        .onChange(of: type) { _, _ in reload() }
    }

    private var chosen: WordReferenceTarget? { targets.first { $0.id == selected } }

    private func reload() {
        targets = session.referenceTargets(type)
        selected = targets.first?.id
        if !modes.contains(where: { $0.0 == mode }) { mode = "text" }
    }
}

private struct WordChartDialog: View {
    let session: WordProcessorSession
    var drawingID: UUID?
    @State private var data: WordChartData

    init(session: WordProcessorSession, drawingID: UUID?) {
        self.session = session
        self.drawingID = drawingID
        let existing = drawingID.flatMap { id in session.extras.drawings.first { $0.id == id }?.chart }
        _data = State(initialValue: existing ?? WordChartData())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(drawingID == nil ? "Insert Chart" : "Edit Chart").font(.headline)
            TextField("Title", text: $data.title).textFieldStyle(.roundedBorder)
            Picker("Type", selection: $data.type) {
                ForEach(WordChartType.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(alignment: .top, spacing: 12) {
                table
                WordChartPreview(data: data)
            }
            WordDialogButtons(session: session, action: drawingID == nil ? "Insert" : "Apply", enabled: !data.rows.isEmpty) {
                session.saveChart(id: drawingID, data: data)
            }
        }
        .padding(20)
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach($data.rows) { $row in
                        HStack(spacing: 4) {
                            TextField("Label", text: $row.label).frame(width: 110)
                            TextField("Value", value: $row.value, format: .number).frame(width: 70)
                            Button {
                                let id = row.id
                                data.rows.removeAll { $0.id == id }
                            } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain)
                                .help("Remove row")
                        }
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }
            .frame(width: 230, height: 200)
            Button("Add Row") {
                data.rows.append(WordChartRow(label: "Item \(data.rows.count + 1)", value: 10))
            }
        }
    }
}

private struct WordChartPreview: View {
    var data: WordChartData

    var body: some View {
        Canvas { context, size in
            var drawing = WordDrawing(kind: .chart, frame: CGRect(origin: .zero, size: size))
            drawing.chart = data
            context.withCGContext { cg in
                let previous = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                WordDrawingRenderer.draw(drawing, in: drawing.frame)
                NSGraphicsContext.current = previous
            }
        }
        .frame(width: 300, height: 220)
    }
}

private struct WordSymbolDialog: View {
    let session: WordProcessorSession
    @State private var group = 0

    private static let groups: [(String, String)] = [
        ("Common", "©®™§¶†‡•…–—‘’“”«»°±×÷≠≤≥≈∞µ€£¥¢₹½¼¾⅓⅔¹²³"),
        ("Arrows", "←↑→↓↔↕↖↗↘↙⇐⇑⇒⇓⇔↩↪➜➔"),
        ("Greek", "αβγδεζηθικλμνξοπρστυφχψωΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ"),
        ("Math", "∑∏√∂∫∆∇∈∉∩∪⊂⊃∧∨¬∀∃∠∴∵⌊⌋⌈⌉‰′″"),
        ("Marks", "✓✔✗✘★☆■□●○▲△▼▽◆◇♥♦♣♠☐☑☒☀☁☎✉"),
        ("Latin", "àáâãäåæçèéêëìíîïñòóôõöøœùúûüýÿßÀÁÂÃÄÅÆÇÈÉÊËÑÖØÜ")
    ]
    private let columns = Array(repeating: GridItem(.fixed(32), spacing: 4), count: 12)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Symbol").font(.headline)
            Picker("Set", selection: $group) {
                ForEach(0..<Self.groups.count, id: \.self) { Text(Self.groups[$0].0).tag($0) }
            }
            .pickerStyle(.segmented)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(Self.groups[group].1.map(String.init).enumerated()), id: \.offset) { item in
                    Button(item.element) {
                        session.insertPlain(item.element, name: "Insert Symbol")
                        session.finishDialog()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 18))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                }
            }
            .frame(minHeight: 216, alignment: .top)
            HStack {
                Button("More Characters…") {
                    session.extras.dialog = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        session.focusEditor()
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                }
                Spacer()
                Button("Close") { session.finishDialog() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
    }
}

private struct WordTableDialog: View {
    let session: WordProcessorSession
    @State private var columns = 2
    @State private var rows = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Insert Table").font(.headline)
            Stepper("Columns: \(columns)", value: $columns, in: 1...20)
            Stepper("Rows: \(rows)", value: $rows, in: 1...40)
            WordDialogButtons(session: session, action: "Insert") {
                session.insertTable(columns: columns, rows: rows)
            }
        }
        .padding(20)
        .frame(width: 280)
    }
}

private struct WordChangesDialog: View {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras
    @State private var selected: Int?

    var body: some View {
        let changes = session.trackedChanges()
        VStack(alignment: .leading, spacing: 12) {
            Text("Manage Changes (\(extras.changeCount))").font(.headline)
            Toggle("Record Changes", isOn: Binding(get: { extras.recordChanges }, set: { session.setRecordChanges($0) }))
            List(changes, id: \.range.location, selection: $selected) { span in
                Text(session.describe(span))
                    .lineLimit(1)
                    .strikethrough(span.value == WordMark.changeDelete)
                    .tag(span.range.location)
            }
            .frame(height: 220)
            let current = changes.filter { $0.range.location == selected }
            HStack {
                Button("Accept") { session.resolveChanges(accept: true, all: false, only: current) }.disabled(current.isEmpty)
                Button("Reject") { session.resolveChanges(accept: false, all: false, only: current) }.disabled(current.isEmpty)
                Button("Accept All") { session.resolveChanges(accept: true, all: true) }.disabled(changes.isEmpty)
                Button("Reject All") { session.resolveChanges(accept: false, all: true) }.disabled(changes.isEmpty)
                Spacer()
                Button("Close") { session.finishDialog() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
