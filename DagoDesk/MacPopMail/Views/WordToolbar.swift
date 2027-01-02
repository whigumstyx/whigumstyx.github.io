import AppKit
import PDFKit
import SwiftUI

enum WordToolCatalog {
    static let entries: [ButtonBarEntry] = [
        ButtonBarEntry(id: "new", title: "New", group: 0),
        ButtonBarEntry(id: "open", title: "Open", group: 0),
        ButtonBarEntry(id: "save", title: "Save", group: 0),
        ButtonBarEntry(id: "savePDF", title: "Export Directly as PDF", group: 0),
        ButtonBarEntry(id: "print", title: "Print", group: 0),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF", group: 0),
        ButtonBarEntry(id: "printPreview", title: "Print Preview", group: 0),
        ButtonBarEntry(id: "cut", title: "Cut", group: 1),
        ButtonBarEntry(id: "copy", title: "Copy", group: 1),
        ButtonBarEntry(id: "paste", title: "Paste", group: 1),
        ButtonBarEntry(id: "copyFormat", title: "Clone", group: 1),
        ButtonBarEntry(id: "clearFormat", title: "Clear formatting", group: 1),
        ButtonBarEntry(id: "undo", title: "Undo", group: 2),
        ButtonBarEntry(id: "redo", title: "Redo", group: 2),
        ButtonBarEntry(id: "find", title: "Find and Replace", group: 3),
        ButtonBarEntry(id: "spelling", title: "Spelling", group: 3),
        ButtonBarEntry(id: "spellAsYouType", title: "Spell check as you type", group: 3),
        ButtonBarEntry(id: "formattingMarks", title: "Formatting Marks", group: 3),
        ButtonBarEntry(id: "table", title: "Insert table", group: 4),
        ButtonBarEntry(id: "image", title: "Insert image", group: 4),
        ButtonBarEntry(id: "chart", title: "Chart", group: 4),
        ButtonBarEntry(id: "textBox", title: "Text Box", group: 4),
        ButtonBarEntry(id: "pageBreak", title: "Page Break", group: 5),
        ButtonBarEntry(id: "headerFooter", title: "Header and Footer", group: 5),
        ButtonBarEntry(id: "field", title: "Field", group: 5),
        ButtonBarEntry(id: "symbol", title: "Symbol", group: 5),
        ButtonBarEntry(id: "hyperlink", title: "Hyperlink", group: 6),
        ButtonBarEntry(id: "footnote", title: "Footnote", group: 6),
        ButtonBarEntry(id: "endnote", title: "Endnote", group: 6),
        ButtonBarEntry(id: "bookmark", title: "Bookmark", group: 6),
        ButtonBarEntry(id: "crossReference", title: "Cross-reference", group: 6),
        ButtonBarEntry(id: "comment", title: "Comment", group: 7),
        ButtonBarEntry(id: "changeTracking", title: "Change-Tracking Functions", group: 7),
        ButtonBarEntry(id: "line", title: "Line", group: 8),
        ButtonBarEntry(id: "basicShapes", title: "Basic Shapes", group: 8),
        ButtonBarEntry(id: "drawFunctions", title: "Draw Functions", group: 8),
        ButtonBarEntry(id: "note", title: "Note", group: 9),
        ButtonBarEntry(id: "exportSheet", title: "Export to DagoDigits", group: 9)
    ]
}

