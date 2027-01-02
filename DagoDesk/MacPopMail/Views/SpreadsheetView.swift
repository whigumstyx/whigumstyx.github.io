import AppKit
import Compression
import SwiftUI
import UniformTypeIdentifiers

/// Spreadsheet with a formula bar, editing toolbar, and a cell grid.
struct SpreadsheetView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: SpreadsheetSession
    @State private var dropTargeted = false
    @State private var showFind = false
    @State private var findText = ""
    @FocusState private var cellEditorFocused: Bool
    @FocusState private var findFieldFocused: Bool
    @State private var formulaBarFocused = false
    @State private var formulaFocusToken = 0
    @State private var isEditingCell = false
    @State private var rowDragAnchor: Int?
    @State private var movingSelection = false
    @State private var selectingRange = false
    @State private var dropRow: Int?
    @State private var dropColumn: Int?
    @State private var renamingSheetID: UUID?
    @State private var sheetNameDraft = ""
    @State private var sheetTabWidthEaseReady = false
    @State private var collapsingSheetIDs: Set<UUID> = []
    @State private var gridGrowthScrollToken = 0
    @State private var showNoteComposer = false
    @State private var noteDraft = ""
    @State private var noteAddress = ""
    @State private var activePane = 0
    @State private var scrollLinker = SheetScrollLinker()
    @State private var splitStretch = CGSize.zero
    @State private var splitDragStart: CGSize?

    var body: some View {
        VStack(spacing: 0) {
            fileBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            toolBar
            if showFind {
                findBar
            }
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            formulaBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            ZStack(alignment: .topLeading) {
                Color(white: 0.90)
                ZStack(alignment: .topLeading) {
                    Color.white
                    SheetPageFrame(session: session) { gridBoard }
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                    if showNoteComposer {
                        NoteComposerBar(
                            text: $noteDraft,
                            noteCount: session.noteCount,
                            onSubmit: saveSheetNote,
                            onCancel: closeSheetNote
                        )
                        .frame(maxWidth: .infinity, alignment: .bottom)
                        .background(SheetFieldFocuser())
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(8)
            }
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            sheetTabBar
        }
        .opacity(isWorkspaceVisible ? 1 : 1)
        .background(commandHost)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            placeOrOpenDropped(providers)
        }
        .onAppear {
            if isWorkspaceVisible { session.editorWasShown = true }
            OfficeSaveFolder.shared.restore()
            openPendingSheet()
            SpreadsheetRowDeleteMonitor.isActive = isWorkspaceVisible
            SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = isWorkspaceVisible
            SpreadsheetRowDeleteMonitor.install()
            if isWorkspaceVisible {
                leaveCellEditing()
            }
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            SpreadsheetRowDeleteMonitor.isActive = visible
            SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = visible
            if visible {
                session.editorWasShown = true
                session.formulaText = session.rawText(row: session.selectedRow, column: session.selectedColumn)
                leaveCellEditing()
            } else {
                session.finishBandEdit()
                isEditingCell = false
                cellEditorFocused = false
                SpreadsheetRowDeleteMonitor.isEditingCell = false
            }
        }
        .onChange(of: session.selectedAddress) { _, _ in
            if isEditingCell {
                focusCellEditor()
            }
        }
        .onChange(of: isEditingCell) { _, editing in
            SpreadsheetRowDeleteMonitor.isEditingCell = editing && isWorkspaceVisible
        }
        .onChange(of: session.selectedSheetID) { _, _ in
            leaveCellEditing()
            closeSheetNote()
            SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = isWorkspaceVisible
        }
        .onChange(of: session.fileURL) { _, _ in
            closeSheetNote()
        }
        .onChange(of: session.selectedImageID) { _, id in
            guard id != nil else { return }
            session.selectedChartID = nil
            leaveCellEditing()
            SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = false
            SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = isWorkspaceVisible
        }
        .onChange(of: session.rowCount) { oldCount, newCount in
            if newCount > oldCount {
                gridGrowthScrollToken += 1
            }
        }
        .onChange(of: session.columnCount) { oldCount, newCount in
            if newCount > oldCount {
                gridGrowthScrollToken += 1
            }
        }
        .onChange(of: showFind) { _, showing in
            if showing {
                SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = false
                findFieldFocused = true
            } else if isWorkspaceVisible {
                leaveCellEditing()
            }
        }
        .sheet(isPresented: Binding(
            get: { renamingSheetID != nil },
            set: { if !$0 { renamingSheetID = nil } }
        )) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename Sheet")
                    .font(.headline)
                TextField("Sheet name", text: $sheetNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 240)
                HStack {
                    Spacer()
                    Button("Cancel") { renamingSheetID = nil }
                    Button("Rename") {
                        if let id = renamingSheetID {
                            session.renameSheet(id, to: sheetNameDraft)
                        }
                        renamingSheetID = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenSheetFile)) { note in
            if openPendingSheet() { return }
            guard let path = note.userInfo?["path"] as? String else { return }
            OfficeDocumentStore.shared.openSheet(URL(fileURLWithPath: path))
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailDeleteSheetRow)) { _ in
            guard isWorkspaceVisible, session.selectionKind == .row else { return }
            session.deleteRow()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailClearSheetCells)) { _ in
            guard isWorkspaceVisible, !isEditingCell else { return }
            guard session.selectionKind == .cell || session.selectionKind == .column || session.selectionKind == .range else { return }
            session.clearCell()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailMoveSheetSelection)) { note in
            guard isWorkspaceVisible else { return }
            if session.selectionKind != .cell {
                session.select(row: session.selectedRow, column: session.selectedColumn)
            }
            let rowDelta = Self.noteInt(note, "row")
            let columnDelta = Self.noteInt(note, "column")
            session.moveSelection(rowDelta: rowDelta, columnDelta: columnDelta)
            leaveCellEditing()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailBeginSheetEdit)) { note in
            guard isWorkspaceVisible, session.selectionKind == .cell else { return }
            if let text = note.userInfo?["text"] as? String {
                session.editFormula(text)
            }
            isEditingCell = true
            focusCellEditor()
        }
    }

    private var gridBoard: some View {
        ZStack(alignment: .topLeading) {
            grid
            PlacedImageBoard(
                images: $session.placedImages,
                selectedID: $session.selectedImageID,
                onChange: { session.isDirty = true }
            )
        }
    }

    private var commandHost: some View {
        SheetDialogHost(session: session, isActive: isWorkspaceVisible)
            .onChange(of: session.editingBand) { _, band in
                if band != nil {
                    isEditingCell = false
                    cellEditorFocused = false
                    formulaBarFocused = false
                    SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = false
                    SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = false
                } else if isWorkspaceVisible, !SpreadsheetRowDeleteMonitor.formulaBarWantsFocus {
                    leaveCellEditing()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoSheetCommand)) { note in
                guard isWorkspaceVisible, let command = note.object as? String else { return }
                runSheetCommand(command)
            }
            .onChange(of: session.revealToken) { _, _ in
                gridGrowthScrollToken += 1
            }
            .onChange(of: session.dialog) { _, dialog in
                if dialog != nil {
                    isEditingCell = false
                } else if isWorkspaceVisible {
                    DispatchQueue.main.async { if session.dialog == nil { leaveCellEditing() } }
                }
            }
            .onChange(of: showNoteComposer) { _, showing in
                SpreadsheetRowDeleteMonitor.noteComposerOpen = showing
            }
            .onChange(of: session.extras.split) { _, _ in
                splitStretch = .zero
                activePane = 0
            }
            .onChange(of: session.extras.freeze) { _, _ in
                activePane = 0
            }
            .onDisappear {
                SpreadsheetRowDeleteMonitor.noteComposerOpen = false
            }
    }

    private func runSheetCommand(_ command: String) {
        switch command {
        case "find":
            if showFind { findFieldFocused = true } else { showFind = true }
        case "note":
            beginSheetNote(row: session.selectedRow, column: session.selectedColumn)
        default:
            break
        }
    }

    private static func noteInt(_ note: Notification, _ key: String) -> Int {
        if let value = note.userInfo?[key] as? Int { return value }
        if let value = note.userInfo?[key] as? NSNumber { return value.intValue }
        return 0
    }

    @discardableResult
    private func openPendingSheet() -> Bool {
        guard let url = OfficeOpenRequest.shared.take(for: .spreadsheet) else { return false }
        OfficeDocumentStore.shared.openSheet(url)
        return true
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

    /// Sheet tabs under the grid, in the same folder shape and white outline as the Word and Spreadsheet tabs.
    private var sheetTabBar: some View {
        let fontSize = min(appearance.browserTabFontSize + 2, max(11, appearance.workspaceTabFontSize - 2))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                    ForEach(Array(session.sheetTabs.enumerated()), id: \.element.id) { index, sheet in
                        sheetTab(sheet, index: index, fontSize: fontSize)
                            .tabWidthEase(
                                collapsed: collapsingSheetIDs.contains(sheet.id),
                                animateFromZero: sheetTabWidthEaseReady
                            )
                            .zIndex(Double(session.sheetTabs.count - index))
                    }
                    addSheetTab(fontSize: fontSize)
                        .tabWidthEase(animateFromZero: sheetTabWidthEaseReady)
                        .zIndex(0.5)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.top, 8)
        }
        .frame(height: max(46, CGFloat(fontSize) + 32))
        .background(appearance.themeTemplate.chromeBackground)
        .onAppear {
            DispatchQueue.main.async {
                sheetTabWidthEaseReady = true
            }
        }
    }

    private func deleteSheetEasing(_ id: UUID) {
        guard session.sheetTabs.count > 1, !collapsingSheetIDs.contains(id) else { return }
        collapsingSheetIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            session.deleteSheet(id)
            collapsingSheetIDs.remove(id)
        }
    }

    private func sheetTab(_ sheet: SpreadsheetSheetTab, index: Int, fontSize: Double) -> some View {
        let active = sheet.id == session.selectedSheetID
        let shape = FolderTabShape()
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        let outline = Color.white
        let fill: Color = active
            ? Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            : Color.primary.opacity(0.1 / 3)
        return HStack(spacing: 6) {
            Button {
                session.selectSheet(sheet.id)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "tablecells")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(active ? appearance.mailboxIconColor : Color.secondary)
                    Text(sheet.name)
                        .font(appearance.font(named: appearance.browserTabFontName, size: fontSize, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if session.sheetTabs.count > 1 {
                Button {
                    deleteSheetEasing(sheet.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete sheet")
            }
        }
        .padding(.leading, FolderTabShape.defaultFlare + 8)
        .padding(.trailing, FolderTabShape.defaultFlare + 12)
        .padding(.vertical, 9)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(fill)
                FolderTabOutline()
                    .stroke(
                        active ? outline : outline.opacity(0.82),
                        style: StrokeStyle(lineWidth: active ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .help(sheet.name)
        .contextMenu {
            Button("Rename…") {
                sheetNameDraft = sheet.name
                renamingSheetID = sheet.id
            }
            if session.sheetTabs.count > 1 {
                Button("Delete Sheet", role: .destructive) {
                    deleteSheetEasing(sheet.id)
                }
            }
        }
        .accessibilityLabel(sheet.name)
        .overlay {
            ImmediateTabClick(stackOrder: Double(session.sheetTabs.count - index)) {
                session.selectSheet(sheet.id)
            }
            .allowsHitTesting(false)
        }
    }

    private func addSheetTab(fontSize: Double) -> some View {
        let shape = FolderTabShape()
        return Button {
            session.addSheet()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text("Add Sheet")
                    .font(appearance.font(named: appearance.browserTabFontName, size: fontSize))
                    .lineLimit(1)
                    .foregroundStyle(Color.primary.opacity(0.85))
            }
            .padding(.leading, FolderTabShape.defaultFlare + 8)
            .padding(.trailing, FolderTabShape.defaultFlare + 12)
            .padding(.vertical, 9)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(Color.primary.opacity(0.08 / 3))
                FolderTabOutline()
                    .stroke(Color.white.opacity(0.82), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .folderTabRightShadow()
        .help("Add a sheet")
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
            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "spreadsheet.file",
                    entries: Self.fileBarEntries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    spreadsheetFileButton(id)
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
        .customizableButtonBar("spreadsheet.file", title: "DagoDigits File Buttons", entries: Self.fileBarEntries)
    }

    @ViewBuilder
    private func spreadsheetFileButton(_ id: String) -> some View {
        switch id {
        case "new":
            Button("New") { OfficeDocumentStore.shared.addSheet() }
        case "open":
            Button("Open…") { OfficeDocumentStore.shared.openSheetFromPanel() }
        case "save":
            Button("Save") { session.save() }
        case "saveAs":
            Button("Save As…") { session.saveAs() }
        case "savePDF":
            Button("Save as PDF") { session.saveAsPDF() }
        case "print":
            Button("Print") { session.printSheet() }
        case "printAsPDF":
            Button("Print as PDF") { session.printAsPDF() }
        case "export":
            Menu("Export") {
                Button("Export to PDF") { session.saveAsPDF() }
                Button("Export to DagoDocs") { session.exportToWord() }
            }
            .menuStyle(.button)
            .buttonStyle(OfficeFolderTabButtonStyle())
        default:
            EmptyView()
        }
    }

    private var toolBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            formatToolRow
            OfficeCollapsibleToolbar(storageKey: "dagodesk.spreadsheet.commandToolbarExpanded") {
                standardToolRow
            }
        }
        .background(appearance.themeTemplate.chromeBackground)
    }

    private static let toolBarEntries = [
        ButtonBarEntry(id: "new", title: "New", group: 0),
        ButtonBarEntry(id: "open", title: "Open", group: 0),
        ButtonBarEntry(id: "save", title: "Save", group: 0),
        ButtonBarEntry(id: "savePDF", title: "Export Directly as PDF", group: 1),
        ButtonBarEntry(id: "print", title: "Print", group: 1),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF", group: 1),
        ButtonBarEntry(id: "printPreview", title: "Print Preview", group: 1),
        ButtonBarEntry(id: "exportWord", title: "Export to DagoDocs", group: 1),
        ButtonBarEntry(id: "cut", title: "Cut", group: 2),
        ButtonBarEntry(id: "copy", title: "Copy", group: 2),
        ButtonBarEntry(id: "paste", title: "Paste", group: 2),
        ButtonBarEntry(id: "copyFormat", title: "Clone", group: 3),
        ButtonBarEntry(id: "clear", title: "Clear", group: 3),
        ButtonBarEntry(id: "clearFormat", title: "Clear formatting", group: 3),
        ButtonBarEntry(id: "undo", title: "Undo", group: 4),
        ButtonBarEntry(id: "redo", title: "Redo", group: 4),
        ButtonBarEntry(id: "find", title: "Find and Replace", group: 5),
        ButtonBarEntry(id: "spelling", title: "Spelling", group: 5),
        ButtonBarEntry(id: "zoomIn", title: "Zoom in", group: 6),
        ButtonBarEntry(id: "zoomOut", title: "Zoom out", group: 6),
        ButtonBarEntry(id: "rowMenu", title: "Row", group: 7),
        ButtonBarEntry(id: "insertRow", title: "Insert Rows Above", group: 7),
        ButtonBarEntry(id: "insertRowBelow", title: "Insert Rows Below", group: 7),
        ButtonBarEntry(id: "deleteRow", title: "Delete Rows", group: 7),
        ButtonBarEntry(id: "columnMenu", title: "Column", group: 8),
        ButtonBarEntry(id: "insertColumn", title: "Insert Columns Before", group: 8),
        ButtonBarEntry(id: "insertColumnAfter", title: "Insert Columns After", group: 8),
        ButtonBarEntry(id: "deleteColumn", title: "Delete Columns", group: 8),
        ButtonBarEntry(id: "sort", title: "Sort", group: 9),
        ButtonBarEntry(id: "sortAsc", title: "Sort Ascending", group: 9),
        ButtonBarEntry(id: "sortDesc", title: "Sort Descending", group: 9),
        ButtonBarEntry(id: "autoFilter", title: "AutoFilter", group: 9),
        ButtonBarEntry(id: "image", title: "Image", group: 10),
        ButtonBarEntry(id: "chart", title: "Chart", group: 10),
        ButtonBarEntry(id: "pivot", title: "Pivot Table", group: 10),
        ButtonBarEntry(id: "symbol", title: "Symbol", group: 11),
        ButtonBarEntry(id: "hyperlink", title: "Hyperlink", group: 11),
        ButtonBarEntry(id: "note", title: "Comment", group: 11),
        ButtonBarEntry(id: "headerFooter", title: "Headers and Footers", group: 11),
        ButtonBarEntry(id: "pageLayout", title: "Page Layout", group: 11),
        ButtonBarEntry(id: "printArea", title: "Print Area", group: 12),
        ButtonBarEntry(id: "freeze", title: "Freeze Panes", group: 12),
        ButtonBarEntry(id: "split", title: "Split Window", group: 12)
    ]

    private var standardToolRow: some View {
        SheetToolbarItems(bar: "spreadsheet.tools", entries: Self.toolBarEntries) { id in
            AnyView(spreadsheetToolButton(id))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .customizableButtonBar("spreadsheet.tools", title: "DagoDigits Toolbar", entries: Self.toolBarEntries)
    }

    @ViewBuilder
    private func spreadsheetToolButton(_ id: String) -> some View {
        let group = Self.toolBarGroups[id] ?? 0
        if group <= 3 {
            fileAndEditTool(id)
        } else if group <= 6 {
            undoAndCheckTool(id)
        } else if group <= 8 {
            lineTool(id)
        } else {
            dataAndInsertTool(id)
        }
    }

    private static let toolBarGroups = Dictionary(toolBarEntries.map { ($0.id, $0.group) }, uniquingKeysWith: { a, _ in a })

    @ViewBuilder
    private func fileAndEditTool(_ id: String) -> some View {
        switch id {
        case "new": toolButton("doc.badge.plus", "New (⌘N)") { OfficeDocumentStore.shared.addSheet() }
        case "open": toolButton("folder", "Open (⌘O)") { OfficeDocumentStore.shared.openSheetFromPanel() }
        case "save": toolButton("square.and.arrow.down", "Save (⌘S)") { session.save() }
        case "savePDF": toolButton("arrow.down.doc", "Export Directly as PDF") { session.saveAsPDF() }
        case "print": toolButton("printer", "Print (⌘P)") { session.printSheet() }
        case "printAsPDF": toolButton("doc.richtext", "Print as PDF") { session.printAsPDF() }
        case "printPreview": toolButton("doc.text.magnifyingglass", "Print Preview (⇧⌘O)") { session.begin(.printPreview) }
        case "exportWord": toolButton("doc.text", "Export to DagoDocs") { session.exportToWord() }
        case "cut": toolButton("scissors", "Cut (⌘X)") { session.cutSelection() }
        case "copy": toolButton("doc.on.doc", "Copy (⌘C)") { session.copySelection() }
        case "paste": toolButton("clipboard", "Paste (⌘V)") { session.pasteSelection() }
        case "copyFormat": toolButton("paintbrush", "Clone (format painter)", active: session.formatPainterActive) { session.copyFormat(); leaveCellEditing() }
        case "clear": toolButton("xmark.square", "Clear") { session.clearCell() }
        case "clearFormat": toolButton("eraser", "Clear formatting") { session.clearFormatting() }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func undoAndCheckTool(_ id: String) -> some View {
        switch id {
        case "undo": toolButton("arrow.uturn.backward", "Undo (⌘Z)") { session.undo() }
        case "redo": toolButton("arrow.uturn.forward", "Redo (⇧⌘Z)") { session.redo() }
        case "find": toolButton("magnifyingglass", "Find and Replace (⌥⌘F)", active: showFind) { showFind.toggle() }
        case "spelling": toolButton("text.badge.checkmark", "Spelling (F7)") { session.begin(.spelling) }
        case "zoomIn": toolButton("plus.magnifyingglass", "Zoom in") { session.zoomIn() }
        case "zoomOut": toolButton("minus.magnifyingglass", "Zoom out") { session.zoomOut() }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func lineTool(_ id: String) -> some View {
        switch id {
        case "rowMenu":
            SheetToolMenu(help: "Row") { SheetLineIcon(rows: true, mark: .plain) } items: { SheetActiveLineMenu(session: session, rows: true) }
        case "insertRow": lineButton(true, .before, "Insert Rows Above") { session.insertRows(below: false) }
        case "insertRowBelow": lineButton(true, .after, "Insert Rows Below") { session.insertRows(below: true) }
        case "deleteRow": lineButton(true, .remove, "Delete Rows") { session.deleteRow() }
        case "columnMenu":
            SheetToolMenu(help: "Column") { SheetLineIcon(rows: false, mark: .plain) } items: { SheetActiveLineMenu(session: session, rows: false) }
        case "insertColumn": lineButton(false, .before, "Insert Columns Before") { session.insertColumns(after: false) }
        case "insertColumnAfter": lineButton(false, .after, "Insert Columns After") { session.insertColumns(after: true) }
        case "deleteColumn": lineButton(false, .remove, "Delete Columns") { session.deleteColumn() }
        default: EmptyView()
        }
    }

    private func lineButton(_ rows: Bool, _ mark: SheetLineIcon.Mark, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SheetLineIcon(rows: rows, mark: mark)
                .frame(width: 32, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder
    private func dataAndInsertTool(_ id: String) -> some View {
        switch id {
        case "sort": toolButton("arrow.up.arrow.down", "Sort") { session.beginSort() }
        case "sortAsc": toolButton("arrow.up", "Sort Ascending") { session.sortSelectedColumn(ascending: true) }
        case "sortDesc": toolButton("arrow.down", "Sort Descending") { session.sortSelectedColumn(ascending: false) }
        case "autoFilter": toolButton("line.3.horizontal.decrease.circle", "AutoFilter (⌥⌘L)", active: session.extras.filter != nil) { session.toggleAutoFilter() }
        case "image": toolButton("photo", "Image") { session.insertImage() }
        case "chart": toolButton("chart.pie", "Chart") { session.beginChart() }
        case "pivot": toolButton("tablecells.badge.ellipsis", "Pivot Table") { session.beginPivot() }
        case "symbol": symbolButton
        case "hyperlink": toolButton("link", "Hyperlink (⌘K)") { session.begin(.hyperlink) }
        case "note": toolButton("text.bubble", "Comment (⌥⌘C)", active: showNoteComposer) { if showNoteComposer { closeSheetNote() } else { beginSheetNote(row: session.selectedRow, column: session.selectedColumn) } }
        case "headerFooter": toolButton("rectangle.topthird.inset.filled", "Headers and Footers", active: session.dialog == .headerFooter) { session.begin(.headerFooter) }
        case "pageLayout": toolButton("doc.richtext", "Page Layout", active: session.showsPageLayout) { session.togglePageLayout(); leaveCellEditing() }
        case "printArea":
            SheetToolMenu(help: "Print Area", active: session.extras.printArea == nil ? nil : appearance.mailboxIconColor) {
                Image(systemName: "rectangle.dashed")
            } items: { SheetPrintAreaMenu(session: session) }
        case "freeze": toolButton("square.split.bottomrightquarter", "Freeze Panes", active: session.extras.freeze != nil) { session.toggleFreezePanes() }
        case "split": toolButton("square.split.2x2", "Split Window", active: session.extras.split != nil) { session.toggleSplitWindow() }
        default: EmptyView()
        }
    }

    private var symbolButton: some View {
        Button { session.begin(.symbol) } label: {
            Text("Ω")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 32, height: 30)
        }
        .buttonStyle(OfficeToolbarButtonStyle())
        .help("Symbol")
        .accessibilityLabel("Symbol")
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
        ButtonBarEntry(id: "wrap", title: "Wrap text", group: 2),
        ButtonBarEntry(id: "currency", title: "Currency", group: 3),
        ButtonBarEntry(id: "percent", title: "Percent", group: 3),
        ButtonBarEntry(id: "number", title: "Number", group: 3),
        ButtonBarEntry(id: "general", title: "General", group: 3),
        ButtonBarEntry(id: "moreDecimals", title: "More decimals", group: 3),
        ButtonBarEntry(id: "fewerDecimals", title: "Fewer decimals", group: 3),
        ButtonBarEntry(id: "borders", title: "Borders", group: 4),
        ButtonBarEntry(id: "clearCell", title: "Clear cell", group: 4)
    ]

    private var formatToolRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            ButtonBarItems(bar: "spreadsheet.format", entries: Self.formatBarEntries, spacing: 4, showsDividers: true) { id in
                spreadsheetFormatButton(id)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .customizableButtonBar("spreadsheet.format", title: "DagoDigits Format Buttons", entries: Self.formatBarEntries)
    }

    @ViewBuilder
    private func spreadsheetFormatButton(_ id: String) -> some View {
        switch id {
        case "style":
            Picker("Style", selection: styleNameBinding) {
                ForEach(SpreadsheetSession.styleChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 132)
            .controlSize(.large)
            .help("Cell style")
        case "font":
            Picker("Font", selection: fontNameBinding) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .frame(width: 152)
            .controlSize(.large)
            .help("Font")
        case "size":
            Picker("Size", selection: fontSizeBinding) {
                ForEach([9, 10, 11, 12, 13, 14, 16, 18, 20, 22, 24, 28, 32, 36], id: \.self) { size in
                    Text("\(size) pt").tag(Double(size))
                }
            }
            .labelsHidden()
            .frame(width: 80)
            .controlSize(.large)
            .help("Font size")
        case "bold": toolButton("bold", "Bold", active: session.selectedStyle.bold) { session.toggleBold() }
        case "italic": toolButton("italic", "Italic", active: session.selectedStyle.italic) { session.toggleItalic() }
        case "underline": toolButton("underline", "Underline", active: session.selectedStyle.underline) { session.toggleUnderline() }
        case "strike": toolButton("strikethrough", "Strikethrough", active: session.selectedStyle.strike) { session.toggleStrike() }
        case "superscript": toolButton("textformat.superscript", "Superscript", active: session.selectedStyle.superscript) { session.toggleSuperscript() }
        case "subscript": toolButton("textformat.subscript", "Subscript", active: session.selectedStyle.subscripted) { session.toggleSubscript() }
        case "clearFormat": toolButton("eraser", "Clear formatting") { session.clearFormatting() }
        case "textColor":
            colorMenu(title: "Text color", systemImage: "pencil.tip", selection: textColorBinding, swatches: Self.textSwatches) { color in
                if let color { session.setTextColor(color) }
            }
        case "highlight":
            colorMenu(title: "Highlight", systemImage: "highlighter", selection: fillColorBinding, swatches: Self.highlightSwatches, clearTitle: "No highlight") { color in
                if let color { session.setFillColor(color) } else { session.clearFill() }
            }
        case "alignLeft": toolButton("text.alignleft", "Align left", active: session.selectedStyle.alignmentRaw == "left") { session.toggleAlign("left") }
        case "alignCenter": toolButton("text.aligncenter", "Align center", active: session.selectedStyle.alignmentRaw == "center") { session.toggleAlign("center") }
        case "alignRight": toolButton("text.alignright", "Align right", active: session.selectedStyle.alignmentRaw == "trailing") { session.toggleAlign("trailing") }
        case "wrap": toolButton("text.justify", "Wrap text", active: session.selectedStyle.wrap) { session.toggleWrap() }
        case "currency": toolButton("dollarsign", "Currency", active: session.selectedStyle.numberFormat == "currency") { session.toggleNumberFormat("currency") }
        case "percent": toolButton("percent", "Percent", active: session.selectedStyle.numberFormat == "percent") { session.toggleNumberFormat("percent") }
        case "number": toolButton("number", "Number", active: session.selectedStyle.numberFormat == "number") { session.toggleNumberFormat("number") }
        case "general": toolButton("textformat.123", "General") { session.setNumberFormat("general") }
        case "moreDecimals": toolButton("plus.circle", "More decimals") { session.changeDecimals(1) }
        case "fewerDecimals": toolButton("minus.circle", "Fewer decimals") { session.changeDecimals(-1) }
        case "borders": toolButton("square", "Borders", active: session.selectedStyle.bordered) { session.toggleBorder() }
        case "clearCell": toolButton("xmark.circle", "Clear cell") { session.clearCell() }
        default: EmptyView()
        }
    }

    private var findBar: some View {
        SheetFindBar(session: session, findText: $findText, focus: $findFieldFocused) { showFind = false }
            .background(appearance.themeTemplate.chromeBackground)
            .onExitCommand { showFind = false }
    }

    private var toolDivider: some View {
        Divider().frame(height: 18)
    }

    private func beginSheetNote(row: Int, column: Int) {
        leaveCellEditing()
        session.formatPainterActive = false
        session.select(row: row, column: column)
        SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = false
        SpreadsheetRowDeleteMonitor.noteComposerOpen = true
        noteAddress = SpreadsheetSession.address(row: row, column: column)
        noteDraft = session.note(row: row, column: column) ?? ""
        showNoteComposer = true
    }

    private func saveSheetNote() {
        session.saveNote(address: noteAddress, text: noteDraft)
        closeSheetNote()
    }

    private func closeSheetNote() {
        showNoteComposer = false
        noteDraft = ""
        noteAddress = ""
        SpreadsheetRowDeleteMonitor.noteComposerOpen = false
        if isWorkspaceVisible { leaveCellEditing() }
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

    private var styleNameBinding: Binding<String> {
        Binding(
            get: { session.selectedStyleName },
            set: { if isWorkspaceVisible, $0 != session.selectedStyleName || session.selectionKind != .cell { session.applyStyle($0) } }
        )
    }

    private var fontNameBinding: Binding<String> {
        Binding(
            get: { session.selectedStyle.fontName },
            set: { if isWorkspaceVisible, $0 != session.selectedStyle.fontName || session.selectionKind != .cell { session.setFontName($0) } }
        )
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { session.selectedStyle.fontSize },
            set: { if isWorkspaceVisible, $0 != session.selectedStyle.fontSize || session.selectionKind != .cell { session.setFontSize($0) } }
        )
    }

    private var textColorBinding: Binding<Color> {
        Binding(
            get: { SpreadsheetCellStyle.color(from: session.selectedStyle.textColorHex) ?? Color.black },
            set: { color in
                if isWorkspaceVisible, color != (SpreadsheetCellStyle.color(from: session.selectedStyle.textColorHex) ?? Color.black) {
                    session.setTextColor(color)
                }
            }
        )
    }

    private var fillColorBinding: Binding<Color> {
        Binding(
            get: { SpreadsheetCellStyle.color(from: session.selectedStyle.fillColorHex) ?? Color.clear },
            set: { color in
                if isWorkspaceVisible, color != (SpreadsheetCellStyle.color(from: session.selectedStyle.fillColorHex) ?? Color.clear) {
                    session.setFillColor(color)
                }
            }
        )
    }

    /// Text typed for the selected cell. An editor left from a cell that is no longer selected is ignored.
    private func formulaBinding(for address: String?) -> Binding<String> {
        Binding(
            get: { session.formulaText },
            set: { text in
                guard isWorkspaceVisible else { return }
                if let address, address != session.selectedAddress { return }
                session.editFormula(text)
            }
        )
    }

    private var formulaBar: some View {
        HStack(spacing: 8) {
            Text("f(x)")
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(Color.white)
            Menu {
                ForEach(SpreadsheetSession.formulaChoices, id: \.name) { choice in
                    Button(choice.title) {
                        session.insertFunction(choice.name)
                        formulaBarFocused = false
                        SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = false
                        SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = true
                        isEditingCell = true
                        focusCellEditor()
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(appearance.uiFontCaption.weight(.semibold))
            }
            .menuStyle(.button)
            .buttonStyle(EmulatorBarButtonStyle())
            .fixedSize()
            .help("Insert a function")
            Text("=")
                .font(appearance.uiFont)
                .foregroundStyle(Color.black)
            Text(session.selectedAddress)
                .font(appearance.uiFontCaption.monospaced())
                .foregroundStyle(Color.black)
                .frame(width: 48, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.white)
            FormulaTextView(
                text: formulaBinding(for: nil),
                highlights: session.formulaHighlights(),
                focusToken: formulaFocusToken,
                isActive: isWorkspaceVisible,
                onSubmit: { moveEditedSelection(rowDelta: 1, columnDelta: 0) },
                onFocus: { formulaBarFocused = true }
            )
            .frame(minWidth: 80, maxWidth: .infinity, minHeight: 24, maxHeight: 24)
            .background(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.22), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            Button("Enter") { session.commitFormula() }
                .buttonStyle(EmulatorBarButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var grid: some View {
        let layout = session.paneLayout()
        let editorPane = editorPaneID(layout)
        return GeometryReader { geo in
            paneArrangement(layout, size: geo.size, editorPane: editorPane)
                .onAppear { session.gridViewport = geo.size }
                .onChange(of: geo.size) { _, size in session.gridViewport = size }
        }
        .background(Color.white)
        .background(SheetGridFrameReader())
    }

    private func editorPaneID(_ layout: SheetPaneLayout) -> Int {
        let holding = layout.panes.filter { $0.rows.contains(session.selectedRow) && $0.columns.contains(session.selectedColumn) }
        if holding.contains(where: { $0.id == activePane }) { return activePane }
        return holding.first?.id ?? 0
    }

    @ViewBuilder
    private func paneArrangement(_ layout: SheetPaneLayout, size: CGSize, editorPane: Int) -> some View {
        if layout.panes.count == 1 {
            paneScroll(layout.panes[0], size: size, editorPane: editorPane, chartOrigin: .zero)
        } else {
            multiPane(layout, size: size, editorPane: editorPane)
                .id(layout.isSplit ? "split" : "freeze")
        }
    }

    private func multiPane(_ layout: SheetPaneLayout, size: CGSize, editorPane: Int) -> some View {
        let gap: CGFloat = layout.isSplit ? 5 : 2
        let across = layout.across
        let down = layout.panes.count / across
        let leftWidth = layout.fixedWidth.map { min(max($0 + splitStretch.width, 40), max(size.width * (layout.isSplit ? 0.8 : 0.75), 40)) }
        let topHeight = layout.fixedHeight.map { min(max($0 + splitStretch.height, 24), max(size.height * (layout.isSplit ? 0.8 : 0.7), 24)) }
        let chartOrigin = layout.isSplit
            ? CGPoint(x: across > 1 ? 42 : 0, y: down > 1 ? 24 : 0)
            : CGPoint(x: layout.fixedWidth ?? 0, y: layout.fixedHeight ?? 0)
        let shared = chartExtent(chartOrigin)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<down, id: \.self) { band in
                if band > 0 { paneDivider(horizontal: true, split: layout.isSplit).frame(height: gap) }
                HStack(spacing: 0) {
                    ForEach(0..<across, id: \.self) { slot in
                        if slot > 0 { paneDivider(horizontal: false, split: layout.isSplit).frame(width: gap) }
                        let pane = layout.panes[band * across + slot]
                        let w = across == 1 ? size.width : (slot == 0 ? leftWidth ?? 0 : max(size.width - (leftWidth ?? 0) - gap, 0))
                        let h = down == 1 ? size.height : (band == 0 ? topHeight ?? 0 : max(size.height - (topHeight ?? 0) - gap, 0))
                        paneScroll(pane, size: CGSize(width: w, height: h), editorPane: editorPane,
                                   chartOrigin: pane.id == layout.panes.count - 1 ? chartOrigin : nil,
                                   shared: layout.sharedExtent(for: pane, chart: shared))
                            .frame(width: w, height: h, alignment: .topLeading)
                            .clipped()
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func paneDivider(horizontal: Bool, split: Bool) -> some View {
        Rectangle()
            .fill(split ? Color(white: 0.7) : Color(white: 0.25))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard split else { return }
                        let start = splitDragStart ?? splitStretch
                        splitDragStart = start
                        if horizontal { splitStretch.height = start.height + value.translation.height } else { splitStretch.width = start.width + value.translation.width }
                    }
                    .onEnded { _ in splitDragStart = nil }
            )
    }

    @ViewBuilder
    private func paneScroll(_ pane: SheetPane, size: CGSize, editorPane: Int, chartOrigin: CGPoint?, shared: CGSize = .zero) -> some View {
        if pane.axes.isEmpty {
            paneBody(pane, editorPane: editorPane, chartOrigin: chartOrigin)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
        } else {
            let scrollers = pane.scrollers ?? pane.axes
            ScrollView(pane.axes) {
                paneBody(pane, editorPane: editorPane, chartOrigin: chartOrigin, shared: shared)
                    .padding(.trailing, pane.axes.contains(.horizontal) ? 20 : 0)
                    .padding(.bottom, pane.axes.contains(.vertical) ? 20 : 0)
                    .frame(minWidth: size.width, minHeight: size.height, alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
            .scrollIndicators(scrollers.contains(.horizontal) ? .automatic : .hidden, axes: .horizontal)
            .scrollIndicators(scrollers.contains(.vertical) ? .automatic : .hidden, axes: .vertical)
        }
    }

    private func paneBody(_ pane: SheetPane, editorPane: Int, chartOrigin: CGPoint?, shared: CGSize = .zero) -> some View {
        let hasEditor = pane.id == editorPane
        return VStack(alignment: .leading, spacing: 0) {
            if pane.showsColumnHeaders {
                HStack(spacing: 0) {
                    if pane.showsRowHeaders {
                        headerCell("", width: 42, selected: false)
                            .onTapGesture { selectWholeSheet() }
                            .help("Select all")
                    }
                    ForEach(pane.columns, id: \.self) { column in
                        columnHeader(column, previous: previousColumn(column, in: pane))
                    }
                }
            }
            ForEach(pane.rows, id: \.self) { row in
                HStack(spacing: 0) {
                    if pane.showsRowHeaders {
                        rowHeader(row, pane: pane)
                    }
                    ForEach(pane.columns, id: \.self) { column in
                        cell(row: row, column: column, pane: pane, hasEditor: hasEditor)
                    }
                }
            }
        }
        .frame(width: max(pane.width, chartExtent(chartOrigin).width, shared.width),
               height: max(pane.height, chartExtent(chartOrigin).height, shared.height), alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            selectionHandle(pane)
        }
        .overlay(alignment: .topLeading) {
            if let chartOrigin {
                SheetChartLayer(session: session, origin: chartOrigin)
            }
        }
        .coordinateSpace(name: pane.space)
        .background {
            if hasEditor {
                paneScroller(pane)
            }
        }
        .background {
            if !pane.isPlain, !pane.axes.isEmpty {
                SheetScrollLink(linker: scrollLinker, pane: pane)
            }
        }
    }

    private func chartExtent(_ origin: CGPoint?) -> CGSize {
        guard let origin else { return .zero }
        let z = session.zoom
        return session.extras.charts.reduce(CGSize.zero) { size, chart in
            CGSize(width: max(size.width, CGFloat(chart.x + chart.width) * z - origin.x),
                   height: max(size.height, CGFloat(chart.y + chart.height) * z - origin.y))
        }
    }

    private func paneScroller(_ pane: SheetPane) -> some View {
        let row = pane.rows.firstIndex(of: session.selectedRow) ?? 0
        let column = pane.columns.firstIndex(of: session.selectedColumn) ?? 0
        return SheetGridGrowthScroller(
            token: gridGrowthScrollToken,
            row: row,
            column: column,
            rowHeights: pane.rows.map { session.rowHeight($0) },
            columnWidths: pane.columns.map { session.columnWidth($0) },
            left: pane.left,
            top: pane.top
        )
    }

    private func selectWholeSheet() {
        session.selectEveryCell()
        leaveCellEditing()
    }

    private func headerCell(_ title: String, width: CGFloat, height: CGFloat = 24, selected: Bool = false) -> some View {
        Text(title)
            .font(appearance.uiFontCaption.weight(.semibold))
            .foregroundStyle(Color.black)
            .frame(width: width, height: height)
            .background(selected ? appearance.mailboxIconColor.opacity(0.35) : Color(white: 0.94))
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.16), lineWidth: 0.5))
    }

    private func previousColumn(_ column: Int, in pane: SheetPane) -> Int? {
        guard let i = pane.columns.firstIndex(of: column), i > 0 else { return nil }
        return pane.columns[i - 1]
    }

    private func previousRow(_ row: Int, in pane: SheetPane) -> Int? {
        guard let i = pane.rows.firstIndex(of: row), i > 0 else { return nil }
        return pane.rows[i - 1]
    }

    private func columnHeader(_ column: Int, previous: Int?) -> some View {
        let selected = session.selectionKind == .column && session.selectedColumn == column
        return headerCell(SpreadsheetSession.columnName(column), width: session.columnWidth(column), selected: selected)
            .contentShape(Rectangle())
            .onTapGesture {
                if session.isCreatingFormula {
                    session.insertColumnReference(column)
                    refocusFormulaEditor()
                } else {
                    if showNoteComposer { closeSheetNote() }
                    session.selectColumn(column)
                    leaveCellEditing()
                }
            }
            .overlay(alignment: .trailing) {
                SheetResizeHandle(session: session, index: column, rows: false).frame(width: 6)
            }
            .overlay(alignment: .leading) {
                if let previous {
                    SheetResizeHandle(session: session, index: previous, rows: false).frame(width: 4)
                }
            }
            .help("Select column \(SpreadsheetSession.columnName(column))")
    }

    private func rowHeader(_ row: Int, pane: SheetPane) -> some View {
        let selected = session.containsSelectedRow(row)
        return headerCell("\(row + 1)", width: 42, height: session.rowHeight(row), selected: selected)
            .contentShape(Rectangle())
            .onTapGesture {
                if session.isCreatingFormula {
                    session.insertRowReference(row)
                    refocusFormulaEditor()
                } else {
                    if showNoteComposer { closeSheetNote() }
                    session.selectRow(row)
                    leaveCellEditing()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(pane.space))
                    .onChanged { value in
                        guard !session.isCreatingFormula else { return }
                        if rowDragAnchor == nil {
                            rowDragAnchor = row
                            if showNoteComposer { closeSheetNote() }
                    session.selectRow(row)
                            leaveCellEditing()
                        }
                        session.extendRowSelection(to: pane.row(atY: value.location.y) ?? row)
                    }
                    .onEnded { _ in
                        rowDragAnchor = nil
                    }
            )
            .overlay(alignment: .bottom) {
                SheetResizeHandle(session: session, index: row, rows: true).frame(height: 4)
            }
            .overlay(alignment: .top) {
                if let previous = previousRow(row, in: pane) {
                    SheetResizeHandle(session: session, index: previous, rows: true).frame(height: 3)
                }
            }
            .help("Select row \(row + 1)")
    }

    private func cell(row: Int, column: Int, pane: SheetPane, hasEditor: Bool) -> some View {
        let active = session.selectedRow == row && session.selectedColumn == column
        let selected = session.containsSelection(row: row, column: column)
        let dropping = isDropTarget(row: row, column: column)
        let editing = active && hasEditor && session.selectionKind == .cell && isEditingCell
        let linked = session.hyperlink(row: row, column: column) != nil
        let style = session.style(row: row, column: column)
        let fill = SpreadsheetCellStyle.color(from: style.fillColorHex)
        let textColor = SpreadsheetCellStyle.color(from: style.textColorHex)
        let formulaColor = session.formulaColor(row: row, column: column)
        return Group {
            if editing {
                TextField("", text: formulaBinding(for: session.selectedAddress))
                    .textFieldStyle(.plain)
                    .font(cellFont(style))
                    .foregroundStyle(textColor ?? Color.black)
                    .focused($cellEditorFocused)
                    .id(session.selectedAddress)
                    .onSubmit {
                        moveEditedSelection(rowDelta: 1, columnDelta: 0)
                    }
                    .onKeyPress(.tab) {
                        moveEditedSelection(rowDelta: 0, columnDelta: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveEditedSelection(rowDelta: -1, columnDelta: 0)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        moveEditedSelection(rowDelta: 1, columnDelta: 0)
                        return .handled
                    }
                    .onKeyPress(.leftArrow) {
                        moveEditedSelection(rowDelta: 0, columnDelta: -1)
                        return .handled
                    }
                    .onKeyPress(.rightArrow) {
                        moveEditedSelection(rowDelta: 0, columnDelta: 1)
                        return .handled
                    }
            } else {
                Text(cellDisplayText(row: row, column: column, active: active))
                    .font(cellFont(style))
                    .italic(style.italic)
                    .underline(style.underline || linked)
                    .strikethrough(style.strike)
                    .baselineOffset(scriptOffset(style))
                    .foregroundStyle(linked ? Color(red: 0.05, green: 0.35, blue: 0.8) : (textColor ?? Color.black))
                    .lineLimit(style.wrap ? (session.rowHeights[row] == nil ? 3 : nil) : 1)
            }
        }
            .padding(.horizontal, 4)
            .frame(width: session.columnWidth(column), height: session.rowHeight(row), alignment: style.alignment)
            .background(cellFill(selected: selected || dropping, fill: fill, formulaColor: formulaColor))
            .overlay {
                cellBorder(
                    row: row,
                    column: column,
                    selected: selected,
                    dropping: dropping,
                    bordered: style.bordered,
                    formulaColor: formulaColor
                )
            }
            .overlay(alignment: .topTrailing) {
                if session.note(row: row, column: column) != nil {
                    Button {
                        beginSheetNote(row: row, column: column)
                    } label: {
                        Path { path in
                            path.move(to: CGPoint(x: 8, y: 0))
                            path.addLine(to: CGPoint(x: 8, y: 8))
                            path.addLine(to: CGPoint(x: 0, y: 0))
                            path.closeSubpath()
                        }
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                    }
                    .buttonStyle(.plain)
                    .help(session.note(row: row, column: column) ?? "Comment")
                    .contextMenu {
                        Button("Delete Comment", role: .destructive) {
                            session.deleteNote(address: SpreadsheetSession.address(row: row, column: column))
                            if noteAddress == SpreadsheetSession.address(row: row, column: column) {
                                closeSheetNote()
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !(session.isCreatingFormula && !(session.selectedRow == row && session.selectedColumn == column)) else { return }
                formulaBarFocused = false
                activePane = pane.id
                session.select(row: row, column: column)
                isEditingCell = true
                focusCellEditor()
            }
            .onTapGesture {
                if session.isCreatingFormula, !(session.selectedRow == row && session.selectedColumn == column) {
                    session.insertCellReference(row: row, column: column)
                    refocusFormulaEditor()
                } else if session.selectedRow == row, session.selectedColumn == column, isEditingCell {
                    return
                } else {
                    let flags = SpreadsheetRowDeleteMonitor.clickFlags
                    formulaBarFocused = false
                    activePane = pane.id
                    if showNoteComposer { closeSheetNote() }
                    SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = true
                    if linked, flags.contains(.command) {
                        session.openHyperlink(row: row, column: column)
                        return
                    }
                    if flags.contains(.shift), !session.formatPainterActive {
                        session.extendSelection(toRow: row, column: column)
                    } else {
                        session.select(row: row, column: column)
                    }
                    leaveCellEditing()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(pane.space))
                    .onChanged { value in
                        guard !selectingRange, session.canMoveSelection, session.containsSelection(row: row, column: column), !session.isCreatingFormula else { return }
                        movingSelection = true
                        if let index = cellTarget(value.location, pane) {
                            dropRow = index.row
                            dropColumn = index.column
                        }
                    }
                    .onEnded { value in
                        defer {
                            movingSelection = false
                            dropRow = nil
                            dropColumn = nil
                        }
                        guard movingSelection, let index = cellTarget(value.location, pane) else { return }
                        session.moveSelection(startingAtRow: index.row, column: index.column)
                    }
            )
            .overlay {
                if !editing, session.hasCellExtras(row: row, column: column) {
                    SheetCellExtras(session: session, row: row, column: column)
                }
            }
    }

    private func cellTarget(_ point: CGPoint, _ pane: SheetPane) -> (row: Int, column: Int)? {
        pane.cell(at: point)
    }

    /// Blue dot on the bottom-right corner of the selection. Dragging it selects the cells passed over.
    @ViewBuilder
    private func selectionHandle(_ pane: SheetPane) -> some View {
        let bounds = session.selectionBounds
        if isWorkspaceVisible, !isEditingCell, !session.isCreatingFormula,
           let point = pane.corner(row: bounds.maxRow, column: bounds.maxColumn) ?? draggedHandlePoint(pane) {
            Circle()
                .fill(Color.blue)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 1))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
                .offset(x: point.x - 8, y: point.y - 8)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(pane.space))
                        .onChanged { value in
                            if !selectingRange {
                                selectingRange = true
                                movingSelection = false
                                dropRow = nil
                                dropColumn = nil
                                formulaBarFocused = false
                                activePane = pane.id
                                leaveCellEditing()
                                session.beginHandleSelection()
                            }
                            let index: (row: Int, column: Int)
                            if pane.isPlain {
                                index = session.selectionDragIndex(at: value.location)
                            } else {
                                index = pane.cell(at: value.location, clamped: true) ?? (bounds.maxRow, bounds.maxColumn)
                            }
                            session.extendHandleSelection(toRow: index.row, column: index.column)
                        }
                        .onEnded { _ in
                            session.finishHandleSelection()
                            selectingRange = false
                        }
                )
                .help("Drag to select cells")
        }
    }

    /// Keeps the dragged dot alive while it is past the edge of its pane.
    private func draggedHandlePoint(_ pane: SheetPane) -> CGPoint? {
        guard selectingRange, activePane == pane.id else { return nil }
        return CGPoint(x: pane.width, y: pane.height)
    }

    private func isDropTarget(row: Int, column: Int) -> Bool {
        guard movingSelection, let dropRow, let dropColumn else { return false }
        let bounds = session.selectionBounds
        let height = bounds.maxRow - bounds.minRow + 1
        let width = bounds.maxColumn - bounds.minColumn + 1
        return row >= dropRow && row < dropRow + height && column >= dropColumn && column < dropColumn + width
    }

    /// Draws one line on each cell edge. A shared edge between two highlighted cells is drawn only once.
    private func cellBorder(row: Int, column: Int, selected: Bool, dropping: Bool, bordered: Bool, formulaColor: Color?) -> some View {
        let thick = formulaColor != nil || selected || dropping || bordered
        let color = formulaColor ?? (dropping ? Color.orange : (selected ? appearance.mailboxIconColor : (bordered ? Color.black.opacity(0.7) : Color.black.opacity(0.16))))
        let width: CGFloat = thick ? 2 : 0.5
        let drawTop = !thick || !sharesHighlight(row: row - 1, column: column, selected: selected, dropping: dropping, bordered: bordered, formulaColor: formulaColor)
        let drawLeft = !thick || !sharesHighlight(row: row, column: column - 1, selected: selected, dropping: dropping, bordered: bordered, formulaColor: formulaColor)
        return ZStack(alignment: .topLeading) {
            if drawTop {
                Rectangle().fill(color).frame(height: width).frame(maxWidth: .infinity, alignment: .top)
            }
            Rectangle().fill(color).frame(height: width).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            if drawLeft {
                Rectangle().fill(color).frame(width: width).frame(maxHeight: .infinity, alignment: .leading)
            }
            Rectangle().fill(color).frame(width: width).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .allowsHitTesting(false)
    }

    private func sharesHighlight(row: Int, column: Int, selected: Bool, dropping: Bool, bordered: Bool, formulaColor: Color?) -> Bool {
        guard row >= 0, column >= 0, row < session.rowCount, column < session.columnCount else { return false }
        if let formulaColor {
            return session.formulaColor(row: row, column: column) == formulaColor
        }
        if dropping {
            return isDropTarget(row: row, column: column)
        }
        if selected {
            return session.containsSelection(row: row, column: column)
        }
        if bordered {
            return session.style(row: row, column: column).bordered
        }
        return false
    }

    private func cellFill(selected: Bool, fill: Color?, formulaColor: Color?) -> Color {
        if let formulaColor {
            return formulaColor.opacity(0.16)
        }
        if selected {
            return appearance.mailboxIconColor.opacity(0.18)
        }
        return fill ?? Color.white
    }

    private func refocusFormulaEditor() {
        cellEditorFocused = false
        if formulaBarFocused {
            formulaFocusToken += 1
        } else if isEditingCell {
            focusCellEditor()
        }
    }

    /// A selected cell stays ready for typing. Delete clears it until editing starts.
    private func leaveCellEditing() {
        isEditingCell = false
        cellEditorFocused = false
        formulaBarFocused = false
        findFieldFocused = false
        SpreadsheetRowDeleteMonitor.isEditingCell = false
        SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = false
        guard isWorkspaceVisible else { return }
        SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = true
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func moveEditedSelection(rowDelta: Int, columnDelta: Int) {
        session.moveSelection(rowDelta: rowDelta, columnDelta: columnDelta)
        leaveCellEditing()
    }

    /// While the formula bar or the cell is being edited, the selected cell shows the same text as the formula bar.
    private func cellDisplayText(row: Int, column: Int, active: Bool) -> String {
        let editingThisCell = active
            && session.selectionKind == .cell
            && (formulaBarFocused || session.formulaText != session.rawText(row: row, column: column))
        if editingThisCell {
            return session.formulaText
        }
        return session.display(row: row, column: column)
    }

    /// The selected cell gets a new editor after editing starts, so focus has to be set again.
    private func focusCellEditor() {
        guard isWorkspaceVisible, session.selectionKind == .cell, isEditingCell else { return }
        cellEditorFocused = false
        DispatchQueue.main.async {
            cellEditorFocused = true
            SpreadsheetRowDeleteMonitor.placeCaretAtEnd()
        }
    }

    private static let textSwatches: [(String, Color)] = [
        ("Black", .black), ("Red", .red), ("Blue", .blue), ("Green", .green), ("Orange", .orange), ("Purple", .purple), ("White", .white)
    ]

    private static let highlightSwatches: [(String, Color)] = [
        ("Yellow", .yellow), ("Green", .green), ("Blue", .blue), ("Pink", .pink), ("Orange", .orange)
    ]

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
            // The binding applies a custom color itself, so selecting another cell does not edit it.
            ColorPicker("Custom", selection: selection, supportsOpacity: false)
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

    private func scriptOffset(_ style: SpreadsheetCellStyle) -> CGFloat {
        if style.superscript { return 5 * session.zoom }
        if style.subscripted { return -3 * session.zoom }
        return 0
    }

    private func cellFont(_ style: SpreadsheetCellStyle) -> Font {
        var size = style.fontSize * session.zoom
        if style.superscript || style.subscripted { size *= 0.72 }
        let weight: Font.Weight = style.bold ? .semibold : .regular
        if style.fontName.isEmpty || style.fontName == "System" {
            return .system(size: size, weight: weight)
        }
        return .custom(style.fontName, size: size).weight(weight)
    }
}

struct SpreadsheetCellStyle: Codable, Equatable {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var superscript = false
    var subscripted = false
    var alignmentRaw = "leading"
    var fontName = "Arial"
    var fontSize: Double = 12
    var textColorHex = ""
    var fillColorHex = ""
    var bordered = false
    var wrap = false
    var numberFormat = "general"
    var decimals = 2

    var alignment: Alignment {
        switch alignmentRaw {
        case "center": return .center
        case "trailing": return .trailing
        default: return .leading
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bold = try container.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try container.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try container.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strike = try container.decodeIfPresent(Bool.self, forKey: .strike) ?? false
        superscript = try container.decodeIfPresent(Bool.self, forKey: .superscript) ?? false
        subscripted = try container.decodeIfPresent(Bool.self, forKey: .subscripted) ?? false
        alignmentRaw = try container.decodeIfPresent(String.self, forKey: .alignmentRaw) ?? "leading"
        fontName = try container.decodeIfPresent(String.self, forKey: .fontName) ?? "Arial"
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 12
        textColorHex = try container.decodeIfPresent(String.self, forKey: .textColorHex) ?? ""
        fillColorHex = try container.decodeIfPresent(String.self, forKey: .fillColorHex) ?? ""
        bordered = try container.decodeIfPresent(Bool.self, forKey: .bordered) ?? false
        wrap = try container.decodeIfPresent(Bool.self, forKey: .wrap) ?? false
        numberFormat = try container.decodeIfPresent(String.self, forKey: .numberFormat) ?? "general"
        decimals = try container.decodeIfPresent(Int.self, forKey: .decimals) ?? 2
    }

    static func color(from hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    static func hex(from color: Color) -> String {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        let red = Int((converted.redComponent * 255).rounded())
        let green = Int((converted.greenComponent * 255).rounded())
        let blue = Int((converted.blueComponent * 255).rounded())
        return String(format: "%02X%02X%02X", red, green, blue)
    }
}

@MainActor
final class SpreadsheetSession: ObservableObject, OfficeClosableDocument {
    @Published var fileName = "Untitled"
    @Published var placedImages: [PlacedImageItem] = []
    @Published var selectedImageID: UUID?
    @Published var fileURL: URL?
    @Published var isDirty = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published var rowCount = 40
    @Published var columnCount = 12
    @Published var selectedRow = 0
    @Published var selectedColumn = 0
    @Published var selectionEndRow = 0
    @Published var selectionEndColumn = 0
    @Published var selectionKind = SheetSelection.cell
    @Published var formulaText = ""
    var editorWasShown = false
    /// The cell whose formula text the user changed and has not committed yet.
    private var editedFormulaAddress: String?
    @Published var zoom: CGFloat = 1
    @Published var columnWidths: [Int: CGFloat] = [:]
    @Published var rowHeights: [Int: CGFloat] = [:]
    @Published var values: [String: String] = [:] { didSet { hiddenRowCache = nil } }
    @Published var styles: [String: SpreadsheetCellStyle] = [:] { didSet { hiddenRowCache = nil } }
    @Published var notes: [String: String] = [:]
    @Published var extras = SheetExtras() { didSet { hiddenRowCache = nil } }
    @Published var dialog: SheetDialog?
    @Published var showsPageLayout = false
    @Published var editingBand: String?
    @Published var bandDraft = SheetPageText()
    @Published var selectedChartID: UUID?
    @Published var revealToken = 0
    var gridViewport = CGSize(width: 800, height: 500)
    private var hiddenRowCache: Set<Int>?
    @Published var sheetTabs: [SpreadsheetSheetTab] = []
    @Published var selectedSheetID = UUID()

    private var accessedURL: URL?
    private var storedSheets: [UUID: StoredSpreadsheetSheet] = [:]
    private var undoStack: [SheetSnapshot] = []
    private var redoStack: [SheetSnapshot] = []
    private var copiedFormat: SpreadsheetCellStyle?
    @Published var formatPainterActive = false
    private var lastFind = ""
    private var resizeAnchor: CGFloat?
    private var resizeRecorded = false

    init() {
        let id = UUID()
        sheetTabs = [SpreadsheetSheetTab(id: id, name: "Sheet1")]
        selectedSheetID = id
    }

    var selectedAddress: String {
        Self.address(row: selectedRow, column: selectedColumn)
    }

    var noteCount: Int { notes.count }

    func note(row: Int, column: Int) -> String? {
        let text = notes[Self.address(row: row, column: column)]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    func saveNote(address: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !trimmed.isEmpty else { return }
        recordUndo()
        notes[address] = trimmed
        isDirty = true
        setStatus("Comment saved on \(address).", error: false)
    }

    func deleteNote(address: String) {
        guard notes[address] != nil else { return }
        recordUndo()
        notes.removeValue(forKey: address)
        isDirty = true
        setStatus("Comment deleted from \(address).", error: false)
    }

    static let styleChoices = ["Body", "Title", "Heading 1", "Heading 2", "Heading 3"]
    static let formulaChoices = [
        FormulaChoice(title: "Sum", name: "SUM"),
        FormulaChoice(title: "Average", name: "AVERAGE"),
        FormulaChoice(title: "Min", name: "MIN"),
        FormulaChoice(title: "Max", name: "MAX"),
        FormulaChoice(title: "Count", name: "COUNT"),
        FormulaChoice(title: "CountA", name: "COUNTA"),
        FormulaChoice(title: "Product", name: "PRODUCT"),
        FormulaChoice(title: "Stdev", name: "STDEV"),
        FormulaChoice(title: "StdevP", name: "STDEVP"),
        FormulaChoice(title: "Var", name: "VAR"),
        FormulaChoice(title: "VarP", name: "VARP")
    ]

    var selectedStyle: SpreadsheetCellStyle {
        style(row: selectedRow, column: selectedColumn)
    }

    var selectedStyleName: String {
        let style = selectedStyle
        if style.bold, style.fontSize == 28 { return "Title" }
        if style.bold, style.fontSize == 22 { return "Heading 1" }
        if style.bold, style.fontSize == 18 { return "Heading 2" }
        if style.bold, style.fontSize == 16 { return "Heading 3" }
        return "Body"
    }

    func columnWidth(_ column: Int) -> CGFloat {
        if isColumnHidden(column) { return 0 }
        return (columnWidths[column] ?? 88) * zoom
    }

    func rowHeight(_ row: Int) -> CGFloat {
        if isRowHidden(row) { return 0 }
        return baseRowHeight(row) * zoom
    }

    func baseRowHeight(_ row: Int) -> CGFloat {
        if let custom = rowHeights[row] {
            return custom
        }
        let wraps = (0..<columnCount).contains { style(row: row, column: $0).wrap }
        return wraps ? 40 : 24
    }

    func isRowHidden(_ row: Int) -> Bool {
        if extras.hiddenRows.isEmpty, extras.filter?.hidden.isEmpty ?? true { return false }
        if hiddenRowCache == nil { hiddenRowCache = computeFilteredRows().union(extras.hiddenRows) }
        return hiddenRowCache?.contains(row) ?? false
    }

    func isColumnHidden(_ column: Int) -> Bool {
        !extras.hiddenColumns.isEmpty && extras.hiddenColumns.contains(column)
    }

    func hasCellExtras(row: Int, column: Int) -> Bool {
        if hasFilterButton(row: row, column: column) || hyperlink(row: row, column: column) != nil { return true }
        guard let area = extras.printArea, area.contains(row: row, column: column) else { return false }
        return row == area.minRow || row == area.maxRow || column == area.minColumn || column == area.maxColumn
    }

    var selectionBounds: (minRow: Int, maxRow: Int, minColumn: Int, maxColumn: Int) {
        switch selectionKind {
        case .cell:
            return (selectedRow, selectedRow, selectedColumn, selectedColumn)
        case .row:
            return (min(selectedRow, selectionEndRow), max(selectedRow, selectionEndRow), 0, max(columnCount - 1, 0))
        case .column:
            return (0, max(rowCount - 1, 0), selectedColumn, selectedColumn)
        case .range:
            return (
                min(selectedRow, selectionEndRow),
                max(selectedRow, selectionEndRow),
                min(selectedColumn, selectionEndColumn),
                max(selectedColumn, selectionEndColumn)
            )
        }
    }

    var canMoveSelection: Bool {
        selectionKind == .cell || selectionKind == .row || selectionKind == .range
    }

    /// Bottom-right corner of the current selection, in the grid’s coordinates.
    func selectionHandlePoint() -> CGPoint {
        let bounds = selectionBounds
        var x: CGFloat = 42
        for column in 0...max(bounds.maxColumn, 0) {
            x += columnWidth(column)
        }
        var y: CGFloat = 24
        for row in 0...max(bounds.maxRow, 0) {
            y += rowHeight(row)
        }
        return CGPoint(x: x, y: y)
    }

    func beginHandleSelection() {
        commitFormula()
        let bounds = selectionBounds
        selectedRow = bounds.minRow
        selectedColumn = bounds.minColumn
        selectionEndRow = bounds.maxRow
        selectionEndColumn = bounds.maxColumn
        if bounds.minRow == bounds.maxRow, bounds.minColumn == bounds.maxColumn {
            selectionKind = .cell
        } else if selectionKind != .row {
            selectionKind = .range
        }
        formulaText = values[selectedAddress] ?? ""
    }

    func selectionDragIndex(at point: CGPoint) -> (row: Int, column: Int) {
        var bottom: CGFloat = 24
        for row in 0..<rowCount { bottom += rowHeight(row) }
        var right: CGFloat = 42
        for column in 0..<columnCount { right += columnWidth(column) }
        if point.y > bottom {
            let step = max(rowHeight(max(rowCount - 1, 0)), 1)
            rowCount += max(1, Int(ceil((point.y - bottom) / step)))
        }
        if point.x > right {
            let step = max(columnWidth(max(columnCount - 1, 0)), 1)
            columnCount += max(1, Int(ceil((point.x - right) / step)))
        }
        if let index = cellIndex(at: point) {
            return index
        }
        let row = min(max(rowIndex(atY: max(point.y, 24)), 0), max(rowCount - 1, 0))
        if point.x < 42 { return (row, 0) }
        return (row, max(columnCount - 1, 0))
    }

    func extendHandleSelection(toRow row: Int, column: Int) {
        let nextRow = min(max(row, 0), max(rowCount - 1, 0))
        let nextColumn = min(max(column, 0), max(columnCount - 1, 0))
        if nextRow == selectedRow, nextColumn == selectedColumn,
           selectionEndRow == nextRow, selectionEndColumn == nextColumn,
           selectionKind == .cell {
            return
        }
        selectionKind = .range
        selectionEndRow = nextRow
        selectionEndColumn = nextColumn
        formulaText = values[selectedAddress] ?? ""
    }

    func finishHandleSelection() {
        if selectionEndRow == selectedRow, selectionEndColumn == selectedColumn {
            selectionKind = .cell
        }
        applyCopiedFormatIfNeeded()
    }

    func containsSelectedRow(_ row: Int) -> Bool {
        guard selectionKind == .row else { return false }
        let bounds = selectionBounds
        return row >= bounds.minRow && row <= bounds.maxRow
    }

    func containsSelection(row: Int, column: Int) -> Bool {
        let bounds = selectionBounds
        return row >= bounds.minRow && row <= bounds.maxRow && column >= bounds.minColumn && column <= bounds.maxColumn
    }

    func rowIndex(atY y: CGFloat) -> Int {
        var cursor = y - 24
        if cursor <= 0 { return 0 }
        var row = 0
        while row < rowCount - 1 {
            let height = rowHeight(row)
            if cursor < height { return row }
            cursor -= height
            row += 1
        }
        return max(rowCount - 1, 0)
    }

    func cellIndex(at point: CGPoint) -> (row: Int, column: Int)? {
        guard point.y >= 24 else { return nil }
        var cursor = point.x - 42
        guard cursor >= 0 else { return nil }
        var column = 0
        while column < columnCount - 1 {
            let width = columnWidth(column)
            if cursor < width { break }
            cursor -= width
            column += 1
        }
        return (rowIndex(atY: point.y), column)
    }

    func deleteSelectedImage() {
        guard let id = selectedImageID else { return }
        placedImages.removeAll { $0.id == id }
        selectedImageID = nil
        isDirty = true
    }

    func select(row: Int, column: Int) {
        commitFormula()
        selectedImageID = nil
        selectedChartID = nil
        selectionKind = .cell
        selectedRow = row
        selectedColumn = column
        selectionEndRow = row
        selectionEndColumn = column
        formulaText = values[Self.address(row: row, column: column)] ?? ""
        applyCopiedFormatIfNeeded()
    }

    func selectRow(_ row: Int) {
        commitFormula()
        selectedImageID = nil
        selectedChartID = nil
        selectionKind = .row
        selectedRow = row
        selectionEndRow = row
        selectedColumn = 0
        selectionEndColumn = max(columnCount - 1, 0)
        formulaText = values[selectedAddress] ?? ""
        applyCopiedFormatIfNeeded()
    }

    func extendRowSelection(to row: Int) {
        selectionKind = .row
        selectionEndRow = min(max(row, 0), max(rowCount - 1, 0))
        formulaText = values[selectedAddress] ?? ""
    }

    func selectColumn(_ column: Int) {
        commitFormula()
        selectedImageID = nil
        selectedChartID = nil
        selectionKind = .column
        selectedColumn = column
        selectionEndColumn = column
        selectionEndRow = max(rowCount - 1, 0)
        formulaText = values[selectedAddress] ?? ""
        applyCopiedFormatIfNeeded()
    }

    func resizeColumn(_ column: Int, translation: CGFloat) {
        if resizeAnchor == nil {
            resizeAnchor = columnWidths[column] ?? 88
            if !resizeRecorded {
                recordUndo()
                resizeRecorded = true
            }
        }
        let next = max(36, (resizeAnchor ?? 88) + translation / max(zoom, 0.1))
        columnWidths[column] = next
        isDirty = true
    }

    func resizeRow(_ row: Int, translation: CGFloat) {
        if resizeAnchor == nil {
            resizeAnchor = rowHeights[row] ?? (rowHeight(row) / max(zoom, 0.1))
            if !resizeRecorded {
                recordUndo()
                resizeRecorded = true
            }
        }
        let next = max(16, (resizeAnchor ?? 24) + translation / max(zoom, 0.1))
        rowHeights[row] = next
        isDirty = true
    }

    func finishResize() {
        resizeAnchor = nil
        resizeRecorded = false
    }

    private func applyCopiedFormatIfNeeded() {
        guard formatPainterActive, let copiedFormat else { return }
        recordUndo()
        for address in selectedAddresses() {
            styles[address] = copiedFormat
        }
        formatPainterActive = false
        isDirty = true
        setStatus("Cloned the format onto \(selectionRange.text).", error: false)
    }

    private func selectedAddresses() -> [String] {
        let bounds = selectionBounds
        var addresses: [String] = []
        for row in bounds.minRow...bounds.maxRow {
            for column in bounds.minColumn...bounds.maxColumn {
                addresses.append(Self.address(row: row, column: column))
            }
        }
        return addresses
    }

    func insertFunction(_ name: String) {
        commitFormula()
        let range = suggestedFunctionRange()
        selectionKind = .cell
        selectionEndRow = selectedRow
        selectionEndColumn = selectedColumn
        editFormula(range.isEmpty ? "=\(name)()" : "=\(name)(\(range))")
    }

    private func suggestedFunctionRange() -> String {
        switch selectionKind {
        case .column:
            if selectedRow > 0 {
                let column = Self.columnName(selectedColumn)
                return "\(column)1:\(column)\(selectedRow)"
            }
            let column = Self.columnName(selectedColumn)
            return "\(column)2:\(column)\(max(rowCount, 2))"
        case .row:
            let bounds = selectionBounds
            if bounds.minRow != bounds.maxRow {
                return "A\(bounds.minRow + 1):\(Self.columnName(max(columnCount - 1, 0)))\(bounds.maxRow + 1)"
            }
            if selectedColumn > 0 {
                return "A\(selectedRow + 1):\(Self.columnName(selectedColumn - 1))\(selectedRow + 1)"
            }
            return "B\(selectedRow + 1):\(Self.columnName(max(columnCount - 1, 1)))\(selectedRow + 1)"
        case .range:
            let bounds = selectionBounds
            let start = "\(Self.columnName(bounds.minColumn))\(bounds.minRow + 1)"
            let end = "\(Self.columnName(bounds.maxColumn))\(bounds.maxRow + 1)"
            return start == end ? start : "\(start):\(end)"
        case .cell:
            if let above = contiguousNumberRange(vertical: true) { return above }
            if let left = contiguousNumberRange(vertical: false) { return left }
            return ""
        }
    }

    private func contiguousNumberRange(vertical: Bool) -> String? {
        if vertical {
            guard selectedRow > 0, hasNumber(row: selectedRow - 1, column: selectedColumn) else { return nil }
            var start = selectedRow - 1
            while start > 0, hasNumber(row: start - 1, column: selectedColumn) {
                start -= 1
            }
            let column = Self.columnName(selectedColumn)
            return "\(column)\(start + 1):\(column)\(selectedRow)"
        }
        guard selectedColumn > 0, hasNumber(row: selectedRow, column: selectedColumn - 1) else { return nil }
        var start = selectedColumn - 1
        while start > 0, hasNumber(row: selectedRow, column: start - 1) {
            start -= 1
        }
        return "\(Self.columnName(start))\(selectedRow + 1):\(Self.columnName(selectedColumn - 1))\(selectedRow + 1)"
    }

    private func hasNumber(row: Int, column: Int) -> Bool {
        numericValue(of: Self.address(row: row, column: column), visiting: []) != nil
    }

    var isCreatingFormula: Bool {
        guard formulaText.hasPrefix("=") else { return false }
        if formulaText != (values[selectedAddress] ?? "") { return true }
        let trimmed = formulaText.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return false }
        return "=+-*/(, :".contains(last)
    }

    func formulaHighlights() -> [FormulaHighlight] {
        guard formulaText.hasPrefix("=") else { return [] }
        return Self.formulaReferences(in: formulaText).enumerated().map { index, reference in
            FormulaHighlight(range: reference.range, colorIndex: index % Self.formulaColorCount)
        }
    }

    func formulaColor(row: Int, column: Int) -> Color? {
        guard formulaText.hasPrefix("=") else { return nil }
        for (index, reference) in Self.formulaReferences(in: formulaText).enumerated() {
            if reference.contains(row: row, column: column) {
                return Self.formulaColor(index % Self.formulaColorCount)
            }
        }
        return nil
    }

    func insertCellReference(row: Int, column: Int) {
        insertReference(Self.address(row: row, column: column))
    }

    func insertColumnReference(_ column: Int) {
        let name = Self.columnName(column)
        insertReference("\(name)1:\(name)\(max(rowCount, 1))")
    }

    func insertRowReference(_ row: Int) {
        insertReference("A\(row + 1):\(Self.columnName(max(columnCount - 1, 0)))\(row + 1)")
    }

    private func insertReference(_ reference: String) {
        var text = formulaText
        if text.isEmpty { text = "=" }
        guard text.hasPrefix("=") else { return }
        if let last = text.last, "=+-*/(, :".contains(last) {
            text += reference
        } else if let span = Self.lastReferenceRange(in: text) {
            text.replaceSubrange(span, with: reference)
        } else {
            text += reference
        }
        editFormula(text)
    }

    func editFormula(_ text: String) {
        guard text != formulaText else { return }
        formulaText = text
        editedFormulaAddress = selectedAddress
    }

    func commitFormula() {
        let key = selectedAddress
        let trimmed = formulaText
        editedFormulaAddress = nil
        if (values[key] ?? "") != trimmed {
            recordUndo()
            if trimmed.isEmpty {
                values.removeValue(forKey: key)
            } else {
                values[key] = trimmed
            }
            isDirty = true
        }
    }

    func rawText(row: Int, column: Int) -> String {
        values[Self.address(row: row, column: column)] ?? ""
    }

    func display(row: Int, column: Int) -> String {
        let raw = values[Self.address(row: row, column: column)] ?? ""
        let shown = raw.hasPrefix("=") ? evaluate(String(raw.dropFirst()), visiting: []) : raw
        return formatted(shown, style: style(row: row, column: column))
    }

    func style(row: Int, column: Int) -> SpreadsheetCellStyle {
        styles[Self.address(row: row, column: column)] ?? SpreadsheetCellStyle()
    }

    func toggleBold() { updateStyle { $0.bold.toggle() } }
    func toggleItalic() { updateStyle { $0.italic.toggle() } }
    func toggleUnderline() { updateStyle { $0.underline.toggle() } }
    func toggleStrike() { updateStyle { $0.strike.toggle() } }

    func toggleSuperscript() {
        updateStyle { style in
            style.superscript.toggle()
            if style.superscript { style.subscripted = false }
        }
    }

    func toggleSubscript() {
        updateStyle { style in
            style.subscripted.toggle()
            if style.subscripted { style.superscript = false }
        }
    }
    func toggleWrap() { updateStyle { $0.wrap.toggle() } }
    func toggleBorder() { updateStyle { $0.bordered.toggle() } }

    func applyStyle(_ name: String) {
        updateStyle { style in
            switch name {
            case "Title":
                style.bold = true
                style.fontSize = 28
            case "Heading 1":
                style.bold = true
                style.fontSize = 22
            case "Heading 2":
                style.bold = true
                style.fontSize = 18
            case "Heading 3":
                style.bold = true
                style.fontSize = 16
            default:
                style.bold = false
                style.fontSize = 12
            }
        }
    }

    func setFontName(_ name: String) { updateStyle { $0.fontName = name } }
    func setFontSize(_ size: Double) { updateStyle { $0.fontSize = size } }
    func setTextColor(_ color: Color) { updateStyle { $0.textColorHex = SpreadsheetCellStyle.hex(from: color) } }
    func setFillColor(_ color: Color) { updateStyle { $0.fillColorHex = SpreadsheetCellStyle.hex(from: color) } }
    func clearFill() { updateStyle { $0.fillColorHex = "" } }

    func moveSelection(rowDelta: Int, columnDelta: Int) {
        commitFormula()
        var row = selectedRow + rowDelta
        var column = selectedColumn + columnDelta
        if row < 0 { row = 0 }
        if column < 0 { column = 0 }
        let stepRow = rowDelta < 0 ? -1 : 1
        let stepColumn = columnDelta < 0 ? -1 : 1
        while row > 0, row < rowCount, isRowHidden(row) { row += stepRow }
        if isRowHidden(row) { row = selectedRow }
        while column > 0, column < columnCount, isColumnHidden(column) { column += stepColumn }
        if isColumnHidden(column) { column = selectedColumn }
        selectedChartID = nil
        if row >= rowCount { rowCount = row + 1 }
        if column >= columnCount { columnCount = column + 1 }
        selectionKind = .cell
        selectedRow = row
        selectedColumn = column
        selectionEndRow = row
        selectionEndColumn = column
        formulaText = values[selectedAddress] ?? ""
    }

    func moveSelection(startingAtRow destRow: Int, column destColumn: Int) {
        guard canMoveSelection else { return }
        commitFormula()
        let bounds = selectionBounds
        let height = bounds.maxRow - bounds.minRow + 1
        let width = bounds.maxColumn - bounds.minColumn + 1
        let rowDelta = destRow - bounds.minRow
        let columnDelta = destColumn - bounds.minColumn
        guard rowDelta != 0 || columnDelta != 0 else { return }
        recordUndo()
        var movingValues: [(Int, Int, String)] = []
        var movingStyles: [(Int, Int, SpreadsheetCellStyle)] = []
        for row in bounds.minRow...bounds.maxRow {
            for column in bounds.minColumn...bounds.maxColumn {
                let key = Self.address(row: row, column: column)
                if let value = values[key] {
                    movingValues.append((row, column, value))
                }
                if let style = styles[key] {
                    movingStyles.append((row, column, style))
                }
            }
        }
        var movingHeights: [Int: CGFloat] = [:]
        if selectionKind == .row, columnDelta == 0 {
            for row in bounds.minRow...bounds.maxRow {
                if let heightValue = rowHeights[row] {
                    movingHeights[row] = heightValue
                }
                rowHeights.removeValue(forKey: row)
            }
        }
        for row in bounds.minRow...bounds.maxRow {
            for column in bounds.minColumn...bounds.maxColumn {
                let key = Self.address(row: row, column: column)
                values.removeValue(forKey: key)
                styles.removeValue(forKey: key)
            }
        }
        rowCount = max(rowCount, destRow + height)
        columnCount = max(columnCount, destColumn + width)
        for item in movingValues {
            values[Self.address(row: item.0 + rowDelta, column: item.1 + columnDelta)] = item.2
        }
        for item in movingStyles {
            styles[Self.address(row: item.0 + rowDelta, column: item.1 + columnDelta)] = item.2
        }
        moveCellExtras(SheetRange(minRow: bounds.minRow, maxRow: bounds.maxRow, minColumn: bounds.minColumn, maxColumn: bounds.maxColumn),
                       rowDelta: rowDelta, columnDelta: columnDelta)
        for (row, heightValue) in movingHeights {
            rowHeights[row + rowDelta] = heightValue
        }
        selectedRow = destRow
        selectedColumn = destColumn
        selectionEndRow = destRow + height - 1
        selectionEndColumn = destColumn + width - 1
        if height == 1, width == 1 {
            selectionKind = .cell
        } else if destColumn == 0, width == columnCount {
            selectionKind = .row
        } else {
            selectionKind = .range
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Moved the selection.", error: false)
    }
    func setNumberFormat(_ format: String) { updateStyle { $0.numberFormat = format } }

    func changeDecimals(_ delta: Int) {
        updateStyle { style in
            style.decimals = min(8, max(0, style.decimals + delta))
            if style.numberFormat == "general" { style.numberFormat = "number" }
        }
    }

    func setAlignRaw(_ raw: String) { updateStyle { $0.alignmentRaw = raw } }

    func setAlign(_ alignment: Alignment) {
        updateStyle { style in
            switch alignment {
            case .center: style.alignmentRaw = "center"
            case .trailing: style.alignmentRaw = "trailing"
            default: style.alignmentRaw = "leading"
            }
        }
    }

    func clearFormatting() {
        updateStyle { $0 = SpreadsheetCellStyle() }
    }

    func clearCell() {
        commitFormula()
        let addresses = selectedAddresses()
        guard addresses.contains(where: { values[$0] != nil || extras.hyperlinks[$0] != nil }) else { return }
        recordUndo()
        var next = values
        for address in addresses {
            next.removeValue(forKey: address)
        }
        values = next
        if addresses.contains(where: { extras.hyperlinks[$0] != nil }) {
            for address in addresses { extras.hyperlinks.removeValue(forKey: address) }
        }
        formulaText = ""
        isDirty = true
    }

    func copyFormat() {
        commitFormula()
        if formatPainterActive {
            formatPainterActive = false
            setStatus("Cancelled Clone.", error: false)
            return
        }
        copiedFormat = selectedStyle
        formatPainterActive = true
        setStatus("Click a cell to clone the format onto it.", error: false)
    }

    func copySelection() {
        finishBandEdit()
        commitFormula()
        let text: String
        let bounds = selectionBounds
        if bounds.minRow == bounds.maxRow, bounds.minColumn == bounds.maxColumn {
            text = values[selectedAddress] ?? ""
        } else {
            text = (bounds.minRow...bounds.maxRow).map { row in
                (bounds.minColumn...bounds.maxColumn).map { column in
                    values[Self.address(row: row, column: column)] ?? ""
                }.joined(separator: "\t")
            }.joined(separator: "\n")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        setStatus("Copied the selection.", error: false)
    }

    func cutSelection() {
        finishBandEdit()
        copySelection()
        clearCell()
        setStatus("Cut the selection.", error: false)
    }

    func pasteSelection() {
        finishBandEdit()
        guard let text = NSPasteboard.general.string(forType: .string) else {
            setStatus("The clipboard has no text to paste.", error: true)
            return
        }
        commitFormula()
        recordUndo()
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if normalized.hasSuffix("\n"), lines.last == "" {
            lines.removeLast()
        }
        let block = lines.count > 1 || lines.contains(where: { $0.contains("\t") })
        if block {
            let startRow = selectionKind == .column ? 0 : selectionBounds.minRow
            let startColumn = selectionKind == .row ? 0 : (selectionKind == .column ? selectedColumn : selectionBounds.minColumn)
            var pastedRows = 0
            var pastedColumns = 1
            for (rowOffset, line) in lines.enumerated() {
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                pastedRows = rowOffset + 1
                pastedColumns = max(pastedColumns, parts.count)
                let row = startRow + rowOffset
                rowCount = max(rowCount, row + 1)
                for (columnOffset, part) in parts.enumerated() {
                    let column = startColumn + columnOffset
                    columnCount = max(columnCount, column + 1)
                    let key = Self.address(row: row, column: column)
                    if part.isEmpty { values.removeValue(forKey: key) } else { values[key] = part }
                }
            }
            selectionKind = .range
            selectedRow = startRow
            selectedColumn = startColumn
            selectionEndRow = startRow + max(pastedRows - 1, 0)
            selectionEndColumn = startColumn + max(pastedColumns - 1, 0)
        } else if text.isEmpty {
            values.removeValue(forKey: selectedAddress)
        } else {
            values[selectedAddress] = normalized
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
        setStatus("Pasted the selection.", error: false)
    }

    func undo() {
        finishBandEdit()
        commitFormula()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot())
        restore(previous)
    }

    func redo() {
        finishBandEdit()
        commitFormula()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot())
        restore(next)
    }

    func zoomIn() {
        zoom = min(2, zoom + 0.1)
    }

    func zoomOut() {
        zoom = max(0.7, zoom - 0.1)
    }

    func find(_ text: String, matchCase: Bool = false) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = matchCase ? [] : [.caseInsensitive, .diacriticInsensitive]
        guard !query.isEmpty else { return }
        lastFind = query
        let startRow = selectedRow
        let startColumn = selectedColumn
        var row = startRow
        var column = startColumn + 1
        let total = rowCount * columnCount
        for _ in 0..<total {
            if column >= columnCount {
                column = 0
                row = (row + 1) % rowCount
            }
            let shown = display(row: row, column: column)
            let raw = values[Self.address(row: row, column: column)] ?? ""
            if raw.isEmpty { column += 1; continue }
            if shown.range(of: query, options: options) != nil || raw.range(of: query, options: options) != nil {
                reveal(row: row, column: column)
                setStatus("Found \(query) in \(selectedAddress).", error: false)
                return
            }
            column += 1
        }
        setStatus("No cell contains \(query).", error: true)
    }

    func insertRow() { insertRows(below: false) }

    func insertColumn() { insertColumns(after: false) }

    func deleteRow() {
        commitFormula()
        let span = selectedRowSpan
        let count = span.count
        guard rowCount > count else {
            setStatus("A sheet needs at least one row.", error: true)
            return
        }
        recordUndo()
        for row in span.reversed() {
            clearRow(row)
            rowHeights.removeValue(forKey: row)
            shiftRows(startingAt: row + 1, by: -1)
            rowCount -= 1
        }
        selectedRow = min(span.lowerBound, rowCount - 1)
        selectionEndRow = selectedRow
        if selectionKind == .range {
            selectionKind = .cell
            selectionEndColumn = selectedColumn
        }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
    }

    func deleteColumn() { deleteSelectedColumns() }

    func insertImage() {
        guard let url = PlacedImagePicker.choose() else { return }
        placeImage(at: url)
    }

    func placeImage(at url: URL) {
        let origin = CGPoint(x: 48 + CGFloat(placedImages.count * 16), y: 48 + CGFloat(placedImages.count * 16))
        guard let item = PlacedImageItem.load(url: url, at: origin) else { return }
        placedImages.append(item)
        selectedImageID = item.id
        isDirty = true
    }

    func newSheet() {
        guard OfficeClosePrompt.confirmClose(self) else { return }
        stopAccessing()
        values = [:]
        styles = [:]
        notes = [:]
        columnWidths = [:]
        rowHeights = [:]
        extras = SheetExtras()
        selectedChartID = nil
        placedImages = []
        selectedImageID = nil
        rowCount = 40
        columnCount = 12
        selectedRow = 0
        selectedColumn = 0
        selectionEndRow = 0
        selectionEndColumn = 0
        selectionKind = .cell
        formulaText = ""
        editedFormulaAddress = nil
        fileURL = nil
        fileName = "Untitled"
        isDirty = false
        undoStack = []
        redoStack = []
        formatPainterActive = false
        resetSheets()
        setStatus("New spreadsheet.", error: false)
    }

    func selectSheet(_ id: UUID) {
        guard id != selectedSheetID, sheetTabs.contains(where: { $0.id == id }) else { return }
        finishBandEdit()
        commitFormula()
        storedSheets[selectedSheetID] = captureCurrentSheet()
        guard let stored = storedSheets[id] else { return }
        apply(stored)
        selectedSheetID = id
        selectedImageID = stored.selectedImageID
    }

    func addSheet() {
        finishBandEdit()
        commitFormula()
        storedSheets[selectedSheetID] = captureCurrentSheet()
        let id = UUID()
        let name = nextSheetName()
        sheetTabs.append(SpreadsheetSheetTab(id: id, name: name))
        storedSheets[id] = StoredSpreadsheetSheet.blank()
        apply(StoredSpreadsheetSheet.blank())
        selectedSheetID = id
        selectedImageID = nil
        isDirty = true
        setStatus("Added \(name).", error: false)
    }

    func renameSheet(_ id: UUID, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = sheetTabs.firstIndex(where: { $0.id == id }) else { return }
        let taken = sheetTabs.contains { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard !taken else {
            setStatus("Another sheet already uses that name.", error: true)
            return
        }
        sheetTabs[index].name = name
        isDirty = true
        setStatus("Renamed the sheet to \(name).", error: false)
    }

    func deleteSheet(_ id: UUID) {
        guard sheetTabs.count > 1, let index = sheetTabs.firstIndex(where: { $0.id == id }) else { return }
        finishBandEdit()
        commitFormula()
        if id != selectedSheetID {
            storedSheets[selectedSheetID] = captureCurrentSheet()
        }
        let name = sheetTabs[index].name
        sheetTabs.remove(at: index)
        storedSheets[id] = nil
        if selectedSheetID == id {
            let next = sheetTabs[min(index, sheetTabs.count - 1)]
            if let stored = storedSheets[next.id] {
                apply(stored)
                selectedImageID = stored.selectedImageID
            }
            selectedSheetID = next.id
        }
        isDirty = true
        setStatus("Deleted \(name).", error: false)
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

    var closePromptName: String { fileName }
    var closeSaveError: String? { status }
    var hasUnsavedChanges: Bool { isDirty }

    /// Text still being typed in a cell or the formula bar counts as an edit.
    func prepareForClose() {
        finishBandEdit()
        guard editorWasShown, editedFormulaAddress == selectedAddress else { return }
        commitFormula()
    }

    func discardUnsavedChanges() {
        isDirty = false
    }

    func open(url: URL) {
        guard OfficeClosePrompt.confirmClose(self) else { return }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        do {
            let native = try loadSpreadsheet(url)
            if !native {
                applySheetNoteSidecar(DocumentNoteSidecar.load([String: [String: String]].self, beside: url))
            }
            if accessed { accessedURL = url }
            fileURL = url
            fileName = url.lastPathComponent
            showsPageLayout = !extras.bands.isEmpty
            OfficeSaveFolder.shared.rememberFile(url)
            selectedRow = 0
            selectedColumn = 0
            selectionEndRow = 0
            selectionEndColumn = 0
            selectionKind = .cell
            formulaText = values[selectedAddress] ?? ""
            editedFormulaAddress = nil
            isDirty = false
            undoStack = []
            redoStack = []
            formatPainterActive = false
            selectedImageID = nil
            setStatus("Opened \(url.lastPathComponent).", error: false)
        } catch {
            if accessed { url.stopAccessingSecurityScopedResource() }
            setStatus("Could not open \(url.lastPathComponent).", error: true)
        }
    }

    func save() {
        commitFormula()
        let writable = Self.writableExtensions
        let existingWritable = fileURL.map { writable.contains($0.pathExtension.lowercased()) } ?? false
        let suggested = existingWritable ? (fileURL?.lastPathComponent ?? "Sheet.dagosheet") : sheetSaveName()
        guard let chosen = OfficeSaveFolder.shared.saveURL(fileURL: existingWritable ? fileURL : nil, suggestedName: suggested, documents: true) else {
            guard OfficeSaveFolder.shared.chooseFolder() != nil else { return }
            save()
            return
        }
        guard let url = OfficeSaveFolder.shared.lastingSaveURL(chosen, suggestedName: suggested) else { return }
        let destination = writable.contains(url.pathExtension.lowercased()) ? url : url.deletingPathExtension().appendingPathExtension("dagosheet")
        guard write(to: destination) else { return }
        adopt(destination)
    }

    private static let writableExtensions: Set<String> = ["csv", "tsv", "tab", "dagosheet", "xlsx", "xls", "ods"]

    /// Saves this tab into `folder`. Overwrites a file of the same name; otherwise asks for the name.
    func saveIntoFolder(_ folder: URL) {
        commitFormula()
        let name = sheetSaveName()
        let untitled = fileURL == nil || fileName.isEmpty || fileName == "Untitled"
        let destination = folder.appendingPathComponent(name)
        if !untitled, FileManager.default.fileExists(atPath: destination.path) {
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            let writable = Self.writableExtensions.contains(destination.pathExtension.lowercased())
                ? destination
                : destination.deletingPathExtension().appendingPathExtension("dagosheet")
            guard write(to: writable) else { return }
            adopt(writable)
            return
        }
        DocumentTabSaveDrag.shared.end()
        saveAs(folder: folder)
    }

    func saveAs(folder: URL? = nil) {
        commitFormula()
        finishBandEdit()
        guard let (url, format) = OfficeSaveAsPanel.run(suggestedName: sheetSaveName(), formats: OfficeSaveFormat.sheet, fallback: "dagosheet", folder: folder) else { return }
        if format.isExport {
            TransferStatus.beginExport(title: "Exporting spreadsheet…", detail: url.lastPathComponent, fraction: nil)
            let data = format.ext == "pdf" ? sheetPDFData() : SheetExport.html(exportPages(), title: (fileName as NSString).deletingPathExtension)
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            guard !data.isEmpty, (try? data.write(to: url, options: .atomic)) != nil else {
                setStatus("Could not save \(url.lastPathComponent).", error: true)
                TransferStatus.fail("Couldn’t export spreadsheet", detail: url.lastPathComponent)
                return
            }
            setStatus("Saved a copy as \(url.lastPathComponent).", error: false)
            TransferStatus.succeed("Exported \(url.lastPathComponent)")
            if format.ext == "pdf" {
                PDFTabStore.shared.open(url: url)
                NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
            }
            return
        }
        TransferStatus.beginExport(title: "Saving spreadsheet…", detail: url.lastPathComponent, fraction: nil)
        guard write(to: url) else {
            TransferStatus.fail("Couldn’t save spreadsheet", detail: url.lastPathComponent)
            return
        }
        adopt(url)
        TransferStatus.succeed("Saved \(url.lastPathComponent)")
    }

    private func sheetSaveName() -> String {
        if let fileURL {
            let ext = fileURL.pathExtension.lowercased()
            if Self.writableExtensions.contains(ext) {
                return fileURL.lastPathComponent
            }
            return fileURL.deletingPathExtension().lastPathComponent + ".dagosheet"
        }
        return "Sheet.dagosheet"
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
        OfficeSaveFolder.shared.noteSaved(url, documentsPage: .dagodigits)
    }

    /// Saves the sheet as a PDF and opens that PDF in the PDF viewer.
    func saveAsPDF() {
        writePrintedPDF()
    }

    /// Asks where to save the printed sheet as a PDF, then opens that PDF.
    func printAsPDF() {
        writePrintedPDF()
    }

    private func writePrintedPDF() {
        commitFormula()
        let stem = (fileName as NSString).deletingPathExtension
        let suggested = (stem.isEmpty ? "Sheet" : stem) + ".pdf"
        // Build the printed pages before the save panel. Drawing them after that
        // panel can produce a blank page even while Print Preview shows the sheet.
        let data = sheetPDFData()
        OfficePDFExport.saveAndOpen(suggestedName: suggested) { url in
            var wrote = false
            if !data.isEmpty, (try? data.write(to: url, options: .atomic)) != nil { wrote = true }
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
            message: "Export this spreadsheet to DagoDocs"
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

    @discardableResult
    private func write(to url: URL) -> Bool {
        commitFormula()
        do {
            let started = accessedURL?.standardizedFileURL == url.standardizedFileURL
                ? false
                : url.startAccessingSecurityScopedResource()
            let ext = url.pathExtension.lowercased()
            finishBandEdit()
            switch ext {
            case "csv", "tsv", "tab":
                let separator = ext == "csv" ? "," : "\t"
                try csvText(separator: separator).write(to: url, atomically: true, encoding: .utf8)
                DocumentNoteSidecar.save(sheetNoteSidecar(), beside: url)
            case "xlsx", "xls", "ods":
                let native = try nativeData()
                let pages = exportPages()
                let data: Data?
                switch ext {
                case "xlsx": data = SheetExport.xlsx(pages, native: native)
                case "xls": data = SheetXLS.write(pages, native: native)
                default: data = SheetExport.ods(pages, native: native)
                }
                guard let data else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url, options: .atomic)
            default:
                try nativeData().write(to: url, options: .atomic)
            }
            if started { url.stopAccessingSecurityScopedResource() }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
            return true
        } catch {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
            return false
        }
    }

    private func nativeData() throws -> Data {
        let pages = savedPages()
        let active = pages.first(where: { $0.name == currentSheetName }) ?? pages[0]
        let saved = SavedSheet(
            rowCount: active.rowCount,
            columnCount: active.columnCount,
            values: active.values,
            styles: active.styles,
            columnWidths: active.columnWidths,
            rowHeights: active.rowHeights,
            images: active.images,
            sheets: pages,
            activeSheet: sheetTabs.firstIndex(where: { $0.id == selectedSheetID }),
            notes: active.notes
        )
        return try JSONEncoder().encode(saved)
    }

    /// Returns true when the file carried DagoDigits' own data.
    @discardableResult
    private func loadSpreadsheet(_ url: URL) throws -> Bool {
        let ext = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)
        var embedded: Data?
        if ext == "xlsx" || ext == "ods" { embedded = SheetEmbeddedCopy.find(inPackage: data) }
        if ext == "xls" { embedded = SheetXLS.embeddedCopy(in: data) }
        if ext == "dagosheet" || embedded != nil {
            let saved = try JSONDecoder().decode(SavedSheet.self, from: embedded ?? data)
            if let pages = saved.sheets, !pages.isEmpty {
                installSavedPages(pages, active: saved.activeSheet ?? 0)
            } else {
                resetSheets()
                values = saved.values ?? [:]
                styles = saved.styles ?? [:]
                rowCount = max(saved.rowCount ?? 40, 1)
                columnCount = max(saved.columnCount ?? 12, 1)
                columnWidths = Self.sizeMap(saved.columnWidths)
                rowHeights = Self.sizeMap(saved.rowHeights)
                placedImages = saved.images ?? []
                notes = saved.notes ?? [:]
                extras = SheetExtras()
            }
            return true
        }
        placedImages = []
        notes = [:]
        if data.starts(with: SheetXLS.signature) {
            guard let sheets = SheetXLS.sheets(from: data), !sheets.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            installLoadedSheets(sheets)
            return false
        }
        if ["xlsx", "xlsm", "xltx", "xltm"].contains(ext) || data.starts(with: [0x50, 0x4B]) && ext == "xls" {
            guard let sheets = OfficeSpreadsheetXLSX.namedSheets(from: data), !sheets.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            installLoadedSheets(sheets)
            return false
        }
        if ["ods", "ots"].contains(ext) {
            guard let sheets = OfficeSpreadsheetODS.namedSheets(fromPackage: data), !sheets.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            installLoadedSheets(sheets)
            return false
        }
        if ext == "fods" {
            guard let xml = Self.readText(data), let sheets = OfficeSpreadsheetODS.namedSheets(fromXML: xml), !sheets.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            installLoadedSheets(sheets)
            return false
        }
        resetSheets()
        if ext == "slk" {
            guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(OfficeSpreadsheetText.sylkRows(text))
            return false
        }
        if ext == "dif" {
            guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
            loadRows(OfficeSpreadsheetText.difRows(text))
            return false
        }
        if ext == "xls", let xml = Self.readText(data), xml.contains("<Workbook") || xml.contains("<ss:Workbook") {
            loadRows(OfficeSpreadsheetText.spreadsheetMLRows(xml))
            return false
        }
        guard let text = Self.readText(data) else { throw CocoaError(.fileReadCorruptFile) }
        let separator: Character
        if ext == "tsv" || ext == "tab" {
            separator = "\t"
        } else {
            separator = OfficeSpreadsheetText.separator(in: text)
        }
        loadDelimited(text, separator: separator)
        return false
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
        notes = [:]
        columnWidths = [:]
        rowHeights = [:]
        extras = SheetExtras()
        rowCount = max(rows.count, 40)
        var widest = 1
        for (row, cells) in rows.enumerated() {
            widest = max(widest, cells.count)
            for (column, cell) in cells.enumerated() {
                if !cell.isEmpty {
                    values[Self.address(row: row, column: column)] = cell
                }
            }
        }
        columnCount = max(widest, 12)
    }

    private func exportPages() -> [SheetExportPage] {
        commitFormula()
        storedSheets[selectedSheetID] = captureCurrentSheet()
        let original = values
        defer { values = original }
        var used = Set<String>()
        return sheetTabs.compactMap { tab in
            guard let stored = storedSheets[tab.id] else { return nil }
            values = stored.values
            var cells: [SheetExportCell] = []
            var rows = 1
            var columns = 1
            for key in Set(stored.values.keys).union(stored.styles.keys) {
                guard let at = Self.parseAddress(key), at.row < stored.rowCount, at.column < stored.columnCount else { continue }
                let raw = stored.values[key] ?? ""
                let style = stored.styles[key] ?? SpreadsheetCellStyle()
                if raw.isEmpty && style == SpreadsheetCellStyle() { continue }
                let value = raw.hasPrefix("=") ? evaluate(String(raw.dropFirst()), visiting: []) : raw
                cells.append(SheetExportCell(row: at.row, column: at.column, raw: raw, value: value,
                                             display: formatted(value, style: style), style: style, link: stored.extras.hyperlinks[key]))
                rows = max(rows, at.row + 1)
                columns = max(columns, at.column + 1)
            }
            return SheetExportPage(
                name: Self.xlsxSheetName(tab.name, used: &used),
                rows: rows,
                columns: columns,
                cells: cells,
                columnWidths: stored.columnWidths.filter { $0.key < stored.columnCount }.mapValues { Double($0) },
                rowHeights: stored.rowHeights.filter { $0.key < stored.rowCount }.mapValues { Double($0) },
                bands: stored.extras.bands,
                hiddenRows: Set(stored.extras.hiddenRows.filter { $0 < stored.rowCount }),
                hiddenColumns: Set(stored.extras.hiddenColumns.filter { $0 < stored.columnCount })
            )
        }
    }

    private func csvText(separator: String) -> String {
        (0..<rowCount).map { row in
            (0..<columnCount).map { column in
                display(row: row, column: column)
            }.joined(separator: separator)
        }.joined(separator: "\n")
    }

    func evaluate(_ expression: String, visiting: Set<String>) -> String {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        if let range = Self.functionRange(upper), let name = Self.functionName(upper) {
            let numbers = range.compactMap { numericValue(of: $0, visiting: visiting) }
            switch name {
            case "SUM":
                return Self.format(numbers.reduce(0, +))
            case "AVERAGE":
                return numbers.isEmpty ? "0" : Self.format(numbers.reduce(0, +) / Double(numbers.count))
            case "MIN":
                return Self.format(numbers.min() ?? 0)
            case "MAX":
                return Self.format(numbers.max() ?? 0)
            case "COUNT":
                return "\(numbers.count)"
            case "COUNTA":
                return "\(range.filter { !(values[$0] ?? "").isEmpty }.count)"
            case "PRODUCT":
                return numbers.isEmpty ? "0" : Self.format(numbers.reduce(1, *))
            case "STDEV":
                return Self.spread(numbers, sample: true, root: true)
            case "STDEVP":
                return Self.spread(numbers, sample: false, root: true)
            case "VAR":
                return Self.spread(numbers, sample: true, root: false)
            case "VARP":
                return Self.spread(numbers, sample: false, root: false)
            default:
                break
            }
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

    static let formulaColorCount = 6

    static func formulaColor(_ index: Int) -> Color {
        switch index % formulaColorCount {
        case 0: return Color(red: 0.05, green: 0.42, blue: 0.86)
        case 1: return Color(red: 0.78, green: 0.16, blue: 0.16)
        case 2: return Color(red: 0.08, green: 0.52, blue: 0.24)
        case 3: return Color(red: 0.52, green: 0.22, blue: 0.70)
        case 4: return Color(red: 0.82, green: 0.42, blue: 0.02)
        default: return Color(red: 0.00, green: 0.50, blue: 0.55)
        }
    }

    static func formulaReferences(in text: String) -> [FormulaReference] {
        guard let regex = try? NSRegularExpression(pattern: "[A-Za-z]+[0-9]+(?::[A-Za-z]+[0-9]+)?") else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap { match in
            let raw = ns.substring(with: match.range)
            let parts = raw.split(separator: ":")
            guard let start = parseAddress(String(parts[0])) else { return nil }
            let end = parts.count == 2 ? parseAddress(String(parts[1])) : start
            guard let end else { return nil }
            return FormulaReference(range: match.range, start: start, end: end)
        }
    }

    static func lastReferenceRange(in text: String) -> Range<String.Index>? {
        guard let regex = try? NSRegularExpression(pattern: "[A-Za-z]+[0-9]+(?::[A-Za-z]+[0-9]+)?$") else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let range = Range(match.range, in: text) else { return nil }
        return range
    }

    private static func functionName(_ expression: String) -> String? {
        guard let open = expression.firstIndex(of: "(") else { return nil }
        let name = String(expression[..<open])
        return name.isEmpty ? nil : name
    }

    private static func spread(_ numbers: [Double], sample: Bool, root: Bool) -> String {
        let count = Double(numbers.count)
        guard numbers.count >= (sample ? 2 : 1) else { return "#ERR" }
        let mean = numbers.reduce(0, +) / count
        let sum = numbers.reduce(0.0) { partial, number in
            let delta = number - mean
            return partial + delta * delta
        }
        let variance = sum / (sample ? count - 1 : count)
        return Self.format(root ? variance.squareRoot() : variance)
    }

    private static func functionRange(_ expression: String) -> [String]? {
        guard let open = expression.firstIndex(of: "("), expression.hasSuffix(")") else { return nil }
        let inside = expression[expression.index(after: open)..<expression.index(before: expression.endIndex)]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if inside.isEmpty { return [] }
        var addresses: [String] = []
        for rawPart in inside.split(separator: ",") {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            let ends = part.split(separator: ":")
            if ends.count == 1, let cell = parseAddress(String(ends[0]).trimmingCharacters(in: .whitespaces)) {
                addresses.append(address(row: cell.row, column: cell.column))
                continue
            }
            guard ends.count == 2,
                  let start = parseAddress(String(ends[0]).trimmingCharacters(in: .whitespaces)),
                  let end = parseAddress(String(ends[1]).trimmingCharacters(in: .whitespaces)) else { return nil }
            for row in min(start.row, end.row)...max(start.row, end.row) {
                for column in min(start.column, end.column)...max(start.column, end.column) {
                    addresses.append(address(row: row, column: column))
                }
            }
        }
        return addresses
    }

    nonisolated static func parseAddress(_ raw: String) -> (row: Int, column: Int)? {
        let letters = raw.prefix(while: { $0.isLetter })
        let digits = raw.drop(while: { $0.isLetter })
        guard !letters.isEmpty, let row = Int(digits), row > 0 else { return nil }
        var column = 0
        for scalar in letters.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            column = column * 26 + Int(scalar.value - 64)
        }
        return (row - 1, column - 1)
    }

    nonisolated static func columnName(_ column: Int) -> String {
        var value = column
        var name = ""
        repeat {
            name = String(UnicodeScalar(65 + (value % 26))!) + name
            value = value / 26 - 1
        } while value >= 0
        return name
    }

    private func updateStyle(_ change: (inout SpreadsheetCellStyle) -> Void) {
        commitFormula()
        let addresses = selectedAddresses()
        let changes = addresses.contains { address in
            let style = styles[address] ?? SpreadsheetCellStyle()
            var next = style
            change(&next)
            return next != style
        }
        guard changes else { return }
        recordUndo()
        for address in selectedAddresses() {
            var style = styles[address] ?? SpreadsheetCellStyle()
            change(&style)
            styles[address] = style
        }
        isDirty = true
    }

    func recordUndo() {
        undoStack.append(snapshot())
        if undoStack.count > 40 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    private func snapshot() -> SheetSnapshot {
        SheetSnapshot(
            values: values,
            styles: styles,
            rowCount: rowCount,
            columnCount: columnCount,
            selectedRow: selectedRow,
            selectedColumn: selectedColumn,
            selectionEndRow: selectionEndRow,
            selectionEndColumn: selectionEndColumn,
            selectionKind: selectionKind,
            columnWidths: columnWidths,
            rowHeights: rowHeights,
            notes: notes,
            extras: extras
        )
    }

    private func restore(_ snapshot: SheetSnapshot) {
        values = snapshot.values
        styles = snapshot.styles
        rowCount = snapshot.rowCount
        columnCount = snapshot.columnCount
        selectedRow = min(snapshot.selectedRow, rowCount - 1)
        selectedColumn = min(snapshot.selectedColumn, columnCount - 1)
        selectionEndRow = min(snapshot.selectionEndRow, rowCount - 1)
        selectionEndColumn = min(snapshot.selectionEndColumn, columnCount - 1)
        selectionKind = snapshot.selectionKind
        columnWidths = snapshot.columnWidths
        rowHeights = snapshot.rowHeights
        notes = snapshot.notes
        extras = snapshot.extras
        if let id = selectedChartID, !extras.charts.contains(where: { $0.id == id }) { selectedChartID = nil }
        formulaText = values[selectedAddress] ?? ""
        isDirty = true
    }

    func shiftRows(startingAt start: Int, by delta: Int) {
        guard delta != 0 else { return }
        rowHeights = Self.shiftedSizes(rowHeights, startingAt: start, by: delta)
        var nextValues: [String: String] = [:]
        var nextStyles: [String: SpreadsheetCellStyle] = [:]
        var nextNotes: [String: String] = [:]
        for row in 0..<rowCount {
            let destination = row >= start ? row + delta : row
            guard destination >= 0 else { continue }
            for column in 0..<columnCount {
                let oldKey = Self.address(row: row, column: column)
                let newKey = Self.address(row: destination, column: column)
                if let value = values[oldKey] { nextValues[newKey] = value }
                if let style = styles[oldKey] { nextStyles[newKey] = style }
                if let note = notes[oldKey] { nextNotes[newKey] = note }
            }
        }
        values = nextValues
        styles = nextStyles
        notes = nextNotes
        if !extras.isEmpty { extras.shift(rowsOnAxis: true, startingAt: start, by: delta) }
    }

    func shiftColumns(startingAt start: Int, by delta: Int) {
        guard delta != 0 else { return }
        columnWidths = Self.shiftedSizes(columnWidths, startingAt: start, by: delta)
        var nextValues: [String: String] = [:]
        var nextStyles: [String: SpreadsheetCellStyle] = [:]
        var nextNotes: [String: String] = [:]
        for column in 0..<columnCount {
            let destination = column >= start ? column + delta : column
            guard destination >= 0 else { continue }
            for row in 0..<rowCount {
                let oldKey = Self.address(row: row, column: column)
                let newKey = Self.address(row: row, column: destination)
                if let value = values[oldKey] { nextValues[newKey] = value }
                if let style = styles[oldKey] { nextStyles[newKey] = style }
                if let note = notes[oldKey] { nextNotes[newKey] = note }
            }
        }
        values = nextValues
        styles = nextStyles
        notes = nextNotes
        if !extras.isEmpty { extras.shift(rowsOnAxis: false, startingAt: start, by: delta) }
    }

    func clearRow(_ row: Int) {
        extras.hiddenRows.removeAll { $0 == row }
        for column in 0..<columnCount {
            let key = Self.address(row: row, column: column)
            values.removeValue(forKey: key)
            styles.removeValue(forKey: key)
            notes.removeValue(forKey: key)
            extras.hyperlinks.removeValue(forKey: key)
        }
    }

    func clearColumn(_ column: Int) {
        extras.hiddenColumns.removeAll { $0 == column }
        extras.filter?.hidden.removeValue(forKey: String(column))
        for row in 0..<rowCount {
            let key = Self.address(row: row, column: column)
            values.removeValue(forKey: key)
            styles.removeValue(forKey: key)
            notes.removeValue(forKey: key)
            extras.hyperlinks.removeValue(forKey: key)
        }
    }

    private func formatted(_ text: String, style: SpreadsheetCellStyle) -> String {
        guard style.numberFormat != "general", let number = Double(text) else { return text }
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = style.decimals
        formatter.maximumFractionDigits = style.decimals
        switch style.numberFormat {
        case "currency":
            formatter.numberStyle = .currency
        case "percent":
            formatter.numberStyle = .percent
        default:
            formatter.numberStyle = .decimal
        }
        return formatter.string(from: NSNumber(value: number)) ?? text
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

    func setStatus(_ message: String?, error: Bool) {
        status = message
        statusIsError = error
    }

    private func sheetNoteSidecar() -> [String: [String: String]] {
        commitFormula()
        storedSheets[selectedSheetID] = captureCurrentSheet()
        var packed: [String: [String: String]] = [:]
        var saved: [String: String] = [:]
        for tab in sheetTabs {
            packed[tab.name] = storedSheets[tab.id]?.notes ?? [:]
            if let extras = storedSheets[tab.id]?.extras, !extras.isEmpty,
               let data = try? JSONEncoder().encode(extras), let json = String(data: data, encoding: .utf8) {
                saved[tab.name] = json
            }
        }
        if !saved.isEmpty { packed[Self.extrasSidecarKey] = saved }
        return packed
    }

    private func applySheetNoteSidecar(_ packed: [String: [String: String]]?) {
        guard let packed, !packed.isEmpty else { return }
        storedSheets[selectedSheetID] = captureCurrentSheet()
        for tab in sheetTabs {
            guard var stored = storedSheets[tab.id], let sheetNotes = packed[tab.name] else { continue }
            stored.notes = sheetNotes
            storedSheets[tab.id] = stored
        }
        for (name, json) in packed[Self.extrasSidecarKey] ?? [:] {
            guard let tab = sheetTabs.first(where: { $0.name == name }),
                  let decoded = try? JSONDecoder().decode(SheetExtras.self, from: Data(json.utf8)) else { continue }
            storedSheets[tab.id]?.extras = decoded
        }
        if let current = storedSheets[selectedSheetID] {
            notes = current.notes
            extras = current.extras
        }
    }

    /// Hyperlinks, charts, and page setup share the notes file beside CSV and Excel saves.
    private static let extrasSidecarKey = "__dagodesk.sheetExtras__"


    private func nextSheetName() -> String {
        var number = sheetTabs.count + 1
        var name = "Sheet\(number)"
        let used = Set(sheetTabs.map { $0.name.lowercased() })
        while used.contains(name.lowercased()) {
            number += 1
            name = "Sheet\(number)"
        }
        return name
    }

    private func resetSheets() {
        let id = UUID()
        sheetTabs = [SpreadsheetSheetTab(id: id, name: "Sheet1")]
        selectedSheetID = id
        storedSheets = [:]
        undoStack = []
        redoStack = []
    }

    private func captureCurrentSheet() -> StoredSpreadsheetSheet {
        StoredSpreadsheetSheet(
            values: values,
            styles: styles,
            rowCount: rowCount,
            columnCount: columnCount,
            columnWidths: columnWidths,
            rowHeights: rowHeights,
            selectedRow: selectedRow,
            selectedColumn: selectedColumn,
            selectionEndRow: selectionEndRow,
            selectionEndColumn: selectionEndColumn,
            selectionKind: selectionKind,
            formulaText: formulaText,
            images: placedImages,
            selectedImageID: selectedImageID,
            undoStack: undoStack,
            redoStack: redoStack,
            notes: notes,
            extras: extras
        )
    }

    private func apply(_ stored: StoredSpreadsheetSheet) {
        values = stored.values
        styles = stored.styles
        rowCount = max(stored.rowCount, 1)
        columnCount = max(stored.columnCount, 1)
        columnWidths = stored.columnWidths
        rowHeights = stored.rowHeights
        selectedRow = min(stored.selectedRow, rowCount - 1)
        selectedColumn = min(stored.selectedColumn, columnCount - 1)
        selectionEndRow = min(stored.selectionEndRow, rowCount - 1)
        selectionEndColumn = min(stored.selectionEndColumn, columnCount - 1)
        selectionKind = stored.selectionKind
        formulaText = values[selectedAddress] ?? ""
        editedFormulaAddress = nil
        placedImages = stored.images
        selectedImageID = stored.selectedImageID
        undoStack = stored.undoStack
        redoStack = stored.redoStack
        notes = stored.notes
        extras = stored.extras
        selectedChartID = nil
        formatPainterActive = false
    }

    private func savedPages() -> [SavedSheetPage] {
        commitFormula()
        storedSheets[selectedSheetID] = captureCurrentSheet()
        return sheetTabs.compactMap { tab in
            guard let stored = storedSheets[tab.id] else { return nil }
            return SavedSheetPage(
                name: tab.name,
                rowCount: stored.rowCount,
                columnCount: stored.columnCount,
                values: stored.values,
                styles: stored.styles,
                columnWidths: Dictionary(uniqueKeysWithValues: stored.columnWidths.map { (String($0.key), Double($0.value)) }),
                rowHeights: Dictionary(uniqueKeysWithValues: stored.rowHeights.map { (String($0.key), Double($0.value)) }),
                images: stored.images,
                notes: stored.notes,
                extras: stored.extras.isEmpty ? nil : stored.extras
            )
        }
    }

    private func installSavedPages(_ pages: [SavedSheetPage], active: Int) {
        var tabs: [SpreadsheetSheetTab] = []
        var stored: [UUID: StoredSpreadsheetSheet] = [:]
        for page in pages {
            let id = UUID()
            let name = page.name.trimmingCharacters(in: .whitespacesAndNewlines)
            tabs.append(SpreadsheetSheetTab(id: id, name: name.isEmpty ? "Sheet\(tabs.count + 1)" : name))
            stored[id] = StoredSpreadsheetSheet(
                values: page.values,
                styles: page.styles,
                rowCount: max(page.rowCount, 1),
                columnCount: max(page.columnCount, 1),
                columnWidths: Self.sizeMap(page.columnWidths),
                rowHeights: Self.sizeMap(page.rowHeights),
                selectedRow: 0,
                selectedColumn: 0,
                selectionEndRow: 0,
                selectionEndColumn: 0,
                selectionKind: .cell,
                formulaText: page.values[Self.address(row: 0, column: 0)] ?? "",
                images: page.images ?? [],
                selectedImageID: nil,
                undoStack: [],
                redoStack: [],
                notes: page.notes ?? [:],
                extras: page.extras ?? SheetExtras()
            )
        }
        sheetTabs = tabs
        storedSheets = stored
        let index = min(max(active, 0), tabs.count - 1)
        selectedSheetID = tabs[index].id
        apply(stored[tabs[index].id] ?? StoredSpreadsheetSheet.blank())
    }

    private func installLoadedSheets(_ sheets: [(name: String, rows: [[String]])]) {
        var pages: [SavedSheetPage] = []
        for sheet in sheets {
            loadRows(sheet.rows)
            pages.append(SavedSheetPage(
                name: sheet.name,
                rowCount: rowCount,
                columnCount: columnCount,
                values: values,
                styles: [:],
                columnWidths: nil,
                rowHeights: nil,
                images: nil,
                notes: nil
            ))
        }
        installSavedPages(pages, active: 0)
        placedImages = []
    }

    private static func xlsxSheetName(_ raw: String, used: inout Set<String>) -> String {
        let invalid = CharacterSet(charactersIn: ":\\/?*[]")
        var name = raw.components(separatedBy: invalid).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "Sheet" }
        if name.count > 31 { name = String(name.prefix(31)) }
        var candidate = name
        var suffix = 2
        while used.contains(candidate.lowercased()) {
            let tail = " \(suffix)"
            candidate = String(name.prefix(max(1, 31 - tail.count))) + tail
            suffix += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }

    private static func sizeMap(_ saved: [String: Double]?) -> [Int: CGFloat] {
        guard let saved else { return [:] }
        var result: [Int: CGFloat] = [:]
        for (key, value) in saved {
            if let index = Int(key) {
                result[index] = CGFloat(value)
            }
        }
        return result
    }

    private static func shiftedSizes(_ sizes: [Int: CGFloat], startingAt start: Int, by delta: Int) -> [Int: CGFloat] {
        var next: [Int: CGFloat] = [:]
        for (index, size) in sizes {
            let destination = index >= start ? index + delta : index
            if destination >= 0 {
                next[destination] = size
            }
        }
        return next
    }
}

enum SheetSelection: String {
    case cell
    case row
    case column
    case range
}

struct FormulaChoice: Hashable {
    var title: String
    var name: String
}

struct FormulaHighlight {
    var range: NSRange
    var colorIndex: Int
}

struct FormulaReference {
    var range: NSRange
    var start: (row: Int, column: Int)
    var end: (row: Int, column: Int)

    func contains(row: Int, column: Int) -> Bool {
        row >= min(start.row, end.row) && row <= max(start.row, end.row)
            && column >= min(start.column, end.column) && column <= max(start.column, end.column)
    }
}

/// Scrolls the grid so a newly added row or column stays in view.
private struct SheetGridGrowthScroller: NSViewRepresentable {
    var token: Int
    var row: Int
    var column: Int
    var rowHeights: [CGFloat]
    var columnWidths: [CGFloat]
    var left: CGFloat = 42
    var top: CGFloat = 24

    func makeNSView(context: Context) -> SheetGridGrowthScrollView {
        let view = SheetGridGrowthScrollView()
        view.isFlipped = true
        view.handledToken = token
        return view
    }

    func updateNSView(_ nsView: SheetGridGrowthScrollView, context: Context) {
        nsView.left = left
        nsView.top = top
        nsView.scrollToken = token
        nsView.row = row
        nsView.column = column
        nsView.rowHeights = rowHeights
        nsView.columnWidths = columnWidths
        nsView.scrollIntoViewIfNeeded()
    }
}

private final class SheetGridGrowthScrollView: NSView {
    override var isFlipped: Bool {
        get { true }
        set { }
    }

    var scrollToken = 0
    var row = 0
    var column = 0
    var rowHeights: [CGFloat] = []
    var columnWidths: [CGFloat] = []
    var handledToken = 0
    var left: CGFloat = 42
    var top: CGFloat = 24

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        scrollIntoViewIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scrollIntoViewIfNeeded()
    }

    func scrollIntoViewIfNeeded() {
        guard scrollToken > handledToken else { return }
        guard window != nil, enclosingScrollView?.documentView != nil else { return }
        guard row < rowHeights.count, column < columnWidths.count else { return }
        handledToken = scrollToken
        scrollCellIntoView()
        // The scroll view can learn the taller or wider grid after this pass.
        DispatchQueue.main.async { [weak self] in
            self?.scrollCellIntoView()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.scrollCellIntoView()
        }
    }

    private func scrollCellIntoView() {
        guard row < rowHeights.count, column < columnWidths.count else { return }
        guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return }
        var x: CGFloat = left
        for index in 0..<column {
            x += columnWidths[index]
        }
        var y: CGFloat = top
        for index in 0..<row {
            y += rowHeights[index]
        }
        let cell = CGRect(x: x, y: y, width: columnWidths[column], height: rowHeights[row]).insetBy(dx: -18, dy: -18)
        document.scrollToVisible(convert(cell, to: document))
    }
}

/// Reports the spreadsheet grid frame in window coordinates so a click can hand the keyboard to the grid.
private struct SheetGridFrameReader: NSViewRepresentable {
    func makeNSView(context: Context) -> SheetGridFrameView {
        SheetGridFrameView()
    }

    func updateNSView(_ nsView: SheetGridFrameView, context: Context) {
        nsView.reportFrame()
    }
}

private final class SheetGridFrameView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        reportFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportFrame()
    }

    func reportFrame() {
        guard window != nil else { return }
        SpreadsheetRowDeleteMonitor.gridFrameInWindow = convert(bounds, to: nil)
        SpreadsheetRowDeleteMonitor.hostWindow = window
    }
}

/// Formula field. It takes the keyboard only after a click or an explicit focus request,
/// so arrow keys can move the selected cell.
private final class FormulaEditorTextView: NSTextView {
    override var acceptsFirstResponder: Bool {
        SpreadsheetRowDeleteMonitor.formulaBarWantsFocus
    }

    override func mouseDown(with event: NSEvent) {
        SpreadsheetRowDeleteMonitor.focusFormulaBar()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = true
            SpreadsheetRowDeleteMonitor.gridOwnsKeyboard = false
        }
        return accepted
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        SpreadsheetRowDeleteMonitor.formulaTextView = self
        reportFormulaBarFrame()
    }

    override func layout() {
        super.layout()
        if let scroll = enclosingScrollView {
            FormulaTextView.fitFormulaTextView(self, in: scroll)
        }
        reportFormulaBarFrame()
    }

    private func reportFormulaBarFrame() {
        guard let scroll = enclosingScrollView, scroll.window != nil else { return }
        SpreadsheetRowDeleteMonitor.formulaBarFrameInWindow = scroll.convert(scroll.bounds, to: nil)
    }
}

/// Formula bar field that colors each cell reference to match the outlined cells.
private struct FormulaTextView: NSViewRepresentable {
    @Binding var text: String
    var highlights: [FormulaHighlight]
    var focusToken: Int
    var isActive: Bool
    var onSubmit: () -> Void
    var onFocus: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.appearance = NSAppearance(named: .aqua)
        let textView = FormulaEditorTextView()
        textView.allowsUndo = true
        textView.isRichText = true
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.appearance = NSAppearance(named: .aqua)
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = .black
        textView.insertionPointColor = .black
        textView.typingAttributes[.foregroundColor] = NSColor.black
        textView.typingAttributes[.font] = NSFont.systemFont(ofSize: 13)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = false
        textView.minSize = NSSize(width: 0, height: 24)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 24)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 24)
        textView.textContainerInset = NSSize(width: 4, height: 3)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.frame = NSRect(x: 0, y: 0, width: 80, height: 24)
        scroll.documentView = textView
        scroll.isHidden = !isActive
        textView.delegate = context.coordinator
        SpreadsheetRowDeleteMonitor.formulaTextView = textView
        Self.fitFormulaTextView(textView, in: scroll)
        return scroll
    }

    /// The formula text view starts with no height, so it has to be sized to the bar.
    static func fitFormulaTextView(_ textView: NSTextView, in scroll: NSScrollView) {
        let width = max(scroll.contentSize.width, scroll.bounds.width, 80)
        if abs(textView.frame.width - width) > 0.5 || abs(textView.frame.height - 24) > 0.5 {
            textView.frame = NSRect(x: 0, y: 0, width: width, height: 24)
        }
        textView.minSize = NSSize(width: width, height: 24)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        TextViewUndoCleanup.clear(textView, manager: coordinator.undoManager)
        textView.delegate = nil
        if SpreadsheetRowDeleteMonitor.formulaTextView === textView {
            SpreadsheetRowDeleteMonitor.formulaTextView = nil
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if scroll.window != nil {
            SpreadsheetRowDeleteMonitor.formulaBarFrameInWindow = scroll.convert(scroll.bounds, to: nil)
        }
        guard let textView = scroll.documentView as? NSTextView else { return }
        SpreadsheetRowDeleteMonitor.formulaTextView = textView as? FormulaEditorTextView
        Self.fitFormulaTextView(textView, in: scroll)
        scroll.isHidden = !isActive
        textView.isHidden = !isActive
        if !isActive, textView.window?.firstResponder === textView {
            textView.window?.makeFirstResponder(nil)
        }
        scroll.appearance = NSAppearance(named: .aqua)
        textView.appearance = NSAppearance(named: .aqua)
        textView.backgroundColor = .white
        textView.textColor = .black
        textView.insertionPointColor = .black
        textView.typingAttributes[.foregroundColor] = NSColor.black
        textView.typingAttributes[.font] = NSFont.systemFont(ofSize: 13)
        let highlightSignature = highlights.map { "\($0.range.location):\($0.range.length):\($0.colorIndex)" }.joined(separator: ",")
        let signature = text + highlightSignature
        if context.coordinator.lastSignature != signature || textView.string != text {
            context.coordinator.lastSignature = signature
            let selected = textView.selectedRange()
            let typingHere = textView.window?.firstResponder === textView && textView.string == text
            if !typingHere {
                let attributed = NSMutableAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.black
                ])
                textView.textStorage?.setAttributedString(attributed)
                context.coordinator.undoManager.removeAllActions()
                let limit = (text as NSString).length
                let location = min(selected.location, limit)
                let length = min(selected.length, limit - location)
                textView.setSelectedRange(NSRange(location: location, length: length))
            }
            Self.paintFormulaText(textView, highlights: highlights)
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            SpreadsheetRowDeleteMonitor.focusFormulaBar()
        }
    }

    /// Keeps formula bar text black, and colors each cell reference.
    static func paintFormulaText(_ textView: NSTextView, highlights: [FormulaHighlight]) {
        guard let storage = textView.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: NSColor.black, range: full)
        storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 13), range: full)
        for highlight in highlights where NSMaxRange(highlight.range) <= storage.length {
            storage.addAttribute(
                .foregroundColor,
                value: NSColor(SpreadsheetSession.formulaColor(highlight.colorIndex)),
                range: highlight.range
            )
        }
        storage.endEditing()
        textView.textColor = .black
        textView.insertionPointColor = .black
        textView.typingAttributes[.foregroundColor] = NSColor.black
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FormulaTextView
        var lastFocusToken = 0
        var lastSignature = ""
        var updating = false
        let undoManager = UndoManager()

        init(_ parent: FormulaTextView) {
            self.parent = parent
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidBeginEditing(_ notification: Notification) {
            SpreadsheetRowDeleteMonitor.formulaBarWantsFocus = true
            parent.onFocus()
        }

        func textDidChange(_ notification: Notification) {
            guard !updating, parent.isActive, let textView = notification.object as? NSTextView else { return }
            guard textView.window != nil, textView.string != parent.text else { return }
            textView.textColor = .black
            textView.typingAttributes[.foregroundColor] = NSColor.black
            FormulaTextView.paintFormulaText(textView, highlights: parent.highlights)
            parent.text = textView.string
            parent.onFocus()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

private struct SheetSnapshot {
    var values: [String: String]
    var styles: [String: SpreadsheetCellStyle]
    var rowCount: Int
    var columnCount: Int
    var selectedRow: Int
    var selectedColumn: Int
    var selectionEndRow: Int
    var selectionEndColumn: Int
    var selectionKind: SheetSelection
    var columnWidths: [Int: CGFloat]
    var rowHeights: [Int: CGFloat]
    var notes: [String: String]
    var extras = SheetExtras()
}

struct SpreadsheetSheetTab: Identifiable, Equatable {
    var id: UUID
    var name: String
}

private struct StoredSpreadsheetSheet {
    var values: [String: String]
    var styles: [String: SpreadsheetCellStyle]
    var rowCount: Int
    var columnCount: Int
    var columnWidths: [Int: CGFloat]
    var rowHeights: [Int: CGFloat]
    var selectedRow: Int
    var selectedColumn: Int
    var selectionEndRow: Int
    var selectionEndColumn: Int
    var selectionKind: SheetSelection
    var formulaText: String
    var images: [PlacedImageItem]
    var selectedImageID: UUID?
    var undoStack: [SheetSnapshot]
    var redoStack: [SheetSnapshot]
    var notes: [String: String]
    var extras = SheetExtras()

    static func blank() -> StoredSpreadsheetSheet {
        StoredSpreadsheetSheet(
            values: [:],
            styles: [:],
            rowCount: 40,
            columnCount: 12,
            columnWidths: [:],
            rowHeights: [:],
            selectedRow: 0,
            selectedColumn: 0,
            selectionEndRow: 0,
            selectionEndColumn: 0,
            selectionKind: .cell,
            formulaText: "",
            images: [],
            selectedImageID: nil,
            undoStack: [],
            redoStack: [],
            notes: [:]
        )
    }
}

private struct SavedSheetPage: Codable {
    var name: String
    var rowCount: Int
    var columnCount: Int
    var values: [String: String]
    var styles: [String: SpreadsheetCellStyle]
    var columnWidths: [String: Double]?
    var rowHeights: [String: Double]?
    var images: [PlacedImageItem]?
    var notes: [String: String]?
    var extras: SheetExtras? = nil
}

private struct SavedSheet: Codable {
    var rowCount: Int?
    var columnCount: Int?
    var values: [String: String]?
    var styles: [String: SpreadsheetCellStyle]?
    var columnWidths: [String: Double]?
    var rowHeights: [String: Double]?
    var images: [PlacedImageItem]?
    var sheets: [SavedSheetPage]?
    var activeSheet: Int?
    var notes: [String: String]?
}

/// Reads the worksheets of an .xlsx file into rows of cell text.
enum OfficeSpreadsheetXLSX {
    struct PackedSheet {
        var name: String
        var rowCount: Int
        var columnCount: Int
        var cells: [String: String]
    }

    static func rows(from data: Data) -> [[String]]? {
        namedSheets(from: data)?.first?.rows
    }

    static func namedSheets(from data: Data) -> [(name: String, rows: [[String]])]? {
        let shared = zipEntry(named: "xl/sharedStrings.xml", in: data).map(sharedStrings(from:)) ?? []
        let listed = workbookSheets(in: data)
        if !listed.isEmpty {
            var sheets: [(name: String, rows: [[String]])] = []
            for sheet in listed {
                guard let xml = zipEntry(named: sheet.path, in: data) else { continue }
                sheets.append((sheet.name, sheetRows(from: xml, shared: shared) ?? []))
            }
            if !sheets.isEmpty { return sheets }
        }
        guard let sheetXML = firstSheet(in: data) else { return nil }
        return [("Sheet1", sheetRows(from: sheetXML, shared: shared) ?? [])]
    }

    static func packageFile(named name: String, in data: Data) -> Data? {
        zipEntry(named: name, in: data)
    }

    static func packageEntries(in data: Data) -> [(name: String, data: Data)] {
        zipEntries(in: data.startIndex == 0 ? data : Data(Array(data)))
    }

    static func package(_ files: [(String, Data)]) -> Data? {
        zipStore(files)
    }

    enum SavedCell {
        case text(String)
        case number(String)
        case formula(String, cached: String)
    }

    /// Writes an Excel workbook. The zip entries are stored, which Excel and Numbers open.
    static func package(sheets: [PackedSheet], cell: (PackedSheet, Int, Int) -> SavedCell) -> Data? {
        guard !sheets.isEmpty else { return nil }
        var files: [(String, Data)] = [
            ("_rels/.rels", Data(rootRelsXML.utf8)),
        ]
        var overrides = """
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        """
        var workbookSheets = ""
        var workbookRels = ""
        for (index, sheet) in sheets.enumerated() {
            let number = index + 1
            let path = "xl/worksheets/sheet\(number).xml"
            overrides += "<Override PartName=\"/\(path)\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\n"
            workbookSheets += "<sheet name=\"\(escapeXML(sheet.name))\" sheetId=\"\(number)\" r:id=\"rId\(number)\"/>"
            workbookRels += "<Relationship Id=\"rId\(number)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>\n"
            let xml = sheetXML(rowCount: sheet.rowCount, columnCount: sheet.columnCount) { row, column in
                cell(sheet, row, column)
            }
            files.append((path, Data(xml.utf8)))
        }
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        \(overrides)</Types>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets>\(workbookSheets)</sheets>
        </workbook>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(workbookRels)</Relationships>
        """
        files.insert(("[Content_Types].xml", Data(contentTypes.utf8)), at: 0)
        files.append(("xl/workbook.xml", Data(workbook.utf8)))
        files.append(("xl/_rels/workbook.xml.rels", Data(rels.utf8)))
        return zipStore(files)
    }

    private static let rootRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static func workbookSheets(in data: Data) -> [(name: String, path: String)] {
        guard let workbookData = zipEntry(named: "xl/workbook.xml", in: data),
              let workbook = String(data: workbookData, encoding: .utf8),
              let relsData = zipEntry(named: "xl/_rels/workbook.xml.rels", in: data),
              let rels = String(data: relsData, encoding: .utf8) else { return [] }
        var targets: [String: String] = [:]
        var relSearch = rels.startIndex
        while let start = rels.range(of: "<Relationship ", range: relSearch..<rels.endIndex) {
            let tail = rels[start.lowerBound...]
            guard let end = tail.range(of: ">") else { break }
            let block = String(rels[start.lowerBound..<end.upperBound])
            if let id = attribute("Id", in: block), let target = attribute("Target", in: block) {
                let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target.replacingOccurrences(of: "../", with: "")
                targets[id] = path
            }
            relSearch = end.upperBound
        }
        var sheets: [(name: String, path: String)] = []
        var search = workbook.startIndex
        while let start = workbook.range(of: "<sheet ", range: search..<workbook.endIndex) {
            let tail = workbook[start.lowerBound...]
            guard let end = tail.range(of: ">") else { break }
            let block = String(workbook[start.lowerBound..<end.upperBound])
            let name = decode(attribute("name", in: block) ?? "Sheet\(sheets.count + 1)")
            if let id = attribute("r:id", in: block), let path = targets[id] {
                sheets.append((name, path))
            }
            search = end.upperBound
        }
        return sheets
    }

    private static func sheetXML(rowCount: Int, columnCount: Int, cell: (Int, Int) -> SavedCell) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>
        """
        for row in 0..<max(rowCount, 1) {
            xml += "<row r=\"\(row + 1)\">"
            for column in 0..<max(columnCount, 1) {
                let address = columnName(column + 1) + String(row + 1)
                switch cell(row, column) {
                case .text(let text):
                    guard !text.isEmpty else { continue }
                    xml += "<c r=\"\(address)\" t=\"inlineStr\"><is><t>\(escapeXML(text))</t></is></c>"
                case .number(let raw):
                    xml += "<c r=\"\(address)\"><v>\(escapeXML(raw))</v></c>"
                case .formula(let formula, let cached):
                    let body = "<f>\(escapeXML(formula))</f>"
                    if Double(cached) != nil {
                        xml += "<c r=\"\(address)\">\(body)<v>\(escapeXML(cached))</v></c>"
                    } else if cached.isEmpty {
                        xml += "<c r=\"\(address)\">\(body)</c>"
                    } else {
                        xml += "<c r=\"\(address)\" t=\"str\">\(body)<v>\(escapeXML(cached))</v></c>"
                    }
                }
            }
            xml += "</row>"
        }
        xml += "</sheetData></worksheet>"
        return xml
    }

    private static func escapeXML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func zipStore(_ files: [(String, Data)]) -> Data? {
        var output = Data()
        var central = Data()
        let dosTime: UInt16 = 0
        let dosDate: UInt16 = UInt16((2026 - 1980) << 9 | (12 << 5) | 25)
        for (name, payload) in files {
            let nameData = Data(name.utf8)
            guard nameData.count <= Int(UInt16.max), payload.count <= Int(UInt32.max) else { return nil }
            let offset = UInt32(output.count)
            let crc = crc32(payload)
            let size = UInt32(payload.count)
            appendUInt32(&output, 0x04034b50)
            appendUInt16(&output, 20)
            appendUInt16(&output, 0)
            appendUInt16(&output, 0)
            appendUInt16(&output, dosTime)
            appendUInt16(&output, dosDate)
            appendUInt32(&output, crc)
            appendUInt32(&output, size)
            appendUInt32(&output, size)
            appendUInt16(&output, UInt16(nameData.count))
            appendUInt16(&output, 0)
            output.append(nameData)
            output.append(payload)

            appendUInt32(&central, 0x02014b50)
            appendUInt16(&central, 20)
            appendUInt16(&central, 20)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, dosTime)
            appendUInt16(&central, dosDate)
            appendUInt32(&central, crc)
            appendUInt32(&central, size)
            appendUInt32(&central, size)
            appendUInt16(&central, UInt16(nameData.count))
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt32(&central, 0)
            appendUInt32(&central, offset)
            central.append(nameData)
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        appendUInt32(&output, 0x06054b50)
        appendUInt16(&output, 0)
        appendUInt16(&output, 0)
        appendUInt16(&output, UInt16(files.count))
        appendUInt16(&output, UInt16(files.count))
        appendUInt32(&output, UInt32(central.count))
        appendUInt32(&output, centralOffset)
        appendUInt16(&output, 0)
        return output
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask = UInt32(0) &- (crc & 1)
                crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8(value >> 8))
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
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
            if let tagEnd = tail.firstIndex(of: ">"), tagEnd > start.lowerBound, xml[xml.index(before: tagEnd)] == "/" {
                search = xml.index(after: tagEnd)
                continue
            }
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
        if let formula = storedFormula(in: block) {
            return formula
        }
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

    /// Keeps an Excel formula, including a leading equals sign, instead of the cached result.
    static func storedFormula(in block: String) -> String? {
        guard let raw = element("f", in: block) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasPrefix("=") ? trimmed : "=" + trimmed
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

/// Reads the sheets of an OpenDocument spreadsheet.
enum OfficeSpreadsheetODS {
    static func rows(fromPackage data: Data) -> [[String]]? {
        namedSheets(fromPackage: data)?.first?.rows
    }

    static func namedSheets(fromPackage data: Data) -> [(name: String, rows: [[String]])]? {
        guard let xmlData = OfficeSpreadsheetXLSX.packageFile(named: "content.xml", in: data) else { return nil }
        if let sheets = SheetODSReader.sheets(from: xmlData) { return sheets }
        guard let xml = String(data: xmlData, encoding: .utf8) else { return nil }
        return namedSheets(fromXML: xml)
    }

    static func rows(fromXML xml: String) -> [[String]]? {
        namedSheets(fromXML: xml)?.first?.rows
    }

    static func namedSheets(fromXML xml: String) -> [(name: String, rows: [[String]])]? {
        var sheets: [(name: String, rows: [[String]])] = []
        var search = xml.startIndex
        while let tableStart = nextTable(in: xml, from: search) {
            let tableEnd = xml.range(of: "</table:table>", range: tableStart.upperBound..<xml.endIndex)?.lowerBound ?? xml.endIndex
            let table = String(xml[tableStart.lowerBound..<tableEnd])
            let name = attribute("table:name", in: table) ?? "Sheet\(sheets.count + 1)"
            sheets.append((decode(name), rows(inTable: table)))
            search = xml.range(of: "</table:table>", range: tableStart.upperBound..<xml.endIndex)?.upperBound ?? xml.endIndex
            if sheets.count >= 64 { break }
        }
        return sheets.isEmpty ? nil : sheets
    }

    private static func nextTable(in xml: String, from search: String.Index) -> Range<String.Index>? {
        var cursor = search
        while let found = xml.range(of: "<table:table", range: cursor..<xml.endIndex) {
            let next = found.upperBound
            if next == xml.endIndex || xml[next] == " " || xml[next] == ">" || xml[next] == "/" {
                return found
            }
            cursor = next
        }
        return nil
    }

    private static func rows(inTable table: String) -> [[String]] {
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
            let text = formulaText(in: cellXML) ?? paragraphText(in: cellXML)
            let repeated = min(repeatCount(named: "table:number-columns-repeated", in: cellXML), text.isEmpty ? 1 : 26)
            for _ in 0..<max(repeated, 1) {
                cells.append(text)
                if cells.count >= 26 { return cells }
            }
            search = close.upperBound
        }
        return cells
    }

    /// Turns an OpenDocument formula into the form DagoDigits evaluates.
    static func formulaText(in xml: String) -> String? {
        guard let raw = attribute("table:formula", in: xml) else { return nil }
        return normalizedODSFormula(decode(raw))
    }

    static func normalizedODSFormula(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let marker = text.range(of: ":=") {
            text = String(text[marker.upperBound...])
        } else if text.hasPrefix("=") {
            text = String(text.dropFirst())
        }
        text = rewriteODSReferences(text).replacingOccurrences(of: ";", with: ",")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasPrefix("=") ? trimmed : "=" + trimmed
    }

    /// OpenDocument writes `[.A1]` and `[.A1:.C3]`. DagoDigits evaluates `A1` and `A1:C3`.
    private static func rewriteODSReferences(_ formula: String) -> String {
        let pattern = #"\[\s*(?:\$?[^.\]]+)?\.\s*\$?([A-Za-z]{1,3})\$?([0-9]+)\s*(?::\s*(?:\$?[^.\]]+)?\.\s*\$?([A-Za-z]{1,3})\$?([0-9]+))?\s*\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return formula }
        let ns = formula as NSString
        var out = ""
        var cursor = 0
        for match in regex.matches(in: formula, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let start = ns.substring(with: match.range(at: 1)).uppercased() + ns.substring(with: match.range(at: 2))
            if match.range(at: 3).location != NSNotFound {
                let end = ns.substring(with: match.range(at: 3)).uppercased() + ns.substring(with: match.range(at: 4))
                out += start + ":" + end
            } else {
                out += start
            }
            cursor = NSMaxRange(match.range)
        }
        out += ns.substring(from: cursor)
        return out.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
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
            while let cellStart = rowXML.range(of: "<Cell", range: cellSearch..<rowXML.endIndex) ?? rowXML.range(of: "<ss:Cell", range: cellSearch..<rowXML.endIndex) {
                let cellTail = rowXML[cellStart.lowerBound...]
                let cellEnd = cellTail.range(of: "</Cell>")?.upperBound
                    ?? cellTail.range(of: "</ss:Cell>")?.upperBound
                    ?? cellTail.range(of: "/>")?.upperBound
                    ?? rowXML.endIndex
                let cellXML = String(rowXML[cellStart.lowerBound..<cellEnd])
                if let formula = spreadsheetMLFormula(in: cellXML) {
                    cells.append(formula)
                } else if let dataStart = cellXML.range(of: "<Data") ?? cellXML.range(of: "<ss:Data"),
                          let openEnd = cellXML.range(of: ">", range: dataStart.upperBound..<cellXML.endIndex),
                          let dataEnd = cellXML.range(of: "</Data>", range: openEnd.upperBound..<cellXML.endIndex)
                            ?? cellXML.range(of: "</ss:Data>", range: openEnd.upperBound..<cellXML.endIndex) {
                    cells.append(String(cellXML[openEnd.upperBound..<dataEnd.lowerBound]))
                } else {
                    cells.append("")
                }
                cellSearch = cellEnd
            }
            rows.append(cells)
            search = rowEnd
        }
        return rows
    }

    private static func spreadsheetMLFormula(in xml: String) -> String? {
        let raw = spreadsheetMLAttribute("ss:Formula", in: xml) ?? spreadsheetMLAttribute("Formula", in: xml)
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasPrefix("=") ? trimmed : "=" + trimmed
    }

    private static func spreadsheetMLAttribute(_ name: String, in xml: String) -> String? {
        let key = name + "=\""
        guard let start = xml.range(of: key) else { return nil }
        let rest = xml[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func grid(cells: [String: String], maxRow: Int, maxColumn: Int) -> [[String]] {
        guard maxRow > 0, maxColumn > 0 else { return [] }
        return (1...maxRow).map { row in
            (1...maxColumn).map { column in cells["\(row),\(column)"] ?? "" }
        }
    }
}

/// Delete or Forward Delete removes selected rows, or clears selected cells.
/// Typing in a cell keeps the key so the cell text can be edited.
@MainActor
private enum SpreadsheetRowDeleteMonitor {
    static var isActive = false

    /// Keeps the caret after the cell text instead of selecting all of it.
    static func placeCaretAtEnd() {
        for delay in [0.03, 0.1] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard isEditingCell, let editor = hostWindow?.firstResponder as? NSTextView,
                      !(editor is FormulaEditorTextView), editor.isFieldEditor else { return }
                let length = (editor.string as NSString).length
                if length > 0, editor.selectedRange() == NSRange(location: 0, length: length) {
                    editor.setSelectedRange(NSRange(location: length, length: 0))
                }
            }
        }
    }

    static var noteComposerOpen = false
    static var clickFlags: NSEvent.ModifierFlags = []
    static weak var hostWindow: NSWindow?
    static var isEditingCell = false
    /// The formula bar accepts the keyboard only while this is true.
    static var formulaBarWantsFocus = false
    /// True while the grid should receive arrows and typing, even if a search field took focus again.
    static var gridOwnsKeyboard = false
    static var gridFrameInWindow = CGRect.null
    static var formulaBarFrameInWindow = CGRect.null
    static weak var formulaTextView: FormulaEditorTextView?
    private static var monitor: Any?
    private static var mouseMonitor: Any?

    static func focusFormulaBar() {
        formulaBarWantsFocus = true
        gridOwnsKeyboard = false
        guard let textView = formulaTextView, let window = textView.window else { return }
        if window.firstResponder !== textView {
            window.makeFirstResponder(textView)
        }
    }

    static func install() {
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                guard NSApp.modalWindow == nil, spreadsheetIsShowing(), belongsToSheetWindow(event) else { return event }
                let point = event.locationInWindow
                clickFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if !formulaBarFrameInWindow.isNull, formulaBarFrameInWindow.contains(point) {
                    OfficeDocumentStore.shared.activeSheet.finishBandEdit()
                    focusFormulaBar()
                } else if !gridFrameInWindow.isNull, gridFrameInWindow.contains(point) {
                    OfficeDocumentStore.shared.activeSheet.finishBandEdit()
                    gridOwnsKeyboard = true
                    formulaBarWantsFocus = false
                } else {
                    gridOwnsKeyboard = false
                }
                return event
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard spreadsheetIsShowing() else { return event }
            guard NSApp.modalWindow == nil, belongsToSheetWindow(event) else { return event }
            let sheet = OfficeDocumentStore.shared.activeSheet
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            if let command = commandShortcut(event, flags: flags) {
                if !event.isARepeat {
                    DispatchQueue.main.async { MainActor.assumeIsolated { run(command, on: sheet) } }
                }
                return nil
            }
            if noteComposerOpen || sheet.editingBand != nil {
                return event
            }
            if event.keyCode == 53, flags.isEmpty, sheet.formatPainterActive {
                sheet.formatPainterActive = false
                sheet.setStatus("Cancelled Clone.", error: false)
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117, flags.isEmpty, !isEditingCell,
               let chart = sheet.selectedChartID, gridOwnsKeyboard || !textInputHasFocus() {
                sheet.deleteChart(chart)
                return nil
            }
            if let move = arrowMove(event.keyCode), flags.subtracting(.shift).isEmpty {
                // Arrow keys move the selected cell. The formula bar, Find field, and search fields
                // keep the key only while the grid does not own the keyboard.
                if formulaBarHasKeyboard() {
                    focusFormulaBar()
                    return event
                }
                if !gridOwnsKeyboard && textInputHasFocus() { return event }
                if !gridOwnsKeyboard && isEditingCell { return event }
                if sheet.selectionKind != .cell {
                    sheet.select(row: sheet.selectedRow, column: sheet.selectedColumn)
                }
                gridOwnsKeyboard = true
                NotificationCenter.default.post(
                    name: .dagoMailMoveSheetSelection,
                    object: nil,
                    userInfo: ["row": move.row, "column": move.column]
                )
                return nil
            }
            if formulaBarHasKeyboard() {
                focusFormulaBar()
                return event
            }
            if flags.contains(.command) {
                if isEditingCell { return event }
                if !gridOwnsKeyboard && textInputHasFocus() { return event }
                let shortcut = flags.subtracting([.command, .shift])
                guard shortcut.isEmpty, let key = event.charactersIgnoringModifiers?.lowercased() else { return event }
                if gridOwnsKeyboard && textInputHasFocus() {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
                switch key {
                case "c":
                    sheet.copySelection()
                    return nil
                case "x":
                    sheet.cutSelection()
                    return nil
                case "v":
                    sheet.pasteSelection()
                    return nil
                case "z":
                    if flags.contains(.shift) { sheet.redo() } else { sheet.undo() }
                    return nil
                case "y":
                    sheet.redo()
                    return nil
                case "a":
                    sheet.selectRange(sheet.usedRange ?? SheetRange(minRow: 0, maxRow: sheet.rowCount - 1, minColumn: 0, maxColumn: sheet.columnCount - 1))
                    return nil
                default:
                    return event
                }
            }
            if event.keyCode == 51 || event.keyCode == 117, !event.isARepeat, flags.isEmpty,
               sheet.selectedImageID != nil, !isEditingCell, !formulaBarHasKeyboard() {
                sheet.deleteSelectedImage()
                return nil
            }
            if !gridOwnsKeyboard && (isEditingCell || textInputHasFocus()) { return event }
            if gridOwnsKeyboard && textInputHasFocus() && !isEditingCell {
                // A search field can take focus again after a cell click. Typing still starts in the cell.
                NSApp.keyWindow?.makeFirstResponder(nil)
            } else if isEditingCell || textInputHasFocus() {
                return event
            }
            if event.keyCode == 51 || event.keyCode == 117, !event.isARepeat, flags.isEmpty {
                if sheet.selectionKind == .row {
                    NotificationCenter.default.post(name: .dagoMailDeleteSheetRow, object: nil)
                    return nil
                }
                if sheet.selectionKind == .cell || sheet.selectionKind == .column || sheet.selectionKind == .range {
                    NotificationCenter.default.post(name: .dagoMailClearSheetCells, object: nil)
                    return nil
                }
            }
            guard sheet.selectionKind == .cell else { return event }
            if event.keyCode == 120, flags.isEmpty {
                NotificationCenter.default.post(name: .dagoMailBeginSheetEdit, object: nil)
                return nil
            }
            if event.keyCode == 48, flags.subtracting(.shift).isEmpty {
                let column = flags.contains(.shift) ? -1 : 1
                NotificationCenter.default.post(
                    name: .dagoMailMoveSheetSelection,
                    object: nil,
                    userInfo: ["row": 0, "column": column]
                )
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76, flags.isEmpty {
                NotificationCenter.default.post(
                    name: .dagoMailMoveSheetSelection,
                    object: nil,
                    userInfo: ["row": 1, "column": 0]
                )
                return nil
            }
            let typingFlags = flags.subtracting([.shift, .option])
            guard typingFlags.isEmpty, !event.isARepeat, let typed = typedText(event) else { return event }
            gridOwnsKeyboard = true
            NotificationCenter.default.post(
                name: .dagoMailBeginSheetEdit,
                object: nil,
                userInfo: ["text": typed]
            )
            return nil
        }
    }

    private static func arrowMove(_ keyCode: UInt16) -> (row: Int, column: Int)? {
        switch keyCode {
        case 123: return (0, -1)
        case 124: return (0, 1)
        case 125: return (1, 0)
        case 126: return (-1, 0)
        default: return nil
        }
    }

    private static func typedText(_ event: NSEvent) -> String? {
        guard let characters = event.characters, let scalar = characters.unicodeScalars.first else { return nil }
        if CharacterSet.controlCharacters.contains(scalar) { return nil }
        if scalar.value >= 0xF700 && scalar.value <= 0xF8FF { return nil }
        return characters
    }

    private static func spreadsheetIsShowing() -> Bool {
        let workspace = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? ""
        let editor = UserDefaults.standard.string(forKey: "dagomail.office.selectedEditor") ?? ""
        return workspace == "Documents" && editor == OfficeEditor.spreadsheet.rawValue
    }

    /// Keys meant for a dialog, a popover, or another window stay with that window.
    private static func belongsToSheetWindow(_ event: NSEvent) -> Bool {
        guard let window = event.window ?? NSApp.keyWindow else { return true }
        if window.sheetParent != nil || window.attachedSheet != nil { return false }
        if let host = hostWindow, window !== host { return false }
        if SheetPopoverGuard.isOpen { return false }
        if let responder = window.firstResponder as? NSView, let owner = responder.window, owner !== window { return false }
        return true
    }

    private static func commandShortcut(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> String? {
        if event.keyCode == 98, flags.isEmpty { return "spelling" }
        guard flags.contains(.command) || flags == .control else { return nil }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (flags, key) {
        case (.command, "n"): return "new"
        case (.command, "o"): return "open"
        case (.command, "s"): return "save"
        case (.command, "p"): return "print"
        case (.command, "f"): return "find"
        case (.command, "k"): return "hyperlink"
        case ([.command, .shift], "o"): return "preview"
        case ([.command, .option], "f"): return "find"
        case ([.command, .option], "c"): return "note"
        case ([.command, .option], "l"): return "filter"
        case (.control, "m") where gridOwnsKeyboard && !isEditingCell && !noteComposerOpen: return "clear"
        default: return nil
        }
    }

    private static func run(_ command: String, on sheet: SpreadsheetSession) {
        sheet.finishBandEdit()
        let store = OfficeDocumentStore.shared
        switch command {
        case "new":
            sheet.commitFormula()
            store.addSheet()
        case "open": store.openSheetFromPanel()
        case "save": sheet.save()
        case "print": sheet.printSheet()
        case "preview": sheet.begin(.printPreview)
        case "spelling": sheet.begin(.spelling)
        case "hyperlink": sheet.begin(.hyperlink)
        case "filter": sheet.toggleAutoFilter()
        case "clear": sheet.clearCell()
        default: NotificationCenter.default.post(name: .dagoSheetCommand, object: command)
        }
    }

    private static func textInputHasFocus() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if responder is FormulaEditorTextView { return formulaBarHasKeyboard() }
        return responder is NSTextView || responder is NSTextField
    }

    private static func formulaBarHasKeyboard() -> Bool {
        if formulaBarWantsFocus { return true }
        return NSApp.keyWindow?.firstResponder is FormulaEditorTextView
    }
}

extension Notification.Name {
    static let dagoSheetCommand = Notification.Name("dagodesk.spreadsheet.command")
}
