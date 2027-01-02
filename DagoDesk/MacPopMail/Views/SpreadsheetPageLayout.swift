import AppKit
import SwiftUI

/// A column or row header border. Drag to resize, double-click to fit the contents.
struct SheetResizeHandle: NSViewRepresentable {
    var session: SpreadsheetSession
    var index: Int
    var rows: Bool

    func makeNSView(context: Context) -> SheetResizeHandleView {
        let view = SheetResizeHandleView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: SheetResizeHandleView, context: Context) {
        view.session = session
        view.index = index
        if view.rows != rows {
            view.rows = rows
            view.window?.invalidateCursorRects(for: view)
        }
        view.toolTip = rows ? "Drag to change the row height. Double-click to fit." : "Drag to change the column width. Double-click to fit."
    }
}

final class SheetResizeHandleView: NSView {
    weak var session: SpreadsheetSession?
    var index = 0
    var rows = false
    private var start: CGPoint?
    private var dragging = false
    private var everyCellAtPress = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: rows ? .resizeUpDown : .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 {
            everyCellAtPress = session?.everyCellSelected ?? false
        }
        if event.clickCount >= 2 {
            start = nil
            let keepEveryCell = everyCellAtPress || (session?.everyCellSelected ?? false)
            if keepEveryCell { session?.selectEveryCell() }
            session?.fitLine(index, rows: rows)
            if keepEveryCell { session?.selectEveryCell() }
            return
        }
        start = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let session else { return }
        let point = event.locationInWindow
        let delta = rows ? start.y - point.y : point.x - start.x
        guard dragging || abs(delta) >= 1 else { return }
        dragging = true
        if rows { session.resizeRow(index, translation: delta) } else { session.resizeColumn(index, translation: delta) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { session?.finishResize() }
        start = nil
        dragging = false
    }
}

extension SpreadsheetSession {
    var everyCellSelected: Bool {
        guard rowCount > 0, columnCount > 0 else { return false }
        let bounds = selectionBounds
        return bounds.minRow == 0 && bounds.maxRow == rowCount - 1
            && bounds.minColumn == 0 && bounds.maxColumn == columnCount - 1
    }

    func selectEveryCell() {
        selectRange(SheetRange(minRow: 0, maxRow: max(rowCount - 1, 0), minColumn: 0, maxColumn: max(columnCount - 1, 0)))
    }

    func fitLine(_ index: Int, rows: Bool) {
        commitFormula()
        finishResize()
        let fitEveryLine = everyCellSelected
        let lines = fitEveryLine ? Array(0..<(rows ? rowCount : columnCount)) : [index]
        var pending: [(line: Int, size: CGFloat)] = []
        for line in lines {
            let size = fittedLineSize(line, rows: rows)
            let current = rows ? baseRowHeight(line) : (columnWidths[line] ?? 88)
            if abs(size - current) > 0.5 {
                pending.append((line, size))
            }
        }
        guard !pending.isEmpty else {
            if fitEveryLine { selectEveryCell() }
            return
        }
        recordUndo()
        for change in pending {
            if rows { rowHeights[change.line] = change.size } else { columnWidths[change.line] = change.size }
        }
        if fitEveryLine { selectEveryCell() }
        isDirty = true
    }

    private func fittedLineSize(_ index: Int, rows: Bool) -> CGFloat {
        func font(_ look: SpreadsheetCellStyle) -> NSFont {
            var size = CGFloat(look.fontSize)
            if look.superscript || look.subscripted { size *= 0.72 }
            var made = NSFont(name: look.fontName, size: size) ?? NSFont.systemFont(ofSize: size)
            if look.bold { made = NSFontManager.shared.convert(made, toHaveTrait: .boldFontMask) }
            if look.italic { made = NSFontManager.shared.convert(made, toHaveTrait: .italicFontMask) }
            return made
        }
        let filled = values.compactMap { key, value -> (row: Int, column: Int)? in
            guard !value.isEmpty, let at = Self.parseAddress(key), at.row < rowCount, at.column < columnCount else { return nil }
            return (rows ? at.row : at.column) == index ? at : nil
        }
        if rows {
            var tallest: CGFloat = 24
            for at in filled {
                let look = style(row: at.row, column: at.column)
                let text = display(row: at.row, column: at.column) as NSString
                let width = look.wrap ? max(20, (columnWidths[at.column] ?? 88) - 8) : 100_000
                let box = text.boundingRect(with: CGSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.font: font(look)])
                tallest = max(tallest, ceil(box.height) + 8)
            }
            return min(tallest, 400)
        }
        var widest: CGFloat = filled.isEmpty ? 88 : 36
        for at in filled {
            let look = style(row: at.row, column: at.column)
            let text = display(row: at.row, column: at.column) as NSString
            let width = text.size(withAttributes: [.font: font(look)]).width
            widest = max(widest, ceil(width) + (hasFilterButton(row: at.row, column: at.column) ? 30 : 14))
        }
        return min(widest, 800)
    }

    func printedPageCount() -> Int {
        let (rows, columns) = printLines()
        let bands = extras.bands
        let width: CGFloat = 792 - 64
        let height: CGFloat = 612 - 64 - (bands.header.isEmpty ? 0 : 22) - (bands.footer.isEmpty ? 0 : 22)
        let natural = columns.reduce(CGFloat(0)) { $0 + (columnWidths[$1] ?? 88) }
        let fit = natural > 0 ? min(1, (width - 30) / natural) : 1
        var pages = rows.isEmpty || columns.isEmpty ? 0 : 1
        var used: CGFloat = 16
        var empty = true
        if pages > 0 {
            for row in rows {
                let h = baseRowHeight(row) * 0.8 * fit
                if !empty, used + h > height { pages += 1; used = 16 }
                used += h
                empty = false
            }
        }
        return max(1, pages + (extras.printArea == nil ? extras.charts.count : 0))
    }

    func togglePageLayout() {
        finishBandEdit()
        showsPageLayout.toggle()
    }

    func beginBandEdit(footer: Bool) {
        finishBandEdit()
        commitFormula()
        showsPageLayout = true
        bandDraft = footer ? extras.bands.footer : extras.bands.header
        editingBand = footer ? "footer" : "header"
    }

    func finishBandEdit() {
        guard let band = editingBand else { return }
        editingBand = nil
        let draft = bandDraft
        changeExtras { extras in
            if band == "footer" { extras.bands.footer = draft } else { extras.bands.header = draft }
        }
    }

    func toggleAlign(_ raw: String) {
        let next = selectedStyle.alignmentRaw == raw ? "leading" : raw
        setAlignRaw(next)
    }

    func toggleNumberFormat(_ format: String) {
        setNumberFormat(selectedStyle.numberFormat == format ? "general" : format)
    }
}