/// Lays toolbar items out left to right and wraps them onto another row when they run out of width.
struct WordFlowLayout: Layout {
    var spacing: CGFloat = 2
    var lineSpacing: CGFloat = 2

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(sizes: cachedSizes(cache, subviews), width: width)
        return CGSize(width: proposal.width ?? rows.size.width, height: rows.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let rows = arrange(sizes: cachedSizes(cache, subviews), width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let frame = rows.frames[index]
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func cachedSizes(_ cache: Cache, _ subviews: Subviews) -> [CGSize] {
        cache.sizes.count == subviews.count ? cache.sizes : subviews.map { $0.sizeThatFits(.unspecified) }
    }

    private func arrange(sizes: [CGSize], width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        var start = 0
        while start < frames.count {
            var end = start
            var height: CGFloat = 0
            let top = frames[start].minY
            while end < frames.count, frames[end].minY == top {
                height = max(height, frames[end].height)
                end += 1
            }
            for i in start..<end { frames[i].origin.y += (height - frames[i].height) / 2 }
            start = end
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}

/// The Word command row, wrapping so every command stays in view.
struct WordToolRow<Content: View>: View {
    var bar = "word.tools"
    var title = "DagoDocs Toolbar"
    var entries = WordToolCatalog.entries
    var spacing: CGFloat = 2
    @ViewBuilder var content: (String) -> Content
    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        let ids = layout.visibleIDs(bar: bar, entries: entries)
        WordFlowLayout(spacing: spacing, lineSpacing: 2) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                HStack(spacing: spacing) {
                    if index > 0, group(id) != group(ids[index - 1]) {
                        Divider().frame(height: 22)
                    }
                    content(id)
                        .buttonBarDragReorder(bar: bar, id: id, entries: entries)
                }
                .frame(minHeight: 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .customizableButtonBar(bar, title: title, entries: entries)
    }

    private func group(_ id: String) -> Int {
        entries.first(where: { $0.id == id })?.group ?? 0
    }
}

/// Icon button in the shared office toolbar style.
struct WordIconButton: View {
    var image: String
    var help: String
    var active = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: 32, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle(active: active))
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder private var icon: some View {
        if image.hasPrefix("text:") {
            Text(String(image.dropFirst(5)))
                .font(.system(size: 15, weight: .semibold))
        } else {
            Image(systemName: image)
                .font(.system(size: 14, weight: .semibold))
        }
    }
}

private struct WordMenuLabel: View {
    var image: String
    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: image)
                .font(.system(size: 14, weight: .semibold))
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
        }
        .frame(width: 42, height: 30)
    }
}

private struct WordMenuButton<Items: View>: View {
    var image: String
    var help: String
    var active = false
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            WordMenuLabel(image: image)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(OfficeToolbarButtonStyle(active: active))
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Buttons for the commands added to the Word toolbar, and the toggles whose state lives in WordExtras.
struct WordExtraToolButton: View {
    var id: String
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras

    init(id: String, session: WordProcessorSession) {
        self.id = id
        self.session = session
        _extras = ObservedObject(wrappedValue: session.extras)
    }

    var body: some View {
        content
    }

