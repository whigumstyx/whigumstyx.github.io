import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Rich-text word processor with a standard editing toolbar.
struct WordProcessorView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: WordProcessorSession
    @State private var dropTargeted = false
    @State private var highlightColor = Color.yellow
    @State private var showTablePicker = false
    @State private var showTableOptions = false
    @State private var tableColumns = 3
    @State private var tableRows = 3
    @State private var showNoteComposer = false
    @State private var noteDraft = ""
    @State private var editingNoteID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            fileBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            formatBar
            WordDrawBarSlot(session: session, extras: session.extras)
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            ZStack {
                Color(white: 0.88)
                HStack(spacing: 0) {
                    ZStack {
                        Color(white: 0.88)
                        WordTextView(session: session, isActive: isWorkspaceVisible)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        PlacedImageBoard(
                            images: $session.placedImages,
                            selectedID: $session.selectedImageID,
                            cornerResizeOnly: true,
                            onChange: {
                                session.isDirty = true
                                session.applyImageWrap()
                            }
                        )
                        .scaleEffect(session.magnification, anchor: .topLeading)
                        .onChange(of: session.selectedImageID) { _, id in
                            if id != nil { session.deselectDrawing() }
                        }
                        .onChange(of: session.magnification) { _, _ in
                            session.applyImageWrap()
                        }
                        if dropTargeted {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                                .padding(10)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if !session.notes.isEmpty || showNoteComposer {
                            VStack(spacing: 8) {
                                if !session.notes.isEmpty {
                                    wordNoteMarks
                                }
                                if showNoteComposer {
                                    NoteComposerBar(
                                        text: $noteDraft,
                                        noteCount: session.notes.count,
                                        onSubmit: saveWordNote,
                                        onCancel: closeWordNote
                                    )
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(8)
                    WordCommentPanel(session: session, extras: session.extras)
                }
                WordPreviewSlot(session: session, extras: session.extras)
            }
        }
        .modifier(WordExtrasChrome(session: session, extras: session.extras, isActive: isWorkspaceVisible))
        .onDisappear {
            WordShortcuts.update(session: session, active: false)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            placeOrOpenDropped(providers)
        }
        .onAppear {
            if isWorkspaceVisible { session.editorWasShown = true }
            OfficeSaveFolder.shared.restore()
            openPendingWord()
            WordImageDeleteMonitor.session = session
            WordImageDeleteMonitor.isActive = isWorkspaceVisible
            WordImageDeleteMonitor.install()
            WordShortcuts.update(session: session, active: isWorkspaceVisible)
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible { session.editorWasShown = true }
            WordShortcuts.update(session: session, active: visible)
            WordImageDeleteMonitor.session = session
            WordImageDeleteMonitor.isActive = visible
        }
        .onChange(of: session.fileURL) { _, _ in
            closeWordNote()
        }
        .onChange(of: session.fileName) { _, name in
            if name == "Untitled", session.notes.isEmpty {
                closeWordNote()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenWordFile)) { note in
            if openPendingWord() { return }
            guard let path = note.userInfo?["path"] as? String else { return }
            OfficeDocumentStore.shared.openWord(URL(fileURLWithPath: path))
        }
    }

    private func placeOrOpenDropped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            DispatchQueue.main.async {
                if PlacedImageItem.isImageFile(url) {
                    session.placeImage(at: url)
                } else {
                    _ = OfficeDocumentStore.shared.openDropped(providers)
                }
            }
        }
        return true
    }

    private static let fileBarEntries = [
        ButtonBarEntry(id: "new", title: "New"),
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "export", title: "Export")
    ]

    private var fileBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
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
            WordMagnificationControl(session: session)
            Button("Fit") { session.fitPage() }
                .buttonStyle(EmulatorBarButtonStyle())
                .help("Fit the page in the document view")
                .accessibilityLabel("Fit")
            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "word.file",
                    entries: Self.fileBarEntries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    wordFileButton(id)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .defaultScrollAnchor(.trailing)
            if let status = session.status {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(OfficeFolderTabButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("word.file", title: "DagoDocs File Buttons", entries: Self.fileBarEntries)
        .background {
            Group {
                Button("New") { OfficeDocumentStore.shared.addWord() }
                    .keyboardShortcut(isWorkspaceVisible ? KeyboardShortcut("n", modifiers: .command) : nil)
                Button("Save") { session.save() }
                    .keyboardShortcut(isWorkspaceVisible ? KeyboardShortcut("s", modifiers: .command) : nil)
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func wordFileButton(_ id: String) -> some View {
        switch id {
        case "new": Button("New") { OfficeDocumentStore.shared.addWord() }
        case "open": Button("Open…") { OfficeDocumentStore.shared.openWordFromPanel() }
        case "save": Button("Save") { session.save() }
        case "saveAs": Button("Save As…") { session.saveAs() }
        case "savePDF": Button("Save as PDF") { session.saveAsPDF() }
        case "print": Button("Print") { session.printDocument() }
        case "printAsPDF": Button("Print as PDF") { session.printAsPDF() }
        case "export":
            Menu("Export") {
                Button("Export to PDF") { session.saveAsPDF() }
                Button("Export to DagoDigits") { session.exportToSpreadsheet() }
                Button("Export to EPUB") { session.saveAs(format: "epub") }
            }
            .menuStyle(.button)
            .buttonStyle(OfficeFolderTabButtonStyle())
        default: EmptyView()
        }
    }

    private var formatBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            formatToolRow
            OfficeCollapsibleToolbar(storageKey: "dagodesk.word.commandToolbarExpanded") {
                standardToolRow
            }
        }
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var standardToolRow: some View {
        WordToolRow { id in
            wordToolButton(id)
        }
    }

    @ViewBuilder
    private func wordToolButton(_ id: String) -> some View {
        switch id {
        case "new": toolButton("doc.badge.plus", "New") { OfficeDocumentStore.shared.addWord() }
        case "open": toolButton("folder", "Open") { OfficeDocumentStore.shared.openWordFromPanel() }
        case "save": toolButton("square.and.arrow.down", "Save") { session.save() }
        case "savePDF": toolButton("arrow.down.doc", "Export Directly as PDF") { session.saveAsPDF() }
        case "print": toolButton("printer", "Print") { session.printDocument() }
        case "printAsPDF": toolButton("doc.richtext", "Print as PDF") { session.printAsPDF() }
        case "cut": toolButton("scissors", "Cut") { session.cut() }
        case "copy": toolButton("doc.on.doc", "Copy") { session.copy() }
        case "paste": toolButton("clipboard", "Paste") { session.paste() }
        case "copyFormat": WordExtraToolButton(id: id, session: session)
        case "clearFormat": toolButton("eraser", "Clear formatting") { session.clearFormatting() }
        case "undo": toolButton("arrow.uturn.backward", "Undo") { session.undo() }
        case "redo": toolButton("arrow.uturn.forward", "Redo") { session.redo() }
        case "find": toolButton("magnifyingglass", "Find and Replace") { session.showFind() }
        case "spelling": toolButton("text.badge.checkmark", "Spelling") { session.checkSpelling() }
        case "spellAsYouType": toolButton("checkmark.circle", "Spell check as you type", active: session.spellChecking) { session.toggleSpellChecking() }
        case "table": tableInsertButton
        case "image": toolButton("photo", "Insert image") { session.insertImage() }
        case "note": toolButton("note.text", "Note", active: showNoteComposer) { if showNoteComposer { closeWordNote() } else { beginWordNote(nil) } }
        case "exportSheet": toolButton("square.and.arrow.up", "Export to DagoDigits") { session.exportToSpreadsheet() }
        default: WordExtraToolButton(id: id, session: session)
        }
    }

    private static let formatBarEntries = [
        ButtonBarEntry(id: "style", title: "Style", group: 0),
        ButtonBarEntry(id: "font", title: "Font", group: 0),
        ButtonBarEntry(id: "size", title: "Size", group: 0),
        ButtonBarEntry(id: "bold", title: "Bold", group: 1),
        ButtonBarEntry(id: "italic", title: "Italic", group: 1),
        ButtonBarEntry(id: "underline", title: "Underline", group: 1),
        ButtonBarEntry(id: "strike", title: "Strikethrough", group: 1),
        ButtonBarEntry(id: "superscript", title: "Superscript", group: 1),
        ButtonBarEntry(id: "subscript", title: "Subscript", group: 1),
        ButtonBarEntry(id: "clearFormat", title: "Clear formatting", group: 1),
        ButtonBarEntry(id: "textColor", title: "Text color", group: 1),
        ButtonBarEntry(id: "highlight", title: "Highlight", group: 1),
        ButtonBarEntry(id: "alignLeft", title: "Align left", group: 2),
        ButtonBarEntry(id: "alignCenter", title: "Align center", group: 2),
        ButtonBarEntry(id: "alignRight", title: "Align right", group: 2),
        ButtonBarEntry(id: "justify", title: "Justify", group: 2),
        ButtonBarEntry(id: "bullets", title: "Bulleted list", group: 3),
        ButtonBarEntry(id: "numbers", title: "Numbered list", group: 3),
        ButtonBarEntry(id: "outline", title: "Multilevel list", group: 3),
        ButtonBarEntry(id: "outdent", title: "Decrease indent", group: 3),
        ButtonBarEntry(id: "indent", title: "Increase indent", group: 3),
        ButtonBarEntry(id: "lineSpacing", title: "Line spacing", group: 3)
    ]

    private var formatToolRow: some View {
        WordToolRow(bar: "word.format", title: "DagoDocs Format Buttons", entries: Self.formatBarEntries, spacing: 4) { id in
            wordFormatButton(id)
        }
    }

    @ViewBuilder
    private func wordFormatButton(_ id: String) -> some View {
        switch id {
        case "style":
            Picker("Style", selection: formatChoice(\.styleName) { session.applyStyle($0) }) {
                ForEach(WordProcessorSession.styleChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 132)
            .controlSize(.large)
            .help("Paragraph style")
        case "font":
            Picker("Font", selection: formatChoice(\.fontName) { session.applyFont($0) }) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 152)
            .controlSize(.large)
            .help("Font")
        case "size":
            Picker("Size", selection: formatChoice(\.fontSize) { session.applyFontSize($0) }) {
                ForEach([9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36], id: \.self) { size in
                    Text("\(size) pt").tag(CGFloat(size))
                }
            }
            .labelsHidden()
            .frame(width: 80)
            .controlSize(.large)
            .help("Font size")
        case "bold", "italic", "underline", "strike", "superscript", "subscript":
            WordFormatToggle(id: id, session: session)
        case "clearFormat": toolButton("eraser", "Clear formatting") { session.clearFormatting() }
        case "textColor":
            colorMenu(
                title: "Text color",
                systemImage: "pencil.tip",
                selection: $session.textColor,
                swatches: [("Black", .black), ("Red", .red), ("Blue", .blue), ("Green", .green), ("Orange", .orange), ("Purple", .purple), ("White", .white)]
            ) { color in
                guard let color else { return }
                session.textColor = color
                session.applyTextColor(NSColor(color))
            }
        case "highlight":
            colorMenu(
                title: "Highlight",
                systemImage: "highlighter",
                selection: $highlightColor,
                swatches: [("Yellow", .yellow), ("Green", .green), ("Blue", .blue), ("Pink", .pink), ("Orange", .orange)],
                clearTitle: "No highlight"
            ) { color in
                if let color {
                    highlightColor = color
                    session.applyHighlight(NSColor(color))
                } else {
                    session.applyHighlight(.clear)
                }
            }
        case "alignLeft", "alignCenter", "alignRight", "justify", "bullets", "numbers", "outline":
            WordFormatToggle(id: id, session: session)
        case "outdent": toolButton("decrease.indent", "Decrease indent") { session.changeIndent(-18) }
        case "indent": toolButton("increase.indent", "Increase indent") { session.changeIndent(18) }
        case "lineSpacing":
            Picker("Line spacing", selection: formatChoice(\.lineSpacing) { session.applyLineSpacing($0) }) {
                Text("1.0").tag(1.0)
                Text("1.15").tag(1.15)
                Text("1.5").tag(1.5)
                Text("2.0").tag(2.0)
            }
            .labelsHidden()
            .frame(width: 72)
            .controlSize(.large)
            .help("Line spacing")
        default: EmptyView()
        }
    }

    private var toolDivider: some View {
        Divider().frame(height: 18)
    }

    @discardableResult
    private func openPendingWord() -> Bool {
        guard let url = OfficeOpenRequest.shared.take(for: .word) else { return false }
        OfficeDocumentStore.shared.openWord(url)
        return true
    }

    private var tableInsertButton: some View {
        Button {
            showTablePicker.toggle()
        } label: {
            HStack(spacing: 1) {
                Image(systemName: "tablecells")
                    .font(.system(size: 14, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .frame(width: 42, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle(active: showTablePicker))
        .help("Insert table")
        .accessibilityLabel("Insert table")
        .popover(isPresented: $showTablePicker, arrowEdge: .bottom) {
            WordTablePicker(
                onPick: { columns, rows in
                    showTablePicker = false
                    session.insertTable(columns: columns, rows: rows)
                },
                onMoreOptions: {
                    showTablePicker = false
                    showTableOptions = true
                }
            )
        }
        .sheet(isPresented: $showTableOptions) {
            WordTableOptionsSheet(columns: $tableColumns, rows: $tableRows) {
                showTableOptions = false
                session.insertTable(columns: tableColumns, rows: tableRows)
            }
        }
    }

    private var wordNoteMarks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(session.notes) { note in
                    Button {
                        beginWordNote(note)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "note.text")
                            Text(note.text)
                                .lineLimit(1)
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.yellow.opacity(0.9)))
                    }
                    .buttonStyle(.plain)
                    .help(note.text)
                    .contextMenu {
                        Button("Delete Note", role: .destructive) {
                            session.deleteNote(note.id)
                            if editingNoteID == note.id { closeWordNote() }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func beginWordNote(_ note: WordDocumentNote?) {
        editingNoteID = note?.id
        noteDraft = note?.text ?? ""
        showNoteComposer = true
    }

    private func saveWordNote() {
        session.saveNote(id: editingNoteID, text: noteDraft)
        closeWordNote()
    }

    private func closeWordNote() {
        showNoteComposer = false
        noteDraft = ""
        editingNoteID = nil
    }

    private func toolButton(_ image: String, _ help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle(active: active))
        .help(help)
        .accessibilityLabel(help)
    }

    /// Applies a picker choice only when the user makes it, so updating the shown value leaves the text alone.
    private func formatChoice<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<WordProcessorSession, Value>,
        apply: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { session[keyPath: keyPath] },
            set: { value in
                guard isWorkspaceVisible, value != session[keyPath: keyPath] else { return }
                session[keyPath: keyPath] = value
                apply(value)
            }
        )
    }

    /// Applies a custom color only when the user picks one.
    private func customColor(_ selection: Binding<Color>, apply: @escaping (Color?) -> Void) -> Binding<Color> {
        Binding(
            get: { selection.wrappedValue },
            set: { color in
                guard isWorkspaceVisible, color != selection.wrappedValue else { return }
                selection.wrappedValue = color
                apply(color)
            }
        )
    }

    private func colorMenu(
        title: String,
        systemImage: String,
        selection: Binding<Color>,
        swatches: [(String, Color)],
        clearTitle: String? = nil,
        apply: @escaping (Color?) -> Void
    ) -> some View {
        Menu {
            ForEach(swatches, id: \.0) { name, color in
                Button(name) { apply(color) }
            }
            if let clearTitle {
                Button(clearTitle) { apply(nil) }
            }
            Divider()
            ColorPicker("Custom", selection: customColor(selection, apply: apply), supportsOpacity: false)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(title)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 8)
            .frame(height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(OfficeToolbarButtonStyle())
        .fixedSize()
        .help(title)
    }
}

@MainActor
final class WordProcessorSession: ObservableObject, OfficeClosableDocument {
    @Published var fileName = "Untitled"
    @Published var placedImages: [PlacedImageItem] = []
    @Published var selectedImageID: UUID?
    @Published var fileURL: URL?
    @Published var isDirty = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published var fontName = "System"
    @Published var fontSize: CGFloat = 14
    @Published var textColor = Color.primary
    @Published var styleName = "Body"
    @Published var lineSpacing = 1.0
    @Published var spellChecking = true
    @Published var revision = 0
    @Published var notes: [WordDocumentNote] = []
    @Published var formatState = WordFormatState()
    /// Document-view scale. 1 is 100%. Each open document keeps its own value.
    @Published var magnification: CGFloat = 1

    static let styleChoices = ["Body", "Title", "Heading 1", "Heading 2", "Heading 3"]
    static let minMagnification: CGFloat = 0.1
    static let maxMagnification: CGFloat = 10
    private static let magnificationSteps: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5, 6, 8, 10]

    var magnificationPercent: Int { Int((magnification * 100).rounded()) }

    func zoomIn() {
        let next = Self.magnificationSteps.first { $0 > magnification + 0.005 } ?? Self.maxMagnification
        setMagnification(next)
    }

    func zoomOut() {
        let next = Self.magnificationSteps.last { $0 < magnification - 0.005 } ?? Self.minMagnification
        setMagnification(next)
    }

    func setMagnification(_ value: CGFloat) {
        guard value.isFinite else { return }
        magnification = min(max(value, Self.minMagnification), Self.maxMagnification)
        applyMagnification()
    }

    /// Scales the page so it fits the document view.
    func fitPage() {
        guard let textView, let scroll = textView.enclosingScrollView else { return }
        // Clip frame stays the visible document area. contentSize can jump after magnification changes.
        let visible = scroll.contentView.frame.size
        let layoutWidth = max(visible.width, 1)
        let page = WordPageGeometry(bounds: CGRect(x: 0, y: 0, width: layoutWidth, height: WordPageGeometry.minimumHeight(width: layoutWidth))).page
        guard page.width > 1, page.height > 1, visible.width > 1, visible.height > 1 else { return }
        let scaleX = visible.width / (page.width + WordPageGeometry.gap * 2)
        let scaleY = visible.height / (page.height + WordPageGeometry.gap * 2)
        setMagnification(min(scaleX, scaleY))
        textView.scroll(.zero)
    }

    /// Gives the document scroll view this document's magnification.
    func applyMagnification() {
        guard let scroll = textView?.enclosingScrollView else { return }
        scroll.allowsMagnification = true
        scroll.minMagnification = Self.minMagnification
        scroll.maxMagnification = Self.maxMagnification
        if abs(scroll.magnification - magnification) > 0.0005 {
            scroll.magnification = magnification
            applyImageWrap()
        }
    }

    /// Follows trackpad magnification so the percentage stays current.
    func syncMagnification(from scroll: NSScrollView) {
        guard scroll === textView?.enclosingScrollView else { return }
        let scale = scroll.magnification
        guard scale.isFinite, scale > 0, abs(scale - magnification) > 0.0005 else { return }
        magnification = min(max(scale, Self.minMagnification), Self.maxMagnification)
    }

    weak var textView: NSTextView?
    private var accessedURL: URL?
    private(set) var applying = false
    var editorWasShown = false
    private var pendingText: NSAttributedString?
    let extras = WordExtras()

    var stashedText: NSAttributedString? { pendingText }

    func report(_ message: String?, error: Bool = false) {
        setStatus(message, error: error)
    }

    func stashText() {
        guard let textView else { return }
        finishBandEdit()
        commitDrawingEdit()
        extras.preview = nil
        extras.placing = nil
        pendingText = NSAttributedString(attributedString: textView.attributedString())
        TextViewUndoCleanup.clear(textView, manager: textView.undoManager)
        self.textView = nil
    }

    /// Keeps the document text when its editor leaves the window.
    func detach(_ view: NSTextView) {
        guard textView === view else { return }
        extras.pageChrome?.endEditing(refocus: false)
        pendingText = NSAttributedString(attributedString: view.attributedString())
        textView = nil
    }

    var closePromptName: String { fileName }
    var closeSaveError: String? { status }

    /// An untitled document with nothing in it has nothing to save.
    var hasUnsavedChanges: Bool {
        guard isDirty else { return false }
        guard fileURL == nil else { return true }
        let length = textView?.textStorage?.length ?? pendingText?.length ?? 0
        return length > 0 || !placedImages.isEmpty || !notes.isEmpty || !extras.drawings.isEmpty || !extras.bands.isEmpty
    }

    func prepareForClose() { finishBandEdit() }

    func discardUnsavedChanges() {
        isDirty = false
    }

    func attach(_ textView: NSTextView) {
        let reattached = self.textView !== textView
        self.textView = textView
        quietly {
            applyImageWrap()
            if let pendingText {
                textView.textStorage?.setAttributedString(pendingText)
                self.pendingText = nil
            } else if reattached, textView.string.isEmpty {
                textView.font = NSFont.systemFont(ofSize: 14)
                textView.textColor = .black
                textView.typingAttributes[.foregroundColor] = NSColor.black
            }
            normalizeTextColor(textView)
        }
        if reattached {
            DispatchQueue.main.async { [weak self] in
                self?.fitCanvas()
                self?.refreshDecorations()
                self?.extras.canvas?.sync()
            }
        }
    }

    /// Gives runs without a fixed color black text, and leaves chosen colors alone.
    private func normalizeTextColor(_ textView: NSTextView) {
        guard let storage = textView.textStorage, storage.length > 0 else { return }
        var runs: [NSRange] = []
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            let color = value as? NSColor
            if color == nil || color == NSColor.textColor || color == NSColor.labelColor || color == NSColor.controlTextColor {
                runs.append(range)
            }
        }
        guard !runs.isEmpty else { return }
        storage.beginEditing()
        for range in runs { storage.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        storage.endEditing()
    }

    /// Changes the text view without counting it as an edit by the user.
    func quietly(_ change: () -> Void) {
        let wasApplying = applying
        applying = true
        change()
        applying = wasApplying
    }

    func noteEdit(in view: NSTextView) {
        guard !applying, editorWasShown, textView === view, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
        isDirty = true
    }

    func saveNote(id: UUID?, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let id, let index = notes.firstIndex(where: { $0.id == id }) {
            notes[index].text = trimmed
        } else {
            notes.append(WordDocumentNote(id: UUID(), text: trimmed))
        }
        isDirty = true
        setStatus("Note saved.", error: false)
    }

    func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        isDirty = true
        setStatus("Note deleted.", error: false)
    }

    func newDocument() {
        guard OfficeClosePrompt.confirmClose(self) else { return }
        stopAccessing()
        applying = true
        pendingText = nil
        textView?.string = ""
        placedImages = []
        selectedImageID = nil
        notes = []
        extras.canvas?.endEditing()
        extras.reset()
        fitCanvas()
        textView?.undoManager?.removeAllActions()
        refreshDecorations()
        extras.canvas?.sync()
        textView?.font = NSFont.systemFont(ofSize: 14)
        textView?.textColor = .black
        textView?.typingAttributes[.foregroundColor] = NSColor.black
        applying = false
        fileURL = nil
        fileName = "Untitled"
        isDirty = false
        revision += 1
        setStatus("New document.", error: false)
        if let textView {
            textView.window?.makeFirstResponder(textView)
        }
    }

    func openFromPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a document"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func openDropped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            guard let url else { return }
            DispatchQueue.main.async { self.open(url: url) }
        }
        return true
    }

    func open(url: URL) {
        guard OfficeClosePrompt.confirmClose(self) else { return }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        do {
            let embedded = WordExtrasStore.embeddedRecord(at: url)
            let record = embedded?.record ?? WordExtrasStore.load(for: url)
            let attributed: NSAttributedString
            if let embedded {
                attributed = try NSAttributedString(data: WordExport.removingBands(fromRTF: embedded.data), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            } else if let rich = record?.richText, let text = NSAttributedString(rtf: rich, documentAttributes: nil) {
                attributed = text
            } else if record?.bands != nil, url.pathExtension.lowercased() == "rtfd", let package = try? FileWrapper(url: url),
                      let inner = package.fileWrappers?["TXT.rtf"], let rtf = inner.regularFileContents {
                package.removeFileWrapper(inner)
                package.addRegularFile(withContents: WordExport.removingBands(fromRTF: rtf), preferredFilename: "TXT.rtf")
                attributed = NSAttributedString(rtfdFileWrapper: package, documentAttributes: nil) ?? NSAttributedString()
            } else {
                attributed = try Self.readDocument(url)
            }
            let extracted = Self.extractImages(from: attributed)
            let saved = record?.images ?? []
            var body = extracted.text
            let type = Self.documentType(for: url)
            if !saved.isEmpty, type == .rtfd || type == .webArchive {
                let trimmed = NSMutableAttributedString(attributedString: body)
                if type == .webArchive, trimmed.string.hasSuffix("\n") {
                    trimmed.deleteCharacters(in: NSRange(location: trimmed.length - 1, length: 1))
                }
                for _ in saved where trimmed.string.hasSuffix("\n") {
                    trimmed.deleteCharacters(in: NSRange(location: trimmed.length - 1, length: 1))
                }
                body = trimmed
            }
            applying = true
            let restored = WordListLayout.restoringStyles(in: restoreExtras(record, into: body))
            if record == nil { extras.bands = WordExport.readBands(at: url) }
            if !extras.bands.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    _ = self?.makePagination()
                    self?.textView?.needsDisplay = true
                }
            }
            if let textView {
                textView.undoManager?.removeAllActions()
                textView.textStorage?.setAttributedString(restored)
                normalizeTextColor(textView)
                pendingText = nil
            } else {
                pendingText = restored
            }
            placedImages = saved.isEmpty ? extracted.images : saved
            selectedImageID = nil
            notes = DocumentNoteSidecar.load([WordDocumentNote].self, beside: url) ?? []
            applyImageWrap()
            applying = false
            refreshDecorations()
            fitCanvas()
            extras.canvas?.sync()
            if accessed { accessedURL = url }
            fileURL = url
            fileName = url.lastPathComponent
            OfficeSaveFolder.shared.rememberFile(url)
            isDirty = false
            setStatus("Opened \(url.lastPathComponent).", error: false)
            revision += 1
        } catch {
            if accessed { url.stopAccessingSecurityScopedResource() }
            setStatus("Could not open \(url.lastPathComponent).", error: true)
        }
    }

    func save() {
        let suggested = saveName()
        guard let chosen = OfficeSaveFolder.shared.saveURL(fileURL: fileURL, suggestedName: suggested, documents: true) else {
            guard OfficeSaveFolder.shared.chooseFolder() != nil else { return }
            save()
            return
        }
        guard let url = OfficeSaveFolder.shared.lastingSaveURL(chosen, suggestedName: suggested) else { return }
        guard write(to: url) else { return }
        adopt(url)
    }

    /// Saves this tab into `folder`. Overwrites a file of the same name; otherwise asks for the name.
    func saveIntoFolder(_ folder: URL) {
        let name = saveName()
        let untitled = fileURL == nil || fileName.isEmpty || fileName == "Untitled"
        let destination = folder.appendingPathComponent(name)
        if !untitled, FileManager.default.fileExists(atPath: destination.path) {
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            guard write(to: destination) else { return }
            adopt(destination)
            return
        }
        DocumentTabSaveDrag.shared.end()
        saveAs(folder: folder)
    }

    func saveAs(format: String? = nil, folder: URL? = nil) {
        finishBandEdit()
        var suggested = saveName()
        if let format {
            suggested = (suggested as NSString).deletingPathExtension + "." + format
        }
        guard let (url, chosen) = OfficeSaveAsPanel.run(suggestedName: suggested, formats: OfficeSaveFormat.word, fallback: "rtf", folder: folder) else { return }
        if chosen.isExport {
            TransferStatus.beginExport(title: "Exporting document…", detail: url.lastPathComponent, fraction: nil)
            exportCopy(to: url, format: chosen.ext)
            return
        }
        TransferStatus.beginExport(title: "Saving document…", detail: url.lastPathComponent, fraction: nil)
        guard write(to: url) else {
            TransferStatus.fail("Couldn’t save document", detail: url.lastPathComponent)
            return
        }
        adopt(url)
        TransferStatus.succeed("Saved \(url.lastPathComponent)")
    }

    private func exportCopy(to url: URL, format: String) {
        commitDrawingEdit()
        let data: Data?
        if format == "pdf" {
            data = pdfDocumentData()
        } else {
            updateFields(silent: true)
            data = WordExport.epub(documentText, title: documentTitle, author: Self.author, images: placedImages)
        }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data, !data.isEmpty, (try? data.write(to: url, options: .atomic)) != nil else {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
            TransferStatus.fail("Couldn’t export document", detail: url.lastPathComponent)
            return
        }
        setStatus("Saved a copy as \(url.lastPathComponent).", error: false)
        TransferStatus.succeed("Exported \(url.lastPathComponent)")
        if format == "pdf" {
            PDFTabStore.shared.open(url: url)
            NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
        }
    }

    private func saveName() -> String {
        if let fileURL { return fileURL.lastPathComponent }
        if fileName.isEmpty || fileName == "Untitled" { return "Document.rtf" }
        return fileName
    }

    private func adopt(_ url: URL) {
        if fileURL != url {
            stopAccessing()
            if url.startAccessingSecurityScopedResource() {
                accessedURL = url
            }
            fileURL = url
            fileName = url.lastPathComponent
        }
        OfficeSaveFolder.shared.noteSaved(url, documentsPage: .dagodocs)
    }

    /// Saves the document as a PDF and opens that PDF in the PDF viewer.
    func saveAsPDF() {
        writePrintedPDF(panelMessage: "Save this document as a PDF")
    }

    /// Asks where to save the printed pages as a PDF, then opens that PDF.
    func printAsPDF() {
        writePrintedPDF(panelMessage: "Print this document as a PDF")
    }

    private func writePrintedPDF(panelMessage: String) {
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Document" : stem) + ".pdf"
        commitDrawingEdit()
        let data = pdfDocumentData()
        OfficePDFExport.saveAndOpen(suggestedName: suggested, message: panelMessage) { url in
            let wrote = !data.isEmpty && (try? data.write(to: url, options: .atomic)) != nil
            setStatus(wrote ? "Saved \(url.lastPathComponent)." : "Could not save \(url.lastPathComponent).", error: !wrote)
            return wrote
        }
    }

    /// Saves the document as a spreadsheet and opens it in Spreadsheet.
    func exportToSpreadsheet() {
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Document" : stem) + ".csv"
        let text = textView?.string ?? pendingText?.string ?? ""
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .commaSeparatedText,
            message: "Export this document to DagoDigits"
        ) { url in
            let csv = OfficeExport.csv(from: OfficeExport.rows(fromText: text))
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                setStatus("Exported \(url.lastPathComponent).", error: false)
                return true
            } catch {
                setStatus("Could not export \(url.lastPathComponent).", error: true)
                return false
            }
        }
    }

    func undo() {
        if let band = extras.pageChrome?.editor {
            if band.undoManager?.canUndo == true { band.undoManager?.undo(); extras.pageChrome?.store(); refreshFormatState() }
            return
        }
        commitDrawingEdit()
        guard let manager = textView?.undoManager, manager.canUndo else { return }
        manager.undo()
        isDirty = true
        refreshDecorations()
    }

    func redo() {
        if let band = extras.pageChrome?.editor {
            if band.undoManager?.canRedo == true { band.undoManager?.redo(); extras.pageChrome?.store(); refreshFormatState() }
            return
        }
        commitDrawingEdit()
        guard let manager = textView?.undoManager, manager.canRedo else { return }
        manager.redo()
        isDirty = true
        refreshDecorations()
    }

    var hasCopiedDrawing: Bool {
        extras.clipboardDrawing != nil && extras.clipboardChangeCount == NSPasteboard.general.changeCount
    }

    func editSelectedDrawing() {
        guard let drawing = extras.selectedDrawing else { return }
        if drawing.kind == .chart {
            present(.chart(id: drawing.id))
        } else if drawing.kind.holdsText {
            extras.editingDrawingID = drawing.id
            extras.canvas?.sync()
        }
    }

    func cut() {
        if extras.selectedDrawing != nil {
            copy()
            deleteSelectedDrawing()
            return
        }
        formatView?.cut(nil)
    }

    func copy() {
        if let drawing = extras.selectedDrawing {
            NSPasteboard.general.clearContents()
            extras.clipboardDrawing = drawing
            extras.clipboardChangeCount = NSPasteboard.general.changeCount
            return
        }
        formatView?.copy(nil)
    }

    func paste() {
        if hasCopiedDrawing, var drawing = extras.clipboardDrawing {
            drawing.id = UUID()
            drawing.frame.origin.x += 16
            drawing.frame.origin.y += 16
            extras.clipboardDrawing = drawing
            addDrawing(drawing)
            return
        }
        formatView?.paste(nil)
    }

    func printDocument() {
        printPages()
    }

    func showFind() {
        guard let textView else { return }
        finishBandEdit()
        textView.window?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        textView.performTextFinderAction(item)
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
    }

    func checkSpelling() {
        checkSpellingNow()
    }

    func toggleSpellChecking() {
        guard let textView else { return }
        spellChecking.toggle()
        textView.isContinuousSpellCheckingEnabled = spellChecking
    }

    func toggleSuperscript() {
        toggleScript(1)
    }

    func toggleSubscript() {
        toggleScript(-1)
    }

    func clearFormatting() {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        let range = formattingRange(in: textView)
        let font = NSFont.systemFont(ofSize: 14)
        if range.length == 0 {
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.black]
        } else if let storage = textView.textStorage {
            storage.addAttributes([
                .font: font,
                .foregroundColor: NSColor.black,
                .underlineStyle: 0,
                .strikethroughStyle: 0,
                .superscript: 0,
                .backgroundColor: NSColor.clear
            ], range: range)
        }
        fontName = "System"
        fontSize = 14
        isDirty = true
    }

    func copyFormat() {
        toggleClone()
    }

    func noteSelectionChange() {
        sanitizeTypingAttributes()
        refreshFormatState()
        guard NSEvent.pressedMouseButtons == 0 else { return }
        applyCloneIfReady()
    }

    func applyHighlight(_ color: NSColor) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        textView.window?.makeFirstResponder(textView)
        let range = textView.selectedRange()
        if color == .clear {
            if range.length == 0 {
                textView.typingAttributes.removeValue(forKey: .backgroundColor)
            } else {
                textView.textStorage?.removeAttribute(.backgroundColor, range: range)
            }
        } else if range.length == 0 {
            textView.typingAttributes[.backgroundColor] = color
        } else {
            textView.textStorage?.addAttribute(.backgroundColor, value: color, range: range)
        }
        isDirty = true
    }

    func applyStyle(_ name: String) {
        guard !applying else { return }
        styleHeading(name)
        refreshFormatState()
    }

    func changeIndent(_ delta: CGFloat) {
        let shift: (NSMutableParagraphStyle) -> Void = { style in
            style.headIndent = max(0, style.headIndent + delta)
            style.firstLineHeadIndent = max(0, style.firstLineHeadIndent + delta)
        }
        if let textView, formatView === textView, let storage = textView.textStorage {
            // List items change level, and any plain paragraphs selected with them keep their own indent.
            let paragraphs = WordListLayout.paragraphs(in: textView.selectedRange(), of: storage.string as NSString)
            let plain = paragraphs.filter { WordListLayout.inTable($0, storage) || WordListLayout.line(at: $0, in: storage) == nil }
            if plain.count < paragraphs.count {
                let level = delta > 0 ? 1 : -1
                let movable = plain.filter { paragraph in
                    guard paragraph.length > 0 else { return false }
                    let style = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
                    return delta > 0 || (style?.headIndent ?? 0) > 0 || (style?.firstLineHeadIndent ?? 0) > 0
                }
                if movable.isEmpty {
                    changeListLevel(level)
                } else {
                    groupEdits("Indent") {
                        for paragraph in movable {
                            mark(paragraph, name: "Indent") { WordRunFormat.updateParagraphStyle(in: $0, range: paragraph, shift) }
                        }
                        changeListLevel(level)
                    }
                }
                refreshFormatState()
                return
            }
        }
        updateParagraph(shift)
    }

    func applyLineSpacing(_ multiple: Double) {
        guard !applying else { return }
        updateParagraph { style in
            style.lineHeightMultiple = CGFloat(multiple)
        }
    }

    func insertImage() {
        guard textView != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .gif, .heic]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        placeImage(at: url)
    }

    func deleteSelectedImage() {
        guard let id = selectedImageID else { return }
        placedImages.removeAll { $0.id == id }
        selectedImageID = nil
        isDirty = true
        applyImageWrap()
    }

    func placeImage(at url: URL) {
        let inset = textView?.textContainerInset ?? NSSize(width: 18, height: 16)
        let origin = CGPoint(x: inset.width + 18 + CGFloat(placedImages.count * 16), y: inset.height + 20 + CGFloat(placedImages.count * 16))
        guard let item = PlacedImageItem.load(url: url, at: origin) else { return }
        placedImages.append(item)
        selectedImageID = item.id
        isDirty = true
        applyImageWrap()
    }

    /// Moves Word text around images according to each picture's Wrap choice.
    func applyImageWrap() {
        guard let textView, let container = textView.textContainer else { return }
        let inset = textView.textContainerInset
        let scrollY = textView.visibleRect.minY
        var paths: [NSBezierPath] = []
        for image in placedImages {
            let rect = CGRect(
                x: image.x - inset.width,
                y: image.y - inset.height + scrollY,
                width: image.width,
                height: image.height
            )
            switch image.wrap {
            case "None", "Through", "In Background":
                continue
            case "Before":
                paths.append(NSBezierPath(rect: CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, container.size.width - rect.minX), height: rect.height)))
            case "After":
                paths.append(NSBezierPath(rect: CGRect(x: 0, y: rect.minY, width: rect.maxX, height: rect.height)))
            default:
                paths.append(NSBezierPath(rect: rect.insetBy(dx: -6, dy: -4)))
            }
        }
        container.exclusionPaths = paths
    }

    /// Pulls image attachments out of the document so they can be moved, rotated, and resized.
    private static func extractImages(from attributed: NSAttributedString) -> (text: NSAttributedString, images: [PlacedImageItem]) {
        let text = NSMutableAttributedString(attributedString: attributed)
        var images: [PlacedImageItem] = []
        var index = 0
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let image = attachment.image ?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0) }
            guard let image, let item = PlacedImageItem.make(from: image, at: CGPoint(x: 36 + index * 16, y: 36 + index * 16)) else { return }
            images.append(item)
            index += 1
            _ = range
        }
        if !images.isEmpty {
            var ranges: [NSRange] = []
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard let attachment = value as? NSTextAttachment else { return }
                let image = attachment.image ?? attachment.fileWrapper?.regularFileContents.flatMap { NSImage(data: $0) }
                guard image != nil else { return }
                ranges.append(range)
            }
            for range in ranges.reversed() {
                text.deleteCharacters(in: range)
            }
        }
        return (text, images)
    }

    func insertTable(columns: Int, rows: Int) {
        guard let textView else { return }
        let columnCount = max(1, columns)
        let rowCount = max(1, rows)
        let table = NSTextTable()
        table.numberOfColumns = columnCount
        table.collapsesBorders = true
        let result = NSMutableAttributedString()
        let font = currentFont() ?? NSFont.systemFont(ofSize: fontSize)
        let columnWidth = 100 / CGFloat(columnCount)
        for row in 0..<rowCount {
            for column in 0..<columnCount {
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setBorderColor(.separatorColor)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(4, type: .absoluteValueType, for: .padding)
                block.setValue(columnWidth, type: .percentageValueType, for: .width)
                let paragraph = NSMutableParagraphStyle()
                paragraph.textBlocks = [block]
                result.append(NSAttributedString(string: "\n", attributes: [
                    .font: font,
                    .foregroundColor: NSColor.black,
                    .paragraphStyle: paragraph
                ]))
            }
        }
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: NSParagraphStyle.default]
        var lead = 0
        if range.location > 0 {
            let previous = ns.character(at: range.location - 1)
            if previous != 10 && previous != 12 && previous != 0x2029 {
                var before = WordMark.strip(textView.textStorage?.attributes(at: range.location - 1, effectiveRange: nil) ?? plain)
                before.removeValue(forKey: .superscript)
                before.removeValue(forKey: .attachment)
                result.insert(NSAttributedString(string: "\n", attributes: before), at: 0)
                lead = 1
            }
        }
        // A plain paragraph after the table keeps later typing out of its cells.
        result.append(NSAttributedString(string: "\n", attributes: plain))
        guard edit(range, with: result, name: "Insert Table", select: false) else { return }
        textView.setSelectedRange(NSRange(location: range.location + lead, length: 0))
        if let storage = textView.textStorage, range.location + lead < storage.length {
            textView.typingAttributes = WordMark.strip(storage.attributes(at: range.location + lead, effectiveRange: nil))
        }
        focusEditor()
        isDirty = true
    }

    func applyFont(_ name: String) {
        updateFonts { WordRunFormat.font($0, family: name) }
    }

    func applyFontSize(_ size: CGFloat) {
        updateFonts { WordRunFormat.font($0, size: size) }
    }

    func toggleTrait(_ trait: NSFontTraitMask) {
        let on = !currentFontTraits().contains(trait)
        updateFonts { WordRunFormat.font($0, trait: trait, on: on) }
    }

    func toggleUnderline() {
        toggleAttribute(.underlineStyle, onValue: NSUnderlineStyle.single.rawValue)
    }

    func toggleStrike() {
        toggleAttribute(.strikethroughStyle, onValue: NSUnderlineStyle.single.rawValue)
    }

    func align(_ alignment: NSTextAlignment) {
        updateParagraph { $0.alignment = alignment }
    }

    func toggleList(ordered: Bool) {
        finishBandEdit()
        toggleManagedList(ordered: ordered)
        refreshFormatState()
    }

    func applyTextColor(_ color: NSColor) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        textView.window?.makeFirstResponder(textView)
        let range = textView.selectedRange()
        if range.length == 0 {
            textView.typingAttributes[.foregroundColor] = color
        } else {
            textView.textStorage?.addAttribute(.foregroundColor, value: color, range: range)
        }
        isDirty = true
    }

    private func toggleAttribute(_ key: NSAttributedString.Key, onValue: Int) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        let range = textView.selectedRange()
        guard range.length > 0 else {
            let current = textView.typingAttributes[key] as? Int ?? 0
            textView.typingAttributes[key] = current == 0 ? onValue : 0
            isDirty = true
            return
        }
        guard let storage = textView.textStorage, NSMaxRange(range) <= storage.length else { return }
        let current = storage.attribute(key, at: range.location, effectiveRange: nil) as? Int ?? 0
        if current != 0 {
            storage.addAttribute(key, value: 0, range: range)
        } else {
            // Runs that already have their own line style keep it.
            var runs: [NSRange] = []
            storage.enumerateAttribute(key, in: range) { value, run, _ in
                if (value as? Int ?? 0) == 0 { runs.append(run) }
            }
            storage.beginEditing()
            for run in runs { storage.addAttribute(key, value: onValue, range: run) }
            storage.endEditing()
        }
        isDirty = true
    }

    /// Changes each selected run's own font, leaving its other attributes alone.
    private func updateFonts(_ change: (NSFont) -> NSFont) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        let target = textView.selectedRange()
        let fallback = NSFont.systemFont(ofSize: fontSize)
        if target.length == 0 {
            let font = change(currentFont() ?? fallback)
            textView.typingAttributes[.font] = font
            if (textView.textStorage?.length ?? 0) == 0 { textView.font = font }
        } else if let storage = textView.textStorage {
            WordRunFormat.updateFonts(in: storage, range: target, fallback: fallback, change)
        }
        isDirty = true
    }

    private func currentFont() -> NSFont? {
        guard let textView = formatView else { return nil }
        let range = textView.selectedRange()
        if range.length > 0 {
            return textView.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        }
        return textView.typingAttributes[.font] as? NSFont ?? textView.font
    }

    private func currentFontTraits() -> NSFontTraitMask {
        guard let font = currentFont() else { return [] }
        return NSFontManager.shared.traits(of: font)
    }

    private func formattingRange(in textView: NSTextView) -> NSRange {
        let range = textView.selectedRange()
        if range.length > 0 { return range }
        return (textView.string as NSString).lineRange(for: range)
    }

    private func toggleScript(_ direction: Int) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        let range = textView.selectedRange()
        let current: Int
        if range.length > 0 {
            current = textView.textStorage?.attribute(.superscript, at: range.location, effectiveRange: nil) as? Int ?? 0
        } else {
            current = textView.typingAttributes[.superscript] as? Int ?? 0
        }
        let next = current == direction ? 0 : direction
        if range.length == 0 {
            if next == 0 {
                textView.typingAttributes.removeValue(forKey: .superscript)
            } else {
                textView.typingAttributes[.superscript] = next
            }
        } else if let storage = textView.textStorage, NSMaxRange(range) <= storage.length {
            // Footnote and endnote markers stay raised.
            var runs: [NSRange] = []
            storage.enumerateAttributes(in: range) { attributes, run, _ in
                if attributes[WordMark.noteRef] == nil, attributes[WordMark.noteNumber] == nil { runs.append(run) }
            }
            storage.beginEditing()
            for run in runs {
                if next == 0 {
                    storage.removeAttribute(.superscript, range: run)
                } else {
                    storage.addAttribute(.superscript, value: next, range: run)
                }
            }
            storage.endEditing()
        }
        isDirty = true
    }

    private func formatChanged(_ view: NSTextView) {
        if view !== textView { extras.pageChrome?.store() }
        refreshFormatState()
    }

    private func updateParagraph(_ change: (NSMutableParagraphStyle) -> Void) {
        guard let textView = formatView else { return }
        defer { formatChanged(textView) }
        let range = (textView.string as NSString).paragraphRange(for: textView.selectedRange())
        let existing = (range.length > 0
            ? textView.textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
            : textView.typingAttributes[.paragraphStyle]) as? NSParagraphStyle
        let style = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        change(style)
        if range.length == 0 {
            textView.typingAttributes[.paragraphStyle] = style
        } else if let storage = textView.textStorage {
            let ns = storage.string as NSString
            for paragraph in WordListLayout.paragraphs(in: range, of: ns) where paragraph.length > 0 {
                WordRunFormat.updateParagraphStyle(in: storage, range: paragraph, change)
            }
            if textView.selectedRange().length == 0 { textView.typingAttributes[.paragraphStyle] = style }
        }
        isDirty = true
    }

    @discardableResult
    private func write(to url: URL) -> Bool {
        finishBandEdit()
        commitDrawingEdit()
        updateFields(silent: true)
        var extrasData = extrasRecord()
        let storage = NSMutableAttributedString(attributedString: textView?.textStorage ?? pendingText ?? NSAttributedString(string: ""))
        let type = Self.documentType(for: url)
        let ext = url.pathExtension.lowercased()
        let bands = exportBands()
        // Other formats drop attachments, so the extras record carries pictures for them.
        for item in placedImages where type == .rtfd || type == .webArchive {
            guard let rendered = item.renderedImage() else { continue }
            let attachment = NSTextAttachment()
            attachment.image = rendered
            attachment.bounds = CGRect(x: 0, y: 0, width: item.width, height: item.height)
            storage.append(NSAttributedString(string: "\n"))
            storage.append(NSAttributedString(attachment: attachment))
        }
        do {
            let full = NSRange(location: 0, length: storage.length)
            var data: Data
            if ext == "md" || ext == "markdown" || type == .html {
                data = type == .html
                    ? WordExport.html(storage, title: documentTitle, bands: bands, images: placedImages, file: url.lastPathComponent)
                    : Data(WordExport.markdown(storage).utf8)
                if !extrasData.isEmpty || Self.hasFormatting(storage) {
                    extrasData.richText = try storage.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                }
            } else {
                var attributes: [NSAttributedString.DocumentAttributeKey: Any] = [.documentType: type]
                if type == .plain { attributes[.characterEncoding] = String.Encoding.utf8.rawValue }
                data = try storage.data(from: full, documentAttributes: attributes)
            }
            if type == .officeOpenXML { data = WordExport.addingBands(bands, toDocx: WordExport.fixingHangingIndents(inDocx: data)) }
            if type == .openDocument { data = WordExport.addingBands(bands, toODT: data) }
            let record = type == .rtf ? WordExtrasStore.trimmedForRTF(extrasData) : extrasData
            if type == .rtf {
                data = WordExport.addingBands(bands, toRTF: data)
                data = WordExtrasStore.embed(record, inRTF: data)
            }
            let started = accessedURL?.standardizedFileURL == url.standardizedFileURL
                ? false
                : url.startAccessingSecurityScopedResource()
            var fingerprint = data
            if type == .rtfd, let package = FileWrapper(serializedRepresentation: data) {
                // RTFD is a folder package on disk.
                if let existing = try? url.resourceValues(forKeys: [.isRegularFileKey]), existing.isRegularFile == true {
                    try FileManager.default.removeItem(at: url)
                }
                if !bands.isEmpty, let inner = package.fileWrappers?["TXT.rtf"], let rtf = inner.regularFileContents {
                    package.removeFileWrapper(inner)
                    package.addRegularFile(withContents: WordExport.addingBands(bands, toRTF: rtf), preferredFilename: "TXT.rtf")
                }
                try package.write(to: url, options: .atomic, originalContentsURL: nil)
                fingerprint = (try? Data(contentsOf: url.appendingPathComponent("TXT.rtf"))) ?? data
            } else {
                try data.write(to: url, options: .atomic)
            }
            DocumentNoteSidecar.save(notes, beside: url)
            WordExtrasStore.save(record, contents: fingerprint, for: url)
            if started { url.stopAccessingSecurityScopedResource() }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
            return true
        } catch {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
            return false
        }
    }

    private static func hasFormatting(_ text: NSAttributedString) -> Bool {
        guard text.length > 0 else { return false }
        var runs = 0
        var styled = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, stop in
            runs += 1
            let font = attributes[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
            if runs > 1 || traits.contains(.bold) || traits.contains(.italic) || attributes[.underlineStyle] != nil
                || attributes[.strikethroughStyle] != nil || attributes[.backgroundColor] != nil || attributes[.link] != nil
                || (paragraph?.alignment ?? .natural) != .natural && paragraph?.alignment != .left
                || (paragraph?.headIndent ?? 0) > 0 || !(paragraph?.textBlocks.isEmpty ?? true) {
                styled = true
                stop.pointee = true
            }
        }
        return styled
    }

    /// Header and footer for other apps, with every field but the page numbers filled in.
    private func exportBands() -> WordPageBands {
        func fill(_ data: Data?) -> Data? {
            guard let data else { return nil }
            let text = NSMutableAttributedString(attributedString: WordPageBands.decode(data))
            let values = [("{date}", DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)),
                          ("{title}", documentTitle), ("{file}", fileName)]
            for (token, value) in values {
                while true {
                    let found = (text.string as NSString).range(of: token)
                    guard found.location != NSNotFound else { break }
                    text.replaceCharacters(in: found, with: value)
                    if value.contains(token) { break }
                }
            }
            return WordPageBands.encode(text)
        }
        return WordPageBands(header: fill(extras.bands.header), footer: fill(extras.bands.footer))
    }

    private static func documentType(for url: URL) -> NSAttributedString.DocumentType {
        switch url.pathExtension.lowercased() {
        case "rtf": return .rtf
        case "rtfd": return .rtfd
        case "html", "htm", "xhtml", "shtml": return .html
        case "doc", "dot": return .docFormat
        case "docx", "docm", "dotx", "dotm": return .officeOpenXML
        case "odt", "ott": return .openDocument
        case "webarchive": return .webArchive
        case "wordml": return .wordML
        default: return .plain
        }
    }

    /// Tries the matching document type, then the other word-processor types, then plain text.
    private static func readDocument(_ url: URL) throws -> NSAttributedString {
        let preferred = documentType(for: url)
        let ext = url.pathExtension.lowercased()
        if ext == "md" || ext == "markdown", let markdown = readPlainText(url) {
            return WordExport.readMarkdown(markdown)
        }
        if preferred == .rtfd,
           let flat = try? Data(contentsOf: url, options: [.mappedIfSafe]), flat.starts(with: Data("rtfd".utf8)),
           let text = try? NSAttributedString(data: flat, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil) {
            return text
        }
        var types: [NSAttributedString.DocumentType] = [preferred]
        for type: NSAttributedString.DocumentType in [.rtf, .rtfd, .html, .docFormat, .officeOpenXML, .openDocument, .wordML, .webArchive, .plain] where !types.contains(type) {
            types.append(type)
        }
        var lastError: Error?
        for type in types {
            do {
                let text = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
                if type == .plain || !text.string.isEmpty || preferred == type {
                    if type != preferred && type != .plain && text.string.isEmpty { continue }
                    if type == .plain && preferred != .plain && !looksLikeText(url) { continue }
                    return text
                }
            } catch {
                lastError = error
            }
        }
        if let plain = readPlainText(url) {
            return NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        }
        throw lastError ?? CocoaError(.fileReadCorruptFile)
    }

    private static func looksLikeText(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return false }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) || data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return true
        }
        return !data.prefix(4096).contains(0)
    }

    private static func readPlainText(_ url: URL) -> String? {
        guard looksLikeText(url), let data = try? Data(contentsOf: url) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return nil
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

/// Undo keeps targets without retaining them. A text view that leaves the window
/// must drop those actions, or the next Undo messages freed memory and DD stops.
enum TextViewUndoCleanup {
    static func clear(_ textView: NSTextView, manager: UndoManager? = nil) {
        let undo = manager ?? textView.undoManager
        undo?.removeAllActions(withTarget: textView)
        if let storage = textView.textStorage {
            undo?.removeAllActions(withTarget: storage)
        }
        manager?.removeAllActions()
    }
}

/// Clicking the document text clears the image selection, so Delete edits the text again.
final class WordBodyTextView: NSTextView {
    weak var wordSession: WordProcessorSession?
    let canvas = WordDrawingCanvas()
    let chrome = WordPageChrome()
    private var selectionBeforeBandClick: NSRange?
    private var paginating = false

    override func mouseDown(with event: NSEvent) {
        guard let session = wordSession else { super.mouseDown(with: event); return }
        let clicked = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let hit = chrome.bandHit(at: clicked) {
            if let kept = selectionBeforeBandClick, NSMaxRange(kept) <= (string as NSString).length {
                setSelectedRange(kept)
            }
            selectionBeforeBandClick = nil
            chrome.editingPage = hit.page
            chrome.beginEditing(footer: hit.footer)
            return
        }
        selectionBeforeBandClick = event.clickCount == 1 && chrome.area(at: clicked) != nil ? selectedRange() : nil
        chrome.endEditing(refocus: false)
        session.selectedImageID = nil
        session.deselectDrawing()
        if event.modifierFlags.contains(.command), let storage = textStorage, storage.length > 0,
           let layoutManager, let textContainer {
            let point = convert(event.locationInWindow, from: nil)
            let origin = textContainerOrigin
            let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            var fraction: CGFloat = 0
            let glyph = layoutManager.glyphIndex(for: local, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
            let box = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
            let index = layoutManager.characterIndexForGlyph(at: glyph)
            if box.insetBy(dx: -2, dy: -1).contains(local), session.followLink(at: index, external: true) { return }
        }
        super.mouseDown(with: event)
        if session.extras.formatPainter { session.applyCloneIfReady(clicked: true) }
    }

    override func paste(_ sender: Any?) {
        guard let session = wordSession else { super.paste(sender); return }
        session.sanitizeTypingAttributes()
        let board = NSPasteboard.general
        var rich: NSAttributedString?
        if let data = board.data(forType: .rtf) { rich = NSAttributedString(rtf: data, documentAttributes: nil) }
        if rich == nil, let string = board.string(forType: .string) {
            rich = NSAttributedString(string: string, attributes: WordMark.strip(typingAttributes))
        }
        session.extras.pendingPaste = rich
        defer { session.extras.pendingPaste = nil }
        if session.extras.recordChanges, selectedRange().length > 0 {
            _ = session.willChange(self, range: selectedRange(), replacement: "")
        }
        super.paste(sender)
    }

    override func cut(_ sender: Any?) {
        guard let session = wordSession, session.extras.recordChanges, selectedRange().length > 0 else { super.cut(sender); return }
        let range = selectedRange()
        copy(sender)
        _ = session.willChange(self, range: range, replacement: "")
        setSelectedRange(NSRange(location: min(range.location, (string as NSString).length), length: 0))
    }

    override func setFrameSize(_ requested: NSSize) {
        // Each page keeps a fixed paper height. Extra content adds pages below.
        applyPageMetrics(width: requested.width)
        if !paginating {
            chrome.pageCount = measuredPageCount(width: requested.width)
        }
        let pages = max(1, chrome.pageCount)
        let floor = WordPageGeometry.documentHeight(pageCount: pages, viewWidth: requested.width)
        let newSize = NSSize(width: requested.width, height: max(floor, chrome.minimumHeight))
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        canvas.frame = NSRect(origin: .zero, size: newSize)
        chrome.layout()
        if changed { needsDisplay = true }
    }

    override func didChangeText() {
        super.didChangeText()
        refreshPages()
    }

    /// Sizes the editor to whole pages and keeps the text container tall enough to paginate.
    func refreshPages() {
        guard !paginating else { return }
        paginating = true
        defer { paginating = false }
        applyPageMetrics(width: bounds.width)
        if let container = textContainer {
            container.heightTracksTextView = false
            if container.size.height < 100_000 {
                container.containerSize = NSSize(width: max(container.size.width, 40), height: CGFloat.greatestFiniteMagnitude)
            }
            layoutManager?.ensureLayout(for: container)
        }
        var pages = measuredPageCount(width: bounds.width)
        settleObjects(onto: &pages)
        chrome.pageCount = pages
        wordSession?.extras.pageCount = pages
        let height = max(WordPageGeometry.documentHeight(pageCount: pages, viewWidth: bounds.width), chrome.minimumHeight)
        if abs(frame.height - height) > 0.5 {
            super.setFrameSize(NSSize(width: frame.width, height: height))
        }
        canvas.frame = bounds
        chrome.layout()
        needsDisplay = true
    }

    private func applyPageMetrics(width: CGFloat) {
        let geometry = WordPageGeometry(bounds: CGRect(x: 0, y: 0, width: max(width, 1), height: 1), pageCount: chrome.pageCount)
        if let layout = layoutManager as? WordLayoutManager {
            let changed = abs(layout.pageContentHeight - geometry.contentHeight) > 0.5 || abs(layout.pageStride - geometry.pageStride) > 0.5
            layout.pageContentHeight = geometry.contentHeight
            layout.pageStride = geometry.pageStride
            if changed { layout.relayout() }
        }
        if let container = textContainer {
            container.heightTracksTextView = false
            container.containerSize = NSSize(width: max(geometry.content.width, 40), height: CGFloat.greatestFiniteMagnitude)
        }
        let inset = geometry.inset
        if abs(textContainerInset.width - inset.width) > 0.5 || abs(textContainerInset.height - inset.height) > 0.5 {
            textContainerInset = inset
        }
    }

    private func measuredPageCount(width: CGFloat) -> Int {
        let geometry = WordPageGeometry(bounds: CGRect(x: 0, y: 0, width: max(width, 1), height: 1), pageCount: 1)
        guard let layout = layoutManager, let container = textContainer else { return 1 }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        var pages = 1
        if geometry.pageStride > 1, used.height > 0 || used.maxY > 0 {
            pages = max(1, geometry.pageIndex(containingContainerY: max(0, used.maxY - 0.5)) + 1)
        }
        if let storage = textStorage, storage.length > 0,
           (storage.string as NSString).character(at: storage.length - 1) == 12 {
            pages += 1
        }
        let objectBottom = objectBottomY()
        while WordPageGeometry.documentHeight(pageCount: pages, viewWidth: width) < objectBottom + WordPageGeometry.gap {
            pages += 1
            if pages > 2000 { break }
        }
        return pages
    }

    private func objectBottomY() -> CGFloat {
        let imageBottom = wordSession?.placedImages.map(\.frame.maxY).max() ?? 0
        let drawingBottom = wordSession?.extras.drawings.map(\.frame.maxY).max() ?? 0
        return max(imageBottom, drawingBottom)
    }

    /// Moves a table-height image or text box onto the next page when it fits there.
    private func settleObjects(onto pages: inout Int) {
        guard let session = wordSession else { return }
        var geometry = WordPageGeometry(bounds: bounds, pageCount: max(pages, 1))
        var moved = false
        for index in session.placedImages.indices {
            var image = session.placedImages[index]
            if let nextY = settledY(top: image.y, height: image.height, geometry: geometry) {
                image.y = nextY
                session.placedImages[index] = image
                moved = true
            }
        }
        for index in session.extras.drawings.indices {
            var drawing = session.extras.drawings[index]
            if let nextY = settledY(top: drawing.frame.minY, height: drawing.frame.height, geometry: geometry) {
                drawing.frame.origin.y = nextY
                session.extras.drawings[index] = drawing
                moved = true
            }
        }
        if moved {
            session.applyImageWrap()
            geometry = WordPageGeometry(bounds: bounds, pageCount: max(pages, 1))
        }
        let bottom = objectBottomY()
        while WordPageGeometry.documentHeight(pageCount: pages, viewWidth: bounds.width) < bottom + WordPageGeometry.gap {
            pages += 1
            if pages > 2000 { break }
        }
        _ = geometry
    }

    private func settledY(top: CGFloat, height: CGFloat, geometry: WordPageGeometry) -> CGFloat? {
        guard height > 1, height <= geometry.contentHeight + 0.5 else { return nil }
        let page = geometry.pageIndex(containingViewY: top)
        let content = geometry.content(on: page)
        let bottom = top + height
        let overflows = bottom > content.maxY + 0.5 || top < content.minY - 0.5
        guard overflows else { return nil }
        let next = page + (top < content.minY - 0.5 ? 0 : 1)
        let destination = geometry.content(on: next)
        // The next page may not exist yet; place the object at that page's content top.
        if next >= geometry.pageCount {
            let frame = geometry.pageFrame(next)
            return frame.minY + geometry.marginY
        }
        return destination.minY
    }

    override func drawBackground(in rect: NSRect) {
        chrome.draw(in: rect)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        chrome.updateHover(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        chrome.updateHover(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawMarks(in: dirtyRect)
    }

    private func drawMarks(in dirtyRect: NSRect) {
        guard let session = wordSession, let storage = textStorage, storage.length > 0,
              let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let ns = storage.string as NSString
        var area = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        area.origin.x = 0
        area.size.width = max(container.size.width, 1)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        var search = visible
        while search.length > 0 {
            let found = ns.range(of: WordPagination.pageBreak, options: .literal, range: search)
            if found.location == NSNotFound { break }
            let glyph = layout.glyphIndexForCharacter(at: found.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let y = origin.y + line.maxY - 1
            let path = NSBezierPath()
            path.move(to: CGPoint(x: origin.x, y: y))
            path.line(to: CGPoint(x: bounds.width - origin.x, y: y))
            path.setLineDash([6, 4], count: 2, phase: 0)
            path.lineWidth = 1
            NSColor.systemBlue.setStroke()
            path.stroke()
            let next = found.location + 1
            search = NSRange(location: next, length: NSMaxRange(visible) - next)
        }

        guard session.extras.showFormattingMarks else { return }
        let color = NSColor(srgbRed: 0.25, green: 0.45, blue: 0.85, alpha: 0.85)
        for index in visible.location..<NSMaxRange(visible) {
            let c = ns.character(at: index)
            let symbol: String
            switch c {
            case 10, 13, 0x2029: symbol = "¶"
            case 0x2028: symbol = "↵"
            case 9: symbol = "→"
            case 32: symbol = "·"
            case 0xA0: symbol = "°"
            default: continue
            }
            if !session.extras.showChanges, WordMark.value(WordMark.change, at: index, in: storage) == WordMark.changeDelete { continue }
            let glyph = layout.glyphIndexForCharacter(at: index)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let location = layout.location(forGlyphAt: glyph)
            let font = (storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 14)
            let markFont = NSFont.systemFont(ofSize: min(font.pointSize, 28))
            let text = NSAttributedString(string: symbol, attributes: [.font: markFont, .foregroundColor: color])
            let size = text.size()
            var x = origin.x + line.minX + location.x
            if c == 32 {
                let box = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                x = origin.x + box.midX - size.width / 2
            }
            let y = origin.y + line.minY + location.y - markFont.ascender
            text.draw(at: CGPoint(x: x, y: y))
        }
    }
}

/// Delete or Forward Delete removes the selected Word image.
@MainActor
private enum WordImageDeleteMonitor {
    static weak var session: WordProcessorSession?
    static var isActive = false
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isActive, event.keyCode == 51 || event.keyCode == 117, !event.isARepeat else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard flags.isEmpty, NSApp.modalWindow == nil else { return event }
            guard session?.selectedImageID != nil else { return event }
            session?.deleteSelectedImage()
            return nil
        }
    }
}

/// Minus, an editable percentage, and plus for the DagoDocs document view.
private struct WordMagnificationControl: View {
    @ObservedObject var session: WordProcessorSession
    @State private var draft = "100"
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 6) {
            zoomOutButton
            percentField
            zoomInButton
        }
        .onAppear { showCurrent() }
        .onChange(of: session.magnificationPercent) { _, _ in
            if !editing { showCurrent() }
        }
        .onChange(of: editing) { _, isEditing in
            if !isEditing { commit() }
        }
    }

    private var zoomOutButton: some View {
        Button {
            finishTyping()
            session.zoomOut()
        } label: {
            Image(systemName: "minus").frame(width: 12)
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .disabled(session.magnification <= WordProcessorSession.minMagnification + 0.001)
        .help("Zoom out")
        .accessibilityLabel("Zoom out")
    }

    private var zoomInButton: some View {
        Button {
            finishTyping()
            session.zoomIn()
        } label: {
            Image(systemName: "plus").frame(width: 12)
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .disabled(session.magnification >= WordProcessorSession.maxMagnification - 0.001)
        .help("Zoom in")
        .accessibilityLabel("Zoom in")
    }

    private var percentField: some View {
        HStack(spacing: 1) {
            TextField("100", text: $draft)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 36)
                .focused($editing)
                .onSubmit { finishTyping() }
                .onExitCommand {
                    showCurrent()
                    editing = false
                }
                .accessibilityLabel("DagoDocs magnification percent")
            Text("%")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .help("Type a magnification from 10% to 1000% and press Return")
    }

    private func finishTyping() {
        guard editing else { return }
        commit()
        editing = false
    }

    private func showCurrent() {
        draft = String(session.magnificationPercent)
    }

    private func commit() {
        let cleaned = draft
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(cleaned), value.isFinite, value > 0,
           value != Double(session.magnificationPercent) {
            session.setMagnification(CGFloat(value / 100))
        }
        showCurrent()
    }
}

/// Keeps zoom from changing the scroll view's fitting size and stretching the editor.
private final class WordDocumentScrollView: NSScrollView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
}

private struct WordTextView: NSViewRepresentable {
    @ObservedObject var session: WordProcessorSession
    var isActive: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = WordDocumentScrollView()
        scroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = WordProcessorSession.minMagnification
        scroll.maxMagnification = WordProcessorSession.maxMagnification
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(white: 0.88, alpha: 1)
        let storage = NSTextStorage()
        let layout = WordLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        context.coordinator.storage = storage
        let textView = WordBodyTextView(frame: NSRect(origin: .zero, size: scroll.contentSize), textContainer: container)
        textView.appearance = NSAppearance(named: .aqua)
        scroll.appearance = NSAppearance(named: .aqua)
        textView.wordSession = session
        textView.canvas.session = session
        session.extras.canvas = textView.canvas
        textView.addSubview(textView.canvas)
        textView.canvas.frame = textView.bounds
        textView.chrome.body = textView
        textView.chrome.session = session
        session.extras.pageChrome = textView.chrome
        context.coordinator.observe(scroll)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.usesFindBar = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.backgroundColor = .white
        textView.textColor = .black
        textView.insertionPointColor = .black
        textView.drawsBackground = true
        textView.textContainerInset = WordPageGeometry(bounds: textView.bounds).inset
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.refreshPages()
        scroll.documentView = textView
        scroll.isHidden = !isActive
        context.coordinator.isActive = isActive
        if isActive { session.editorWasShown = true }
        session.attach(textView)
        session.applyMagnification()
        textView.delegate = context.coordinator
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.delegate = nil
        (textView as? WordBodyTextView)?.canvas.endEditing()
        (textView as? WordBodyTextView)?.chrome.endEditing(refocus: false)
        coordinator.session.extras.editOrigin = nil
        coordinator.session.extras.editingDrawingID = nil
        coordinator.session.detach(textView)
        coordinator.undoManager.removeAllActions(withTarget: coordinator.session)
        TextViewUndoCleanup.clear(textView, manager: coordinator.undoManager)
        textView.undoManager?.removeAllActions(withTarget: textView)
        if let storage = textView.textStorage {
            textView.undoManager?.removeAllActions(withTarget: storage)
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.session = session
        context.coordinator.isActive = isActive
        if isActive { session.editorWasShown = true }
        if let body = scroll.documentView as? WordBodyTextView {
            body.wordSession = session
            body.canvas.session = session
            session.extras.canvas = body.canvas
            body.chrome.session = session
            session.extras.pageChrome = body.chrome
            body.canvas.needsDisplay = true
        }
        scroll.backgroundColor = NSColor(white: 0.88, alpha: 1)
        if scroll.isHidden == isActive { scroll.isHidden = !isActive }
        if let textView = scroll.documentView as? NSTextView {
            session.attach(textView)
            session.quietly {
                textView.backgroundColor = .white
                if textView.typingAttributes[.foregroundColor] == nil {
                    textView.typingAttributes[.foregroundColor] = NSColor.black
                }
                textView.insertionPointColor = .black
                if textView.isHidden == isActive { textView.isHidden = !isActive }
            }
            if !isActive, let chrome = session.extras.pageChrome, chrome.editor != nil {
                DispatchQueue.main.async { [weak chrome, weak textView] in
                    guard let chrome, let textView, textView.isHidden || textView.enclosingScrollView?.isHidden == true else { return }
                    chrome.endEditing(refocus: false)
                    if textView.window?.firstResponder === textView { textView.window?.makeFirstResponder(nil) }
                }
            }
            if !isActive, textView.window?.firstResponder === textView {
                textView.window?.makeFirstResponder(nil)
            }
            session.syncMagnification(from: scroll)
            session.applyMagnification()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var session: WordProcessorSession
        var isActive = false
        let undoManager = UndoManager()
        var storage: NSTextStorage?
        private var frameObserver: NSObjectProtocol?

        func observe(_ scroll: NSScrollView) {
            let clip = scroll.contentView
            clip.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak self, weak clip] _ in
                guard let self, let clip, let textView = clip.documentView as? NSTextView else { return }
                let scroll = clip.enclosingScrollView
                // Keep the page at its 100% layout width. Clip bounds and contentSize change with magnification.
                let width = scroll?.contentView.frame.width ?? clip.frame.width
                if width > 1, abs(textView.frame.width - width) > 0.5 {
                    textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
                }
                let session = self.session
                MainActor.assumeIsolated {
                    if let scroll { session.syncMagnification(from: scroll) }
                    session.fitCanvas()
                }
            }
        }

        deinit {
            if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            let session = session
            return MainActor.assumeIsolated {
                guard !session.applying else { return true }
                return session.willChange(textView, range: affectedCharRange, replacement: replacementString)
            }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let session = session
            return MainActor.assumeIsolated { session.handleListCommand(commandSelector, in: textView) }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let session = session
            MainActor.assumeIsolated {
                let command = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                if !session.followLink(at: charIndex, external: command) {
                    textView.setSelectedRange(NSRange(location: charIndex, length: 0))
                }
            }
            return true
        }

        init(session: WordProcessorSession) {
            self.session = session
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let session = session
            let active = isActive
            MainActor.assumeIsolated {
                if !session.applying { session.didChange() }
                if active { session.noteEdit(in: view) }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            Task { @MainActor in
                session.noteSelectionChange()
            }
        }
    }
}

/// Table size grid. Cells highlight from the upper left through the hovered row and column.
private struct WordTablePicker: View {
    var onPick: (Int, Int) -> Void
    var onMoreOptions: () -> Void

    private let columns = 10
    private let rows = 15
    private let cell: CGFloat = 16

    @State private var hoverColumns = 0
    @State private var hoverRows = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Table")
                .font(.headline)
            ZStack {
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<columns, id: \.self) { column in
                                cellView(column: column, row: row)
                            }
                        }
                    }
                }
                if hoverColumns > 0, hoverRows > 0 {
                    Text("\(hoverColumns) x \(hoverRows)")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white)
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                Rectangle()
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 1)
            )
            Button("More Options...") { onMoreOptions() }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(width: 196)
    }

    private func cellView(column: Int, row: Int) -> some View {
        let highlighted = column < hoverColumns && row < hoverRows
        return Rectangle()
            .fill(highlighted ? Color(red: 0.20, green: 0.45, blue: 0.95) : Color.white)
            .frame(width: cell, height: cell)
            .overlay(
                Rectangle()
                    .strokeBorder(Color.black.opacity(0.28), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    hoverColumns = column + 1
                    hoverRows = row + 1
                }
            }
            .onTapGesture {
                onPick(column + 1, row + 1)
            }
    }
}

