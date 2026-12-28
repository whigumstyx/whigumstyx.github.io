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
            OfficeSaveArea(usesDocumentsFolder: true, save: { session.save() }, saveAs: { session.saveAs() })
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            formatBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            ZStack {
                Color(white: 0.90)
                ZStack {
                    Color.white
                    WordTextView(session: session, isActive: isWorkspaceVisible)
                    PlacedImageBoard(
                        images: $session.placedImages,
                        selectedID: $session.selectedImageID,
                        cornerResizeOnly: true,
                        onChange: {
                            session.isDirty = true
                            session.applyImageWrap()
                        }
                    )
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
            }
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
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible { session.editorWasShown = true }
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
            ButtonBarItems(bar: "word.file", entries: Self.fileBarEntries, spacing: 10) { id in
                wordFileButton(id)
            }
            if let status = session.status {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("word.file", title: "Word File Buttons", entries: Self.fileBarEntries)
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
        case "export":
            Menu("Export") {
                Button("Export to PDF") { session.saveAsPDF() }
                Button("Export to Spreadsheet") { session.exportToSpreadsheet() }
            }
            .menuStyle(.button)
            .buttonStyle(EmulatorBarButtonStyle())
        default: EmptyView()
        }
    }

    private var formatBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            standardToolRow
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            formatToolRow
        }
        .background(appearance.themeTemplate.chromeBackground)
    }

    private static let toolBarEntries = [
        ButtonBarEntry(id: "new", title: "New", group: 0),
        ButtonBarEntry(id: "open", title: "Open", group: 0),
        ButtonBarEntry(id: "save", title: "Save", group: 0),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF", group: 0),
        ButtonBarEntry(id: "print", title: "Print", group: 0),
        ButtonBarEntry(id: "cut", title: "Cut", group: 1),
        ButtonBarEntry(id: "copy", title: "Copy", group: 1),
        ButtonBarEntry(id: "paste", title: "Paste", group: 1),
        ButtonBarEntry(id: "copyFormat", title: "Copy format", group: 1),
        ButtonBarEntry(id: "clearFormat", title: "Clear formatting", group: 1),
        ButtonBarEntry(id: "undo", title: "Undo", group: 2),
        ButtonBarEntry(id: "redo", title: "Redo", group: 2),
        ButtonBarEntry(id: "find", title: "Find", group: 3),
        ButtonBarEntry(id: "spelling", title: "Spelling", group: 3),
        ButtonBarEntry(id: "spellAsYouType", title: "Spell check as you type", group: 3),
        ButtonBarEntry(id: "table", title: "Insert table", group: 4),
        ButtonBarEntry(id: "image", title: "Insert image", group: 4),
        ButtonBarEntry(id: "note", title: "Note", group: 4),
        ButtonBarEntry(id: "exportSheet", title: "Export to Spreadsheet", group: 4)
    ]

    private var standardToolRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            ButtonBarItems(bar: "word.tools", entries: Self.toolBarEntries, spacing: 2, showsDividers: true) { id in
                wordToolButton(id)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .customizableButtonBar("word.tools", title: "Word Toolbar", entries: Self.toolBarEntries)
    }

    @ViewBuilder
    private func wordToolButton(_ id: String) -> some View {
        switch id {
        case "new": toolButton("doc.badge.plus", "New") { OfficeDocumentStore.shared.addWord() }
        case "open": toolButton("folder", "Open") { OfficeDocumentStore.shared.openWordFromPanel() }
        case "save": toolButton("square.and.arrow.down", "Save") { session.save() }
        case "savePDF": toolButton("arrow.down.doc", "Save as PDF") { session.saveAsPDF() }
        case "print": toolButton("printer", "Print") { session.printDocument() }
        case "cut": toolButton("scissors", "Cut") { session.cut() }
        case "copy": toolButton("doc.on.doc", "Copy") { session.copy() }
        case "paste": toolButton("clipboard", "Paste") { session.paste() }
        case "copyFormat": toolButton("paintbrush", "Copy format") { session.copyFormat() }
        case "clearFormat": toolButton("eraser", "Clear formatting") { session.clearFormatting() }
        case "undo": toolButton("arrow.uturn.backward", "Undo") { session.undo() }
        case "redo": toolButton("arrow.uturn.forward", "Redo") { session.redo() }
        case "find": toolButton("magnifyingglass", "Find") { session.showFind() }
        case "spelling": toolButton("text.badge.checkmark", "Spelling") { session.checkSpelling() }
        case "spellAsYouType": toolButton("checkmark.circle", "Spell check as you type", active: session.spellChecking) { session.toggleSpellChecking() }
        case "table": tableInsertButton
        case "image": toolButton("photo", "Insert image") { session.insertImage() }
        case "note": toolButton("note.text", "Note", active: showNoteComposer) { beginWordNote(nil) }
        case "exportSheet": toolButton("square.and.arrow.up", "Export to Spreadsheet") { session.exportToSpreadsheet() }
        default: EmptyView()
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
        ButtonBarEntry(id: "outdent", title: "Decrease indent", group: 3),
        ButtonBarEntry(id: "indent", title: "Increase indent", group: 3),
        ButtonBarEntry(id: "lineSpacing", title: "Line spacing", group: 3)
    ]

    private var formatToolRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            ButtonBarItems(bar: "word.format", entries: Self.formatBarEntries, spacing: 4, showsDividers: true) { id in
                wordFormatButton(id)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .customizableButtonBar("word.format", title: "Word Format Buttons", entries: Self.formatBarEntries)
    }

    @ViewBuilder
    private func wordFormatButton(_ id: String) -> some View {
        switch id {
        case "style":
            Picker("Style", selection: $session.styleName) {
                ForEach(WordProcessorSession.styleChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 132)
            .controlSize(.large)
            .onChange(of: session.styleName) { _, name in if isWorkspaceVisible { session.applyStyle(name) } }
            .help("Paragraph style")
        case "font":
            Picker("Font", selection: $session.fontName) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 152)
            .controlSize(.large)
            .onChange(of: session.fontName) { _, name in if isWorkspaceVisible { session.applyFont(name) } }
            .help("Font")
        case "size":
            Picker("Size", selection: $session.fontSize) {
                ForEach([9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36], id: \.self) { size in
                    Text("\(size) pt").tag(CGFloat(size))
                }
            }
            .labelsHidden()
            .frame(width: 80)
            .controlSize(.large)
            .onChange(of: session.fontSize) { _, size in if isWorkspaceVisible { session.applyFontSize(size) } }
            .help("Font size")
        case "bold": toolButton("bold", "Bold") { session.toggleTrait(.boldFontMask) }
        case "italic": toolButton("italic", "Italic") { session.toggleTrait(.italicFontMask) }
        case "underline": toolButton("underline", "Underline") { session.toggleUnderline() }
        case "strike": toolButton("strikethrough", "Strikethrough") { session.toggleStrike() }
        case "superscript": toolButton("textformat.superscript", "Superscript") { session.toggleSuperscript() }
        case "subscript": toolButton("textformat.subscript", "Subscript") { session.toggleSubscript() }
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
        case "alignLeft": toolButton("text.alignleft", "Align left") { session.align(.left) }
        case "alignCenter": toolButton("text.aligncenter", "Align center") { session.align(.center) }
        case "alignRight": toolButton("text.alignright", "Align right") { session.align(.right) }
        case "justify": toolButton("text.justify", "Justify") { session.align(.justified) }
        case "bullets": toolButton("list.bullet", "Bulleted list") { session.toggleList(ordered: false) }
        case "numbers": toolButton("list.number", "Numbered list") { session.toggleList(ordered: true) }
        case "outdent": toolButton("decrease.indent", "Decrease indent") { session.changeIndent(-18) }
        case "indent": toolButton("increase.indent", "Increase indent") { session.changeIndent(18) }
        case "lineSpacing":
            Picker("Line spacing", selection: $session.lineSpacing) {
                Text("1.0").tag(1.0)
                Text("1.15").tag(1.15)
                Text("1.5").tag(1.5)
                Text("2.0").tag(2.0)
            }
            .labelsHidden()
            .frame(width: 72)
            .controlSize(.large)
            .onChange(of: session.lineSpacing) { _, spacing in if isWorkspaceVisible { session.applyLineSpacing(spacing) } }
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
        .buttonStyle(OfficeToolbarButtonStyle())
        .help("Insert table")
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
                .background(active ? appearance.mailboxIconColor.opacity(0.16) : Color.clear)
        }
        .buttonStyle(OfficeToolbarButtonStyle())
        .help(help)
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

    static let styleChoices = ["Body", "Title", "Heading 1", "Heading 2", "Heading 3"]

    weak var textView: NSTextView?
    private var accessedURL: URL?
    private(set) var applying = false
    var editorWasShown = false
    private var pendingText: NSAttributedString?
    private var copiedFormat: [NSAttributedString.Key: Any]?
    private var formatPainterActive = false

    func stashText() {
        guard let textView else { return }
        pendingText = NSAttributedString(attributedString: textView.attributedString())
        TextViewUndoCleanup.clear(textView, manager: textView.undoManager)
        self.textView = nil
    }

    /// Keeps the document text when its editor leaves the window.
    func detach(_ view: NSTextView) {
        guard textView === view else { return }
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
        return length > 0 || !placedImages.isEmpty || !notes.isEmpty
    }

    func prepareForClose() {}

    func discardUnsavedChanges() {
        isDirty = false
    }

    func attach(_ textView: NSTextView) {
        self.textView = textView
        quietly {
            applyImageWrap()
            if let pendingText {
                textView.textStorage?.setAttributedString(pendingText)
                self.pendingText = nil
            } else if textView.string.isEmpty {
                textView.font = NSFont.systemFont(ofSize: 14)
                textView.textColor = .black
                textView.typingAttributes[.foregroundColor] = NSColor.black
            }
        }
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
            let attributed = try Self.readDocument(url)
            let extracted = Self.extractImages(from: attributed)
            applying = true
            if let textView {
                textView.textStorage?.setAttributedString(extracted.text)
                pendingText = nil
            } else {
                pendingText = extracted.text
            }
            placedImages = extracted.images
            selectedImageID = nil
            notes = DocumentNoteSidecar.load([WordDocumentNote].self, beside: url) ?? []
            applyImageWrap()
            applying = false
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

    func saveAs() {
        let panel = NSSavePanel()
        let types = OfficeFileKind.wordSaveTypes
        panel.allowedContentTypes = types
        panel.allowsOtherFileTypes = false
        panel.canSelectHiddenExtension = true
        panel.isExtensionHidden = false
        let suggested = saveName()
        panel.nameFieldStringValue = suggested
        if let current = OfficeFileKind.saveType(for: URL(fileURLWithPath: suggested), in: types) {
            panel.allowedContentTypes = [current] + types.filter { $0 != current }
        }
        panel.message = "Choose a file type and a place to save"
        panel.canCreateDirectories = true
        OfficeSaveFolder.shared.prepareSavePanel(panel, documents: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard write(to: url) else { return }
        adopt(url)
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
        OfficeSaveFolder.shared.noteSaved(url)
    }

    /// Saves the document as a PDF and opens that PDF in the PDF viewer.
    func saveAsPDF() {
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Document" : stem) + ".pdf"
        let text = textView?.attributedString() ?? NSAttributedString(string: "")
        OfficePDFExport.saveAndOpen(suggestedName: suggested) { url in
            let wrote = OfficePDFExport.writeWordPDF(text, to: url)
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
            message: "Export this document to a spreadsheet"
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

    func undo() { textView?.undoManager?.undo() }
    func redo() { textView?.undoManager?.redo() }

    func cut() { textView?.cut(nil) }
    func copy() { textView?.copy(nil) }
    func paste() { textView?.paste(nil) }

    func printDocument() {
        guard let textView else { return }
        let printInfo = NSPrintInfo.shared
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        let operation = NSPrintOperation(view: textView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.run()
    }

    func showFind() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
    }

    func checkSpelling() {
        textView?.checkSpelling(nil)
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
        guard let textView else { return }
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
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length > 0, let storage = textView.textStorage {
            copiedFormat = storage.attributes(at: range.location, effectiveRange: nil)
        } else {
            copiedFormat = textView.typingAttributes
        }
        formatPainterActive = true
        setStatus("Select text to apply the copied format.", error: false)
    }

    func noteSelectionChange() {
        guard formatPainterActive, let copiedFormat, let textView else { return }
        let range = textView.selectedRange()
        guard range.length > 0 else { return }
        textView.textStorage?.addAttributes(copiedFormat, range: range)
        formatPainterActive = false
        isDirty = true
    }

    func applyHighlight(_ color: NSColor) {
        guard let textView else { return }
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
        switch name {
        case "Title":
            applyFontSize(28)
            if !(currentFontTraits().contains(.boldFontMask)) { toggleTrait(.boldFontMask) }
        case "Heading 1":
            applyFontSize(22)
            if !(currentFontTraits().contains(.boldFontMask)) { toggleTrait(.boldFontMask) }
        case "Heading 2":
            applyFontSize(18)
            if !(currentFontTraits().contains(.boldFontMask)) { toggleTrait(.boldFontMask) }
        case "Heading 3":
            applyFontSize(16)
            if !(currentFontTraits().contains(.boldFontMask)) { toggleTrait(.boldFontMask) }
        default:
            applyFontSize(14)
        }
    }

    func changeIndent(_ delta: CGFloat) {
        updateParagraph { style in
            style.headIndent = max(0, style.headIndent + delta)
            style.firstLineHeadIndent = max(0, style.firstLineHeadIndent + delta)
        }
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
        let origin = CGPoint(x: 36 + CGFloat(placedImages.count * 16), y: 36 + CGFloat(placedImages.count * 16))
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
                    .paragraphStyle: paragraph
                ]))
            }
        }
        textView.insertText(result, replacementRange: textView.selectedRange())
        isDirty = true
    }

    func applyFont(_ name: String) {
        guard let textView else { return }
        let size = currentFont()?.pointSize ?? fontSize
        let font: NSFont
        if name == "System" {
            font = NSFont.systemFont(ofSize: size)
        } else if name == "System Rounded" {
            font = NSFont.systemFont(ofSize: size)
        } else {
            font = NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size)
        }
        applyFont(font, in: textView)
    }

    func applyFontSize(_ size: CGFloat) {
        guard let textView else { return }
        let current = currentFont() ?? NSFont.systemFont(ofSize: size)
        let resized = NSFont(descriptor: current.fontDescriptor, size: size) ?? NSFont.systemFont(ofSize: size)
        applyFont(resized, in: textView)
    }

    func toggleTrait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let font = currentFont() ?? NSFont.systemFont(ofSize: fontSize)
        let manager = NSFontManager.shared
        let next = manager.traits(of: font).contains(trait)
            ? manager.convert(font, toNotHaveTrait: trait)
            : manager.convert(font, toHaveTrait: trait)
        applyFont(next, in: textView, range: range)
    }

    func toggleUnderline() {
        toggleAttribute(.underlineStyle, onValue: NSUnderlineStyle.single.rawValue)
    }

    func toggleStrike() {
        toggleAttribute(.strikethroughStyle, onValue: NSUnderlineStyle.single.rawValue)
    }

    func align(_ alignment: NSTextAlignment) {
        guard let textView else { return }
        textView.alignLeft(nil)
        switch alignment {
        case .center: textView.alignCenter(nil)
        case .right: textView.alignRight(nil)
        case .justified: textView.alignJustified(nil)
        default: textView.alignLeft(nil)
        }
        isDirty = true
    }

    func toggleList(ordered: Bool) {
        guard let textView else { return }
        let marker = ordered ? "1.\t" : "•\t"
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        let lineRange = ns.lineRange(for: range)
        let line = ns.substring(with: lineRange)
        if line.hasPrefix(marker) || line.hasPrefix("• ") || line.hasPrefix("•\t") {
            let stripped = line
                .replacingOccurrences(of: "•\t", with: "")
                .replacingOccurrences(of: "• ", with: "")
            textView.insertText(stripped, replacementRange: lineRange)
        } else {
            textView.insertText(marker + line, replacementRange: lineRange)
        }
        isDirty = true
    }

    func applyTextColor(_ color: NSColor) {
        guard let textView else { return }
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
        guard let textView else { return }
        let range = textView.selectedRange()
        guard range.length > 0 else {
            let current = textView.typingAttributes[key] as? Int ?? 0
            textView.typingAttributes[key] = current == 0 ? onValue : 0
            isDirty = true
            return
        }
        let current = textView.textStorage?.attribute(key, at: range.location, effectiveRange: nil) as? Int ?? 0
        textView.textStorage?.addAttribute(key, value: current == 0 ? onValue : 0, range: range)
        isDirty = true
    }

    private func applyFont(_ font: NSFont, in textView: NSTextView, range: NSRange? = nil) {
        let target = range ?? textView.selectedRange()
        if target.length == 0 {
            textView.typingAttributes[.font] = font
            textView.font = font
        } else {
            textView.textStorage?.addAttribute(.font, value: font, range: target)
        }
        isDirty = true
    }

    private func currentFont() -> NSFont? {
        guard let textView else { return nil }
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
        guard let textView else { return }
        let range = textView.selectedRange()
        let current: Int
        if range.length > 0 {
            current = textView.textStorage?.attribute(.superscript, at: range.location, effectiveRange: nil) as? Int ?? 0
        } else {
            current = textView.typingAttributes[.superscript] as? Int ?? 0
        }
        if current == direction {
            textView.unscript(nil)
        } else if direction > 0 {
            if current < 0 { textView.unscript(nil) }
            textView.superscript(nil)
        } else {
            if current > 0 { textView.unscript(nil) }
            textView.subscript(nil)
        }
        isDirty = true
    }

    private func updateParagraph(_ change: (NSMutableParagraphStyle) -> Void) {
        guard let textView else { return }
        let range = formattingRange(in: textView)
        let existing = (range.length > 0
            ? textView.textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
            : textView.typingAttributes[.paragraphStyle]) as? NSParagraphStyle
        let style = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        change(style)
        if range.length == 0 {
            textView.typingAttributes[.paragraphStyle] = style
        } else {
            textView.textStorage?.addAttribute(.paragraphStyle, value: style, range: range)
        }
        isDirty = true
    }

    @discardableResult
    private func write(to url: URL) -> Bool {
        let storage = NSMutableAttributedString(attributedString: textView?.textStorage ?? pendingText ?? NSAttributedString(string: ""))
        for item in placedImages {
            guard let rendered = item.renderedImage() else { continue }
            let attachment = NSTextAttachment()
            attachment.image = rendered
            attachment.bounds = CGRect(x: 0, y: 0, width: item.width, height: item.height)
            storage.append(NSAttributedString(string: "\n"))
            storage.append(NSAttributedString(attachment: attachment))
        }
        let type = Self.documentType(for: url)
        do {
            let data = try storage.data(
                from: NSRange(location: 0, length: storage.length),
                documentAttributes: [.documentType: type]
            )
            let started = accessedURL?.standardizedFileURL == url.standardizedFileURL
                ? false
                : url.startAccessingSecurityScopedResource()
            try data.write(to: url, options: .atomic)
            DocumentNoteSidecar.save(notes, beside: url)
            if started { url.stopAccessingSecurityScopedResource() }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
            return true
        } catch {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
            return false
        }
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
private final class WordBodyTextView: NSTextView {
    weak var wordSession: WordProcessorSession?

    override func mouseDown(with event: NSEvent) {
        wordSession?.selectedImageID = nil
        super.mouseDown(with: event)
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

private struct WordTextView: NSViewRepresentable {
    @ObservedObject var session: WordProcessorSession
    var isActive: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        let textView = WordBodyTextView()
        textView.wordSession = session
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
        textView.textContainerInset = NSSize(width: 18, height: 16)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        scroll.isHidden = !isActive
        context.coordinator.isActive = isActive
        if isActive { session.editorWasShown = true }
        session.attach(textView)
        textView.delegate = context.coordinator
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        textView.delegate = nil
        coordinator.session.detach(textView)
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
        (scroll.documentView as? WordBodyTextView)?.wordSession = session
        scroll.backgroundColor = .white
        if scroll.isHidden == isActive { scroll.isHidden = !isActive }
        if let textView = scroll.documentView as? NSTextView {
            session.attach(textView)
            session.quietly {
                textView.backgroundColor = .white
                textView.textColor = .black
                textView.insertionPointColor = .black
                if textView.isHidden == isActive { textView.isHidden = !isActive }
            }
            if !isActive, textView.window?.firstResponder === textView {
                textView.window?.makeFirstResponder(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var session: WordProcessorSession
        var isActive = false
        let undoManager = UndoManager()

        init(session: WordProcessorSession) {
            self.session = session
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidChange(_ notification: Notification) {
            guard isActive, let view = notification.object as? NSTextView else { return }
            let session = session
            MainActor.assumeIsolated {
                session.noteEdit(in: view)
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