    @ViewBuilder private var content: some View {
        switch id {
        case "printPreview":
            WordIconButton(image: "doc.text.magnifyingglass", help: "Print Preview", active: extras.preview != nil) { session.togglePreview() }
        case "copyFormat":
            WordIconButton(image: "paintbrush", help: "Clone", active: extras.formatPainter) { session.toggleClone() }
        case "formattingMarks":
            WordIconButton(image: "paragraphsign", help: "Formatting Marks", active: extras.showFormattingMarks) { session.toggleFormattingMarks() }
        case "chart":
            WordIconButton(image: "chart.bar", help: "Chart") { session.present(.chart(id: nil)) }
        case "textBox":
            WordIconButton(image: "character.textbox", help: "Text Box", active: extras.placing == .textBox) { session.beginDrawing(.textBox) }
        case "pageBreak":
            WordIconButton(image: "rectangle.split.1x2", help: "Page Break") { session.insertPageBreak() }
        case "headerFooter":
            WordMenuButton(image: "rectangle.topthird.inset.filled", help: "Header and Footer", active: extras.editingBand != nil) {
                Button("Edit Header") { session.editBand(footer: false) }
                Button("Edit Footer") { session.editBand(footer: true) }
                if extras.editingBand != nil {
                    Button("Close Header and Footer") { session.finishBandEdit() }
                }
            }
        case "field":
            WordFieldMenu(session: session)
        case "symbol":
            WordIconButton(image: "text:Ω", help: "Symbol") { session.present(.symbol) }
        case "hyperlink":
            WordIconButton(image: "link", help: "Hyperlink") { session.present(.hyperlink) }
        case "footnote":
            WordIconButton(image: "text:ab¹", help: "Footnote") { session.present(.note(endnote: false)) }
        case "endnote":
            WordIconButton(image: "text:abⁱ", help: "Endnote") { session.present(.note(endnote: true)) }
        case "bookmark":
            WordIconButton(image: "bookmark", help: "Bookmark") { session.present(.bookmark) }
        case "crossReference":
            WordIconButton(image: "arrow.triangle.turn.up.right.circle", help: "Cross-reference") { session.present(.crossReference) }
        case "comment":
            WordIconButton(image: "text.bubble", help: "Comment") {
                extras.showComments = true
                session.present(.comment(id: nil))
            }
        case "changeTracking":
            WordChangeMenu(session: session, extras: extras)
        case "line":
            WordIconButton(image: "line.diagonal", help: "Line", active: extras.placing == .line) { session.beginDrawing(.line) }
        case "basicShapes":
            WordShapeMenu(session: session, active: extras.placing?.isShape == true)
        case "drawFunctions":
            WordIconButton(image: "scribble.variable", help: "Draw Functions", active: extras.showDrawBar) { extras.showDrawBar.toggle() }
        default:
            EmptyView()
        }
    }
}

private struct WordFieldMenu: View {
    let session: WordProcessorSession

    var body: some View {
        WordMenuButton(image: "calendar", help: "Field") {
            ForEach(WordField.choices, id: \.kind) { choice in
                Button(choice.title) { session.insertField(choice.kind) }
            }
            Divider()
            Button("Set Document Title…") { session.present(.title) }
            Button("Update Fields") { session.updateFields() }
        }
    }
}

private struct WordChangeMenu: View {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras

    var body: some View {
        WordMenuButton(image: "checkmark.bubble", help: "Change-Tracking Functions", active: extras.recordChanges) {
            Toggle("Record Changes", isOn: Binding(get: { extras.recordChanges }, set: { session.setRecordChanges($0) }))
            Toggle("Show Changes", isOn: Binding(get: { extras.showChanges }, set: { session.setShowChanges($0) }))
            Divider()
            Button("Previous Change") { session.moveToChange(forward: false) }
            Button("Next Change") { session.moveToChange(forward: true) }
            Divider()
            Button("Accept Change") { session.resolveChanges(accept: true, all: false) }
            Button("Reject Change") { session.resolveChanges(accept: false, all: false) }
            Button("Accept All Changes") { session.resolveChanges(accept: true, all: true) }
            Button("Reject All Changes") { session.resolveChanges(accept: false, all: true) }
            Divider()
            Button("Manage Changes (\(extras.changeCount))…") { session.present(.manageChanges) }
        }
    }
}

private struct WordShapeMenu: View {
    let session: WordProcessorSession
    var active: Bool
    @State private var open = false
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        Button { open.toggle() } label: {
            WordMenuLabel(image: "pentagon")
        }
        .buttonStyle(OfficeToolbarButtonStyle(active: active))
        .help("Basic Shapes")
        .accessibilityLabel("Basic Shapes")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            WordShapeGrid { kind in
                open = false
                if extrasPlacing != kind { session.beginDrawing(kind) }
            }
            .environmentObject(appearance)
        }
    }

    private var extrasPlacing: WordDrawingKind? { session.extras.placing }
}

private struct WordShapeGrid: View {
    var pick: (WordDrawingKind) -> Void
    private let columns = Array(repeating: GridItem(.fixed(40), spacing: 6), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Basic Shapes").font(.headline)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(WordDrawingKind.basicShapes) { kind in
                    WordShapeButton(kind: kind, active: false) { pick(kind) }
                    .frame(width: 40, height: 32)
                }
            }
        }
        .padding(12)
        .fixedSize()
    }
}