/// Custom table size when the grid is not enough.
private struct WordTableOptionsSheet: View {
    @Binding var columns: Int
    @Binding var rows: Int
    var onInsert: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Insert Table")
                .font(.headline)
            Stepper("Columns: \(columns)", value: $columns, in: 1...20)
            Stepper("Rows: \(rows)", value: $rows, in: 1...40)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Insert") { onInsert() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 280)
    }
}

/// Formatting changes that adjust each run of text on its own.
enum WordRunFormat {
    static func updateFonts(in text: NSMutableAttributedString, range: NSRange, fallback: NSFont, _ change: (NSFont) -> NSFont) {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return }
        var runs: [(NSRange, NSFont)] = []
        text.enumerateAttribute(.font, in: range) { value, run, _ in
            let current = (value as? NSFont) ?? fallback
            runs.append((run, change(current)))
        }
        text.beginEditing()
        for (run, font) in runs { text.addAttribute(.font, value: font, range: run) }
        text.endEditing()
    }

    static func updateParagraphStyle(in text: NSMutableAttributedString, range: NSRange, _ change: (NSMutableParagraphStyle) -> Void) {
        guard range.length > 0, NSMaxRange(range) <= text.length else { return }
        var runs: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: range) { value, run, _ in
            let style = ((value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            change(style)
            runs.append((run, (style.copy() as? NSParagraphStyle) ?? style))
        }
        text.beginEditing()
        for (run, style) in runs { text.addAttribute(.paragraphStyle, value: style, range: run) }
        text.endEditing()
    }

    static func font(_ font: NSFont, size: CGFloat) -> NSFont {
        guard font.pointSize != size else { return font }
        return NSFontManager.shared.convert(font, toSize: size)
    }

    static func font(_ font: NSFont, trait: NSFontTraitMask, on: Bool) -> NSFont {
        let manager = NSFontManager.shared
        let traits = manager.traits(of: font)
        guard traits.contains(trait) != on else { return font }
        let next = on ? manager.convert(font, toHaveTrait: trait) : manager.convert(font, toNotHaveTrait: trait)
        // Some families, such as Futura, have no bold italic face. Keep the other trait there.
        let others = NSFontTraitMask([.boldFontMask, .italicFontMask]).subtracting(trait)
        guard manager.traits(of: next).intersection(others) == traits.intersection(others) else { return font }
        return next
    }

    /// Moves a font to another family with the same size, weight, and slant.
    static func font(_ font: NSFont, family name: String) -> NSFont {
        let manager = NSFontManager.shared
        let size = font.pointSize
        let base: NSFont
        if name == "System" || name == "System Rounded" {
            base = NSFont.systemFont(ofSize: size)
        } else if name == "SF Mono" {
            base = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        } else {
            base = NSFont(name: name, size: size)
                ?? manager.font(withFamily: name, traits: [], weight: 5, size: size)
                ?? NSFont.systemFont(ofSize: size)
        }
        if base.familyName == font.familyName { return font }
        let traits = manager.traits(of: font)
        var next = base
        for trait: NSFontTraitMask in [.boldFontMask, .italicFontMask] where traits.contains(trait) {
            next = self.font(next, trait: trait, on: true)
        }
        return next
    }
}