/// Frames the grid as a printed page with header and footer areas.
struct SheetPageFrame<Content: View>: View {
    @ObservedObject var session: SpreadsheetSession
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if session.showsPageLayout {
                SheetBandArea(session: session, footer: false)
                    .padding(.horizontal, 28)
            }
            content()
                .padding(.horizontal, session.showsPageLayout ? 28 : 0)
                .background(Color.white)
            if session.showsPageLayout {
                SheetBandArea(session: session, footer: true)
                    .padding(.horizontal, 28)
            }
        }
        .background(Color.white)
    }
}

private struct SheetBandArea: View {
    @ObservedObject var session: SpreadsheetSession
    var footer: Bool
    @State private var hovering = false
    @State private var area = 1
    @FocusState private var focus: Int?

    private var name: String { footer ? "footer" : "header" }
    private var title: String { footer ? "Footer" : "Header" }
    private var editing: Bool { session.editingBand == name }

    var body: some View {
        VStack(spacing: 4) {
            if editing {
                if footer { controls }
                editor
                if !footer { controls }
            } else {
                preview
            }
        }
        .padding(.vertical, 8)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .onChange(of: focus) { _, value in if let value { area = value } }
        .onChange(of: editing) { _, now in
            if now {
                area = 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = 1 }
            }
        }
    }

    private var shown: SheetPageText {
        let text = footer ? session.extras.bands.footer : session.extras.bands.header
        return text.filled(page: 1, pages: session.printedPageCount(), title: (session.fileName as NSString).deletingPathExtension,
                           sheet: session.currentSheetName, now: Date())
    }

    private var preview: some View {
        let text = shown
        return ZStack {
            if text.isEmpty {
                Text("Double-click to add a \(name)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gray)
            } else {
                HStack(spacing: 8) {
                    part(text.left, .leading)
                    part(text.center, .center)
                    part(text.right, .trailing)
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .overlay(Rectangle().strokeBorder(hovering ? Color.accentColor : Color.black.opacity(0.18),
                                          style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { session.beginBandEdit(footer: footer) }
        .help("Double-click to edit the \(name)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) area")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { session.beginBandEdit(footer: footer) }
    }

    private func part(_ text: String, _ alignment: Alignment) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.black)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private var editor: some View {
        HStack(spacing: 6) {
            field("Left", $session.bandDraft.left, 0, .leading)
            field("Center", $session.bandDraft.center, 1, .center)
            field("Right", $session.bandDraft.right, 2, .trailing)
        }
        .padding(4)
        .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 1))
    }

    private func field(_ label: String, _ text: Binding<String>, _ index: Int, _ alignment: TextAlignment) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(alignment)
            .font(.system(size: 12))
            .focused($focus, equals: index)
            .onSubmit { session.finishBandEdit() }
            .onExitCommand { session.finishBandEdit() }
            .accessibilityLabel("\(title) \(label)")
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
            ForEach([("Page", "{page}"), ("Pages", "{pages}"), ("Date", "{date}"), ("Time", "{time}"), ("Title", "{title}"), ("Sheet", "{sheet}")], id: \.0) { label, token in
                Button(label) { insert(token) }
                    .controlSize(.small)
                    .help("Insert \(label)")
            }
            Spacer(minLength: 4)
            Button("Remove") {
                session.bandDraft = SheetPageText()
                session.finishBandEdit()
            }
            .controlSize(.small)
            Button("Done") { session.finishBandEdit() }
                .controlSize(.small)
        }
    }

    private func insert(_ token: String) {
        switch area {
        case 0: session.bandDraft.left += token
        case 2: session.bandDraft.right += token
        default: session.bandDraft.center += token
        }
        let target = area
        DispatchQueue.main.async { focus = target }
    }
}