struct WordShapeButton: View {
    var kind: WordDrawingKind
    var active: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            WordShapeIcon(kind: kind)
                .frame(width: 32, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle(active: active))
        .help(kind.title)
        .accessibilityLabel(kind.title)
    }
}

struct WordShapeIcon: View {
    var kind: WordDrawingKind

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let path: Path
            switch kind {
            case .line, .arrow:
                var p = Path()
                p.move(to: CGPoint(x: 1, y: size.height - 1))
                p.addLine(to: CGPoint(x: size.width - 1, y: 1))
                if kind == .arrow {
                    p.move(to: CGPoint(x: size.width - 6, y: 1))
                    p.addLine(to: CGPoint(x: size.width - 1, y: 1))
                    p.addLine(to: CGPoint(x: size.width - 1, y: 6))
                }
                path = p
            case .freehand:
                var p = Path()
                p.move(to: CGPoint(x: 1, y: size.height - 2))
                p.addCurve(to: CGPoint(x: size.width - 1, y: 2),
                           control1: CGPoint(x: size.width * 0.9, y: size.height * 1.1),
                           control2: CGPoint(x: 0, y: -size.height * 0.2))
                path = p
            default:
                path = Path(WordDrawingRenderer.shape(kind, in: rect.insetBy(dx: 1, dy: 1)).cgPath)
            }
            context.stroke(path, with: .foreground, lineWidth: 1.5)
        }
        .frame(width: 16, height: 16)
    }
}

/// The drawing tools shown by Draw Functions.
struct WordDrawBar: View {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras
    @EnvironmentObject private var appearance: AppearanceSettings

    private static let tools: [WordDrawingKind] = [.line, .arrow, .textBox, .freehand] + WordDrawingKind.basicShapes

    var body: some View {
        WordFlowLayout(spacing: 2, lineSpacing: 2) {
            WordIconButton(image: "cursorarrow", help: "Select", active: extras.placing == nil) {
                extras.placing = nil
                session.report(nil)
            }
            ForEach(Self.tools) { kind in
                WordShapeButton(kind: kind, active: extras.placing == kind) { session.beginDrawing(kind) }
            }
            styleControls
            objectControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var stroke: WordColor { extras.selectedDrawing?.stroke ?? extras.defaultStroke }
    private var fill: WordColor { extras.selectedDrawing?.fill ?? extras.defaultFill }

    @ViewBuilder private var styleControls: some View {
        colorMenu("Line Color", image: "pencil.tip", current: stroke) { session.setDrawingStroke($0) }
        colorMenu("Fill Color", image: "paintbrush.fill", current: fill) { session.setDrawingFill($0) }
        WordMenuButton(image: "lineweight", help: "Line Width") {
            ForEach([0.5, 1, 1.5, 2, 3, 4, 6, 8], id: \.self) { (width: Double) in
                Button("\(width.formatted()) pt") { session.setDrawingLineWidth(CGFloat(width)) }
            }
        }
        if extras.selectedDrawing?.kind.holdsText == true {
            WordMenuButton(image: "textformat", help: "Text Size") {
                ForEach([10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32], id: \.self) { (size: Int) in
                    Button("\(size) pt") {
                        session.commitDrawingEdit()
                        session.modifySelectedDrawing("Text Size") { $0.textSize = CGFloat(size) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var objectControls: some View {
        if let selected = extras.selectedDrawing {
            if selected.kind.holdsText {
                WordIconButton(image: "character.cursor.ibeam", help: "Edit Text") {
                    extras.editingDrawingID = selected.id
                    extras.canvas?.sync()
                }
            }
            if selected.kind == .chart {
                WordIconButton(image: "slider.horizontal.3", help: "Edit Chart") { session.present(.chart(id: selected.id)) }
            }
            WordIconButton(image: "plus.square.on.square", help: "Duplicate") { session.duplicateDrawing() }
            WordIconButton(image: "square.3.layers.3d.top.filled", help: "Bring to Front") { session.arrangeDrawing(front: true) }
            WordIconButton(image: "square.3.layers.3d.bottom.filled", help: "Send to Back") { session.arrangeDrawing(front: false) }
            WordIconButton(image: "trash", help: "Delete Object") { session.deleteSelectedDrawing() }
        }
    }

    private func colorMenu(_ title: String, image: String, current: WordColor, apply: @escaping (WordColor) -> Void) -> some View {
        Menu {
            ForEach(WordColor.palette, id: \.0) { name, color in
                Button(name) { apply(color) }
            }
            Divider()
            Button("None") { apply(.clear) }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: image).font(.system(size: 12, weight: .semibold))
                Rectangle()
                    .fill(Color(nsColor: current.nsColor))
                    .overlay(Rectangle().strokeBorder(Color.gray, lineWidth: 0.5))
                    .frame(width: 18, height: 4)
            }
            .frame(width: 32, height: 30)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(OfficeToolbarButtonStyle())
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Hosts the Word dialogs and the draw bar outside the command row.
struct WordExtrasChrome: ViewModifier {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras
    var isActive: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { isActive ? extras.dialog : nil }, set: { extras.dialog = $0 })) { dialog in
                WordDialogHost(dialog: dialog, session: session)
            }
    }
}

struct WordDrawBarSlot: View {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        if extras.drawBarVisible {
            VStack(spacing: 0) {
                Divider().overlay(appearance.themeTemplate.hairline)
                WordDrawBar(session: session, extras: extras)
            }
        }
    }
}

/// Comments anchored in the document, beside the page.
struct WordCommentPanel: View {
    @ObservedObject var session: WordProcessorSession
    @ObservedObject var extras: WordExtras

    var body: some View {
        let comments = session.liveComments
        if extras.showComments, !comments.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Comments").font(.headline)
                    Spacer()
                    Button { extras.showComments = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain)
                        .help("Hide comments")
                }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(comments) { comment in card(comment) }
                    }
                }
            }
            .padding(8)
            .padding(.trailing, RightSidebarOverlap.amount)
            .frame(width: 210 + RightSidebarOverlap.amount)
            .background(Color(white: 0.96))
            .environment(\.colorScheme, .light)
        }
    }

    private func card(_ comment: WordComment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(comment.author).font(.caption.bold())
            Text(comment.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(comment.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { session.present(.comment(id: comment.id)) } label: { Image(systemName: "pencil") }.help("Edit comment")
                Button { session.toggleResolved(comment.id) } label: { Image(systemName: "checkmark.circle") }
                    .help(comment.resolved ? "Reopen comment" : "Resolve comment")
                Button { session.deleteComment(comment.id) } label: { Image(systemName: "trash") }.help("Delete comment")
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.black)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(comment.resolved ? Color(white: 0.88) : Color(red: 1, green: 0.95, blue: 0.75)))
        .contentShape(Rectangle())
        .onTapGesture { session.showComment(comment.id) }
    }
}

struct WordPreviewPane: View {
    let session: WordProcessorSession
    var data: Data

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Print Preview").font(.headline)
                Spacer()
                Button("Print…") { session.printPages() }
                Button("Export as PDF…") { session.saveAsPDF() }
                Button("Close Preview") { session.togglePreview() }
            }
            .padding(8)
            .background(Color(white: 0.93))
            WordPDFRepresentable(data: data)
        }
        .environment(\.colorScheme, .light)
        .background(Color(white: 0.85))
    }
}

private struct WordPDFRepresentable: NSViewRepresentable {
    var data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}

/// The page area's overlay for Print Preview.
struct WordPreviewSlot: View {
    let session: WordProcessorSession
    @ObservedObject var extras: WordExtras

    var body: some View {
        if let data = extras.preview {
            WordPreviewPane(session: session, data: data)
        }
    }
}
