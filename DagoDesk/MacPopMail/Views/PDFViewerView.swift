import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Markup tools for the PDF tab. Select leaves the page ready for reading and form fields.
enum PDFEditTool: String, CaseIterable, Identifiable {
    case select
    case highlight
    case underline
    case strike
    case text
    case note
    case draw
    case image

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strike: return "Strike"
        case .text: return "Text"
        case .note: return "Note"
        case .draw: return "Draw"
        case .image: return "Image"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .text: return "textformat"
        case .note: return "note.text"
        case .draw: return "pencil.tip"
        case .image: return "photo"
        }
    }
}

/// PDF workspace with a blue tab for each open PDF.
struct PDFViewerView: View {
    var isWorkspaceVisible: Bool = true

    @ObservedObject private var tabs = PDFTabStore.shared

    var body: some View {
        VStack(spacing: 0) {
            PDFDocumentTabBar(tabs: tabs)
            PDFViewerPane(isWorkspaceVisible: isWorkspaceVisible, session: tabs.active)
                .id(tabs.selectedID)
        }
    }
}

/// PDF reader and markup for one tab.
struct PDFViewerPane: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.windowContentWidth) private var windowContentWidth
    @ObservedObject var session: PDFViewerSession

    @AppStorage(ColumnLayoutStorage.pdfPagesWidthKey) private var pageSidebarWidthStorage = ColumnLayoutStorage.pdfPagesDefault
    @AppStorage("dagomail.pdf.pageSidebarExpanded") private var pageSidebarExpanded = true
    @State private var dropTargeted = false
    @State private var pendingText = ""
    @State private var showTextSheet = false
    @State private var showNoteComposer = false
    @State private var confirmDeletePage = false
    @State private var pendingDeleteIndex: Int?
    @State private var pageDropTarget: Int?
    @State private var pageDropAtEnd = false
    @State private var sidebarFileDropTargeted = false

    private var storedPageSidebarWidth: CGFloat {
        ColumnLayoutStorage.sanitizedWidth(
            pageSidebarWidthStorage,
            min: ColumnLayoutStorage.pdfPagesMin,
            max: ColumnLayoutStorage.pdfPagesMax,
            default: ColumnLayoutStorage.pdfPagesDefault
        )
    }

    private var collapsedPageSidebarWidth: CGFloat { 48 }

    private var pdfSidebarWidth: CGFloat {
        guard pageSidebarExpanded else { return collapsedPageSidebarWidth }
        return ColumnFit.cappedWidth(
            preferred: storedPageSidebarWidth,
            minimum: ColumnLayoutStorage.pdfPagesMin,
            containerWidth: windowContentWidth,
            reserved: 280
        )
    }

    private var pageThumbnailSize: CGSize {
        let width = max(72, pdfSidebarWidth - 28)
        return CGSize(width: width, height: width * 124 / 96)
    }

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            OfficeSaveArea(
                canSave: session.document != nil,
                save: { session.save() },
                saveAs: { session.saveAs() }
            )
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            toolBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            HStack(spacing: 0) {
                pageSidebar
                if pageSidebarExpanded {
                    ColumnResizeHandle(
                        width: Binding(
                            get: { storedPageSidebarWidth },
                            set: { pageSidebarWidthStorage = Double($0) }
                        ),
                        minWidth: ColumnLayoutStorage.pdfPagesMin,
                        maxWidth: ColumnLayoutStorage.pdfPagesMax,
                        hairline: appearance.themeTemplate.hairline,
                        helpText: "Drag to resize the page list",
                        hitWidth: 10
                    )
                    .zIndex(2)
                } else {
                    Divider().overlay(appearance.themeTemplate.hairline).lineShadow(.right)
                }
                ZStack {
                    if session.document == nil {
                        emptyState
                    } else {
                        PDFKitView(session: session, isActive: isWorkspaceVisible)
                            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                                session.placeDroppedImages(providers)
                            }
                    }
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                    if showNoteComposer {
                        VStack {
                            Spacer(minLength: 0)
                            NoteComposerBar(
                                text: $pendingText,
                                noteCount: session.noteCount,
                                onSubmit: {
                                    session.placePendingText(pendingText)
                                    showNoteComposer = false
                                },
                                onCancel: {
                                    session.cancelPendingPlacement()
                                    showNoteComposer = false
                                }
                            )
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    PDFFileDropCatcher(
                        ignorePageDrags: false,
                        onTargeted: { dropTargeted = $0 },
                            onDrop: { urls in
                            let pdfs = urls.filter { PDFOpening.isPDFFile($0) }
                            for url in pdfs {
                                PDFTabStore.shared.open(url: url)
                            }
                            for url in urls where PlacedImageItem.isImageFile(url) {
                                session.placeImage(at: url)
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appearance.windowBackground)
        .onAppear {
            OfficeSaveFolder.shared.restore()
            session.restoreLastDocumentIfNeeded()
            if let url = session.fileURL {
                OfficeSaveFolder.shared.rememberFile(url)
            }
            PDFPageDeleteMonitor.install()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailPDFDeletePage)) { _ in
            guard isWorkspaceVisible, !showTextSheet, !showNoteComposer else { return }
            if let id = session.selectedImageID {
                session.placedImages.removeAll { $0.id == id }
                session.selectedImageID = nil
                session.isDirty = true
                return
            }
            guard session.canDeletePage else { return }
            pendingDeleteIndex = session.pageIndex
            confirmDeletePage = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { notification in
            session.noteFormEdit(from: notification.object)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            PDFTabStore.shared.openDropped(providers)
        }
        .sheet(isPresented: $showTextSheet) {
            textSheet
        }
        .confirmationDialog(
            "Delete this page?",
            isPresented: $confirmDeletePage,
            titleVisibility: .visible
        ) {
            Button("Delete Page", role: .destructive) {
                if let pendingDeleteIndex {
                    session.deletePage(at: pendingDeleteIndex)
                } else {
                    session.deleteCurrentPage()
                }
                pendingDeleteIndex = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteIndex = nil
            }
        }
        .onChange(of: session.wantsTextEntry) { _, wants in
            if wants {
                pendingText = session.pendingEditText
                if session.pendingEntryIsNote {
                    showNoteComposer = true
                    showTextSheet = false
                } else {
                    showTextSheet = true
                    showNoteComposer = false
                }
                session.wantsTextEntry = false
            }
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text(session.fileName.isEmpty ? "PDF" : session.fileName)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)

            if session.isDirty {
                Text("Edited")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            ButtonBarItems(bar: "pdf.file", entries: Self.pdfFileEntries, spacing: 10) { id in
                pdfFileButton(id)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("pdf.file", title: "PDF File Buttons", entries: Self.pdfFileEntries)
    }

    private static let pdfFileEntries = [
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "export", title: "Export"),
        ButtonBarEntry(id: "pages", title: "Page buttons"),
        ButtonBarEntry(id: "zoomOut", title: "Zoom out"),
        ButtonBarEntry(id: "zoomIn", title: "Zoom in"),
        ButtonBarEntry(id: "fit", title: "Fit")
    ]

    @ViewBuilder
    private func pdfFileButton(_ id: String) -> some View {
        switch id {
        case "open":
            Button("Open…") { PDFTabStore.shared.openFromPanel() }
                .buttonStyle(EmulatorBarButtonStyle())
        case "save":
            Button("Save") { session.save() }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.document == nil)
        case "saveAs":
            Button("Save As…") { session.saveAs() }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.document == nil)
        case "export":
            Menu("Export") {
                Button("Export to Word") { session.exportToWord() }
                Button("Export to Spreadsheet") { session.exportToSpreadsheet() }
            }
            .menuStyle(.button)
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.document == nil)
        case "pages":
            HStack(spacing: 10) {
                Button {
                    session.goToPreviousPage()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(EmulatorBarButtonStyle(verticalPadding: 12))
                .disabled(!session.canGoToPreviousPage)
                .help("Previous page")
                Text(session.pageLabel)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 64)
                Button {
                    session.goToNextPage()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(EmulatorBarButtonStyle(verticalPadding: 12))
                .disabled(!session.canGoToNextPage)
                .help("Next page")
            }
        case "zoomOut":
            Button {
                session.zoomOut()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.document == nil)
            .help("Zoom out")
        case "zoomIn":
            Button {
                session.zoomIn()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.document == nil)
            .help("Zoom in")
        case "fit":
            Button("Fit") { session.fitPage() }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.document == nil)
                .help("Fit the page in the window")
        default:
            EmptyView()
        }
    }

    private static let pdfToolEntries = [
        ButtonBarEntry(id: "select", title: "Select"),
        ButtonBarEntry(id: "highlight", title: "Highlight"),
        ButtonBarEntry(id: "underline", title: "Underline"),
        ButtonBarEntry(id: "strike", title: "Strike"),
        ButtonBarEntry(id: "text", title: "Text"),
        ButtonBarEntry(id: "note", title: "Note"),
        ButtonBarEntry(id: "draw", title: "Draw"),
        ButtonBarEntry(id: "image", title: "Image"),
        ButtonBarEntry(id: "rotate", title: "Rotate"),
        ButtonBarEntry(id: "deletePage", title: "Delete Page")
    ]

    private var toolBar: some View {
        HStack(spacing: 8) {
            ButtonBarItems(bar: "pdf.tools", entries: Self.pdfToolEntries, spacing: 8) { id in
                pdfToolButton(id)
            }

            Spacer(minLength: 8)

            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .help(status)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("pdf.tools", title: "PDF Tool Buttons", entries: Self.pdfToolEntries)
    }

    @ViewBuilder
    private func pdfToolButton(_ id: String) -> some View {
        if let tool = PDFEditTool(rawValue: id) {
            Button {
                if tool == .image {
                    session.insertImage()
                } else {
                    session.tool = tool
                }
            } label: {
                Label(tool.title, systemImage: tool.systemImage)
                    .font(appearance.uiFontCaption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        session.tool == tool || (tool == .image && session.selectedImageID != nil)
                            ? appearance.mailboxIconColor.opacity(0.22)
                            : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(session.document == nil)
            .help(toolHelp(tool))
        } else if id == "rotate" {
            Button("Rotate") { session.rotateCurrentPage() }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.document == nil)
                .help("Rotate the current page")
        } else if id == "deletePage" {
            Button("Delete Page") {
                pendingDeleteIndex = session.pageIndex
                confirmDeletePage = true
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!session.canDeletePage)
            .help("Delete the current page")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(appearance.mailboxIconColor)
            Text("Open a PDF to read and edit it")
                .font(appearance.uiFontHeadline)
            Text("Drop a PDF onto the page sidebar, or choose Open. Drag a page out of that sidebar to save a copy. Click a thumbnail to open that page, and drag a thumbnail to change its place. Highlight text, add a note or text, draw, fill form fields, drag a note to move it, and click a note or text mark to edit it.")
                .font(appearance.uiFont)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Open PDF…") { PDFTabStore.shared.openFromPanel() }
                .buttonStyle(EmulatorBarButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var textSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.textSheetTitle)
                .font(appearance.uiFontHeadline)
            TextField(session.textSheetTitle, text: $pendingText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
            HStack {
                Spacer()
                Button("Cancel") {
                    showTextSheet = false
                    session.cancelPendingPlacement()
                }
                .keyboardShortcut(.cancelAction)
                Button(session.isEditingAnnotation ? "Save" : "Add") {
                    session.placePendingText(pendingText)
                    showTextSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pendingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private var pageSidebar: some View {
        Group {
            if pageSidebarExpanded {
                expandedPageSidebar
            } else {
                collapsedPageSidebar
            }
        }
        .frame(width: pdfSidebarWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .background(
            sidebarFileDropTargeted
                ? appearance.mailboxIconColor.opacity(0.16)
                : appearance.themeTemplate.chromeBackground
        )
        .overlay {
            if sidebarFileDropTargeted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: Self.sidebarDropTypes, isTargeted: $sidebarFileDropTargeted) { providers in
            handleSidebarDrop(providers, before: session.pageCount)
        }
        .overlay {
            PDFFileDropCatcher(
                ignorePageDrags: true,
                onTargeted: { sidebarFileDropTargeted = $0 },
                onDrop: { urls in
                    session.acceptDroppedPDFURLs(urls, insertBefore: session.pageCount)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var collapsedPageSidebar: some View {
        Button {
            pageSidebarExpanded = true
        } label: {
            VStack(spacing: 12) {
                ColumnChevron(pointsLeft: false)
                    .frame(width: 32, height: 32)
                    .padding(.top, 10)
                Text("Pages")
                    .font(appearance.uiFontCaption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(height: 72)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the page list")
        .onDrop(of: Self.sidebarDropTypes, isTargeted: $sidebarFileDropTargeted) { providers in
            handleSidebarDrop(providers, before: session.pageCount)
        }
    }

    private var expandedPageSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Pages")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if session.document != nil {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .help("Drag the PDF out of the sidebar")
                        .onDrag {
                            session.pdfDragProvider()
                        }
                }
                Button {
                    pageSidebarExpanded = false
                } label: {
                    ColumnChevron(pointsLeft: true)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close the page list")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
            .onDrag {
                session.pdfDragProvider()
            }

            if session.document == nil {
                Text("Drop a PDF here")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .contentShape(Rectangle())
                    .onDrop(of: Self.sidebarDropTypes, isTargeted: $sidebarFileDropTargeted) { providers in
                        handleSidebarDrop(providers, before: session.pageCount)
                    }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(0..<session.pageCount, id: \.self) { index in
                            pageThumbnail(index)
                        }
                        Color.clear
                            .frame(height: 28)
                            .overlay {
                                if pageDropAtEnd {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                                }
                            }
                            .onDrop(of: Self.sidebarDropTypes, isTargeted: $pageDropAtEnd) { providers in
                                handleSidebarDrop(providers, before: session.pageCount)
                            }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func pageThumbnail(_ index: Int) -> some View {
        let selected = index == session.pageIndex
        let targeted = pageDropTarget == index
        return Button {
            session.goToPage(index)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = session.thumbnail(forPageAt: index) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    }
                }
                .frame(width: pageThumbnailSize.width, height: pageThumbnailSize.height)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            targeted || selected ? appearance.mailboxIconColor : Color.primary.opacity(0.25),
                            lineWidth: targeted || selected ? 2 : 1
                        )
                }

                Text("\(index + 1)")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .sidebarRowHover()
        }
        .buttonStyle(.plain)
        .help("Page \(index + 1). Drag to move this page, or drag it out of the sidebar.")
        .contextMenu {
            Button("Delete Page", role: .destructive) {
                session.goToPage(index)
                pendingDeleteIndex = index
                confirmDeletePage = true
            }
            .disabled(!session.canDeletePage)
        }
        .onDrag {
            session.pageDragProvider(at: index, reorderPayload: Self.pageDragPayload(index))
        }
        .onDrop(of: Self.sidebarDropTypes, isTargeted: Binding(
            get: { pageDropTarget == index },
            set: { targeted in
                if targeted {
                    pageDropTarget = index
                    pageDropAtEnd = false
                } else if pageDropTarget == index {
                    pageDropTarget = nil
                }
            }
        )) { providers in
            handleSidebarDrop(providers, before: index)
        }
    }

    private static let pageDragPrefix = "dagomail.pdf.page:"
    private static let sidebarDropTypes: [UTType] = [.fileURL, .url, .pdf, .plainText, .utf8PlainText, .text]

    private static func pageDragPayload(_ index: Int) -> String {
        pageDragPrefix + String(index)
    }

    private func handleSidebarDrop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        guard let provider = providers.first else { return false }
        let canReadPage = provider.canLoadObject(ofClass: NSString.self)
        let hasFile = providers.contains { item in
            item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || item.hasItemConformingToTypeIdentifier(UTType.url.identifier)
                || item.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
        }
        guard canReadPage || hasFile else { return false }
        // A page drag also carries a PDF file, so the page index is checked before the file is opened.
        if canReadPage {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                if let raw = object as? String, raw.hasPrefix(Self.pageDragPrefix),
                   let from = Int(raw.dropFirst(Self.pageDragPrefix.count)) {
                    DispatchQueue.main.async {
                        self.session.movePage(from: from, before: target)
                    }
                    return
                }
                guard hasFile else { return }
                DispatchQueue.main.async {
                    _ = self.session.acceptDroppedPDF(providers, insertBefore: target)
                }
            }
            return true
        }
        return session.acceptDroppedPDF(providers, insertBefore: target)
    }

    private func handlePageDrop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, raw.hasPrefix(Self.pageDragPrefix),
                  let from = Int(raw.dropFirst(Self.pageDragPrefix.count)) else { return }
            DispatchQueue.main.async {
                session.movePage(from: from, before: target)
            }
        }
        return true
    }

    private func toolHelp(_ tool: PDFEditTool) -> String {
        switch tool {
        case .select: return "Select text, fill in form fields, drag a note to move it, and click a note or text mark to edit it"
        case .highlight: return "Select text to highlight it"
        case .underline: return "Select text to underline it"
        case .strike: return "Select text to strike it through"
        case .text: return "Click the page to add text"
        case .note: return "Click the page to add a note, or drag a note to move it"
        case .draw: return "Drag on the page to draw"
        case .image: return "Choose an image to place on the page"
        }
    }
}

@MainActor
/// Opens PDFs from mail, links, and the Browser in the PDF workspace.
enum PDFOpening {
    nonisolated static func looksLikePDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf" || url.path.lowercased().hasSuffix(".pdf")
    }

    nonisolated static func isPDFFile(_ url: URL) -> Bool {
        if looksLikePDF(url) { return true }
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let prefix = (try? handle.read(upToCount: 5)) ?? Data()
        return prefix.starts(with: Array("%PDF".utf8))
    }

    nonisolated static func isPDFAttachment(_ attachment: MailAttachment) -> Bool {
        if attachment.filename.lowercased().hasSuffix(".pdf") { return true }
        if attachment.mimeType.lowercased().contains("pdf") { return true }
        if let data = attachment.data, data.starts(with: Array("%PDF".utf8)) { return true }
        return false
    }

    /// Opens a local PDF, or downloads a remote PDF, then switches to the PDF tab.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard isPDFFile(url) else { return false }
            reveal(url)
            return true
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https", looksLikePDF(url) else { return false }
        downloadAndReveal(url)
        return true
    }

    /// Opens a mail PDF from its bytes so the PDF tab shows the original file name.
    @discardableResult
    static func open(attachment: MailAttachment) -> Bool {
        guard isPDFAttachment(attachment), let data = attachment.data else { return false }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskPDFs", isDirectory: true)
            .appendingPathComponent(attachment.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = attachment.filename.replacingOccurrences(of: "/", with: "_")
        let name = safeName.lowercased().hasSuffix(".pdf") ? safeName : safeName + ".pdf"
        let url = dir.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return false
        }
        reveal(url)
        return true
    }

    /// Browser responses use the MIME type, so a PDF still opens when the address has no .pdf ending.
    static func openBrowserResponse(_ response: URLResponse) -> Bool {
        guard let url = response.url else { return false }
        let mime = (response.mimeType ?? "").lowercased()
        let pdfResponse = mime == "application/pdf" || mime == "application/x-pdf" || looksLikePDF(url)
        guard pdfResponse else { return false }
        if url.isFileURL {
            return open(url)
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return false }
        downloadAndReveal(url)
        return true
    }

    private static func reveal(_ url: URL) {
        PDFTabStore.shared.open(url: url)
        NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
    }

    private static func downloadAndReveal(_ url: URL) {
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                let mime = (response as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
                let isPDF = data.starts(with: Array("%PDF".utf8)) || mime.contains("pdf")
                guard isPDF else {
                    await MainActor.run {
                        NotificationCenter.default.post(
                            name: .dagoMailOpenBrowserURL,
                            object: nil,
                            userInfo: ["url": url.absoluteString]
                        )
                    }
                    return
                }
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DagoDeskPDFs", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let base = url.deletingPathExtension().lastPathComponent
                let name = (base.isEmpty ? "Document" : base) + ".pdf"
                let file = dir.appendingPathComponent(name)
                try data.write(to: file, options: .atomic)
                await MainActor.run {
                    reveal(file)
                }
            } catch {
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .dagoMailOpenBrowserURL,
                        object: nil,
                        userInfo: ["url": url.absoluteString]
                    )
                }
            }
        }
    }
}

/// NSItemProvider is not Sendable. Drop callbacks can still read the provider they started from.
private final class PDFDropProviderBox: @unchecked Sendable {
    let provider: NSItemProvider
    init(_ provider: NSItemProvider) {
        self.provider = provider
    }
}

@MainActor
final class PDFViewerSession: ObservableObject {
    static var shared: PDFViewerSession { PDFTabStore.shared.active }

    @Published var document: PDFDocument?
    @Published var fileName = ""
    @Published var fileURL: URL?
    @Published var tool: PDFEditTool = .select
    @Published var pageIndex = 0
    @Published var pageCount = 0
    /// Bumps when pages are added, removed, rotated, or reordered so thumbnails redraw.
    @Published var pageRevision = 0
    @Published var isDirty = false
    @Published var statusMessage: String?
    @Published var statusIsError = false
    @Published var wantsTextEntry = false
    /// Text shown when the note or text sheet opens, including an existing mark being edited.
    @Published var pendingEditText = ""
    @Published var placedImages: [PDFPlacedImage] = []
    @Published var selectedImageID: UUID?

    weak var pdfView: PDFView?

    private var pendingPage: PDFPage?
    private var pendingPoint: CGPoint?
    private var editingAnnotation: PDFAnnotation?
    private var editingPage: PDFPage?

    var isEditingAnnotation: Bool { editingAnnotation != nil }

    var textSheetTitle: String {
        if isEditingAnnotation {
            return editingAnnotation?.type == "Text" ? "Edit note" : "Edit text"
        }
        return tool == .note ? "Note" : "Text"
    }

    /// A note uses the note box. A text mark keeps the text sheet.
    var pendingEntryIsNote: Bool {
        if isEditingAnnotation {
            return editingAnnotation?.type == "Text"
        }
        return tool == .note
    }

    var noteCount: Int {
        guard let document else { return 0 }
        var count = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            count += page.annotations.filter { $0.type == "Text" }.count
        }
        return count
    }
    private var accessedURL: URL?
    private var thumbnailCache: [Int: NSImage] = [:]
    private var thumbnailCacheRevision = -1
    private let bookmarkKey = "dagomail.pdf.bookmark"

    var pageLabel: String {
        guard pageCount > 0 else { return "No PDF" }
        return "\(pageIndex + 1) of \(pageCount)"
    }

    var canGoToPreviousPage: Bool { document != nil && pageIndex > 0 }
    var canGoToNextPage: Bool { document != nil && pageIndex + 1 < pageCount }
    var canDeletePage: Bool { document != nil && pageCount > 1 }

    func newBlankDocument() {
        if isDirty {
            save()
            if isDirty { return }
        }
        stopAccessing()
        let document = PDFDocument()
        let page = RoundedPDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        document.insert(page, at: 0)
        self.document = document
        fileURL = nil
        fileName = "Untitled.pdf"
        pageCount = 1
        pageIndex = 0
        pageRevision += 1
        thumbnailCache.removeAll()
        isDirty = false
        tool = .select
        pdfView?.document = document
        pdfView?.autoScales = true
        setStatus("New PDF.", error: false)
        refreshPageIndex()
    }

    func restoreLastDocumentIfNeeded() {
        guard document == nil else { return }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        open(url: url)
    }

    func openFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a PDF to open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func openDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let value = item as? URL {
                url = value
            } else {
                url = nil
            }
            guard let url, PDFOpening.isPDFFile(url) else { return }
            DispatchQueue.main.async {
                self.open(url: url)
            }
        }
        return true
    }

    /// Opens dropped PDF files, or inserts their pages into the open PDF.
    func acceptDroppedPDFURLs(_ urls: [URL], insertBefore target: Int) {
        applyDroppedPDFs(urls, insertBefore: target)
    }

    /// Opens a dropped PDF, or inserts its pages into the open PDF at `insertBefore`.
    func acceptDroppedPDF(_ providers: [NSItemProvider], insertBefore target: Int) -> Bool {
        let usable = providers.filter { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
                || provider.canLoadObject(ofClass: NSURL.self)
                || provider.canLoadObject(ofClass: NSString.self)
        }
        guard !usable.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in usable {
            group.enter()
            Self.loadDroppedURL(from: provider) { url in
                if let url {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            self.applyDroppedPDFs(urls, insertBefore: target)
        }
        return true
    }

    private func applyDroppedPDFs(_ urls: [URL], insertBefore target: Int) {
        let pdfs = urls.filter { PDFOpening.isPDFFile($0) }
        guard !pdfs.isEmpty else {
            setStatus("Drop a PDF file into the page sidebar.", error: true)
            return
        }
        var insertAt = target
        for url in pdfs {
            if document == nil {
                open(url: url)
            } else if url.standardizedFileURL != fileURL?.standardizedFileURL {
                let before = pageCount
                insertPages(from: url, before: insertAt)
                insertAt += max(0, pageCount - before)
            }
        }
    }

    nonisolated private static func loadDroppedURL(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        let box = PDFDropProviderBox(provider)
        let identifiers = [UTType.fileURL.identifier, UTType.url.identifier]
        if let identifier = identifiers.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                if let url = fileURL(from: item) {
                    completion(url)
                } else {
                    loadDroppedURLString(from: box.provider, completion: completion)
                }
            }
            return
        }
        if provider.canLoadObject(ofClass: NSURL.self) {
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                if let url = object as? URL {
                    completion(url)
                } else {
                    loadDroppedURLString(from: box.provider, completion: completion)
                }
            }
            return
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
            provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                completion(url.flatMap { copyDroppedPDF($0) })
            }
            return
        }
        loadDroppedURLString(from: provider, completion: completion)
    }

    nonisolated private static func loadDroppedURLString(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        guard provider.canLoadObject(ofClass: NSString.self) else {
            completion(nil)
            return
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            completion(fileURL(from: object as? NSSecureCoding))
        }
    }

    nonisolated private static func copyDroppedPDF(_ url: URL) -> URL? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskPDFDrop", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// Drag provider for one page. The page index reorders inside the sidebar, and the PDF file can leave the app.
    func pageDragProvider(at index: Int, reorderPayload: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerObject(reorderPayload as NSString, visibility: .all)
        if let url = temporaryPagePDF(at: index) {
            registerPDFFile(url, on: provider)
        }
        return provider
    }

    /// Drag provider for the open PDF, so it can be dragged out of the page sidebar.
    func pdfDragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        if let url = temporaryDocumentPDF() {
            registerPDFFile(url, on: provider)
        }
        return provider
    }

    func open(url: URL) {
        if isDirty {
            save()
        }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        guard let loaded = PDFDocument(url: url) else {
            if accessed { url.stopAccessingSecurityScopedResource() }
            setStatus("Could not open \(url.lastPathComponent).", error: true)
            return
        }
        if accessed {
            accessedURL = url
        }
        document = loaded
        fileURL = url
        fileName = url.lastPathComponent
        OfficeSaveFolder.shared.rememberFile(url)
        pageCount = loaded.pageCount
        pageIndex = 0
        pageRevision += 1
        thumbnailCache.removeAll()
        isDirty = false
        tool = .select
        placedImages = []
        selectedImageID = nil
        pdfView?.document = loaded
        pdfView?.autoScales = true
        rememberBookmark(for: url)
        setStatus(nil, error: false)
        refreshPageIndex()
    }

    func save() {
        guard let document else { return }
        let suggested = fileName.isEmpty ? "Document.pdf" : (fileName.lowercased().hasSuffix(".pdf") ? fileName : fileName + ".pdf")
        guard let url = OfficeSaveFolder.shared.saveURL(fileURL: fileURL, suggestedName: suggested) else {
            guard OfficeSaveFolder.shared.chooseFolder() != nil else { return }
            save()
            return
        }
        write(document, to: url)
        if fileURL != url {
            stopAccessing()
            if url.startAccessingSecurityScopedResource() {
                accessedURL = url
            }
            fileURL = url
            fileName = url.lastPathComponent
            rememberBookmark(for: url)
        }
        OfficeSaveFolder.shared.noteSaved(url)
    }

    /// Saves the PDF text as a Word document and opens it in Word.
    @MainActor
    func exportToWord() {
        guard document != nil else { return }
        let stem = ((fileName as NSString).deletingPathExtension)
        let suggested = (stem.isEmpty ? "Document" : stem) + ".rtf"
        let text = extractedText()
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .rtf,
            message: "Export this PDF to Word"
        ) { url in
            let attributed = NSAttributedString(
                string: text,
                attributes: [.font: NSFont.systemFont(ofSize: 13)]
            )
            do {
                let data = try attributed.data(
                    from: NSRange(location: 0, length: attributed.length),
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

    /// Saves the PDF text as a spreadsheet and opens it in Spreadsheet.
    @MainActor
    func exportToSpreadsheet() {
        guard document != nil else { return }
        let stem = ((fileName as NSString).deletingPathExtension)
        let suggested = (stem.isEmpty ? "Document" : stem) + ".csv"
        let rows = OfficeExport.rows(fromText: extractedText())
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .commaSeparatedText,
            message: "Export this PDF to a spreadsheet"
        ) { url in
            do {
                try OfficeExport.csv(from: rows).write(to: url, atomically: true, encoding: .utf8)
                setStatus("Exported \(url.lastPathComponent).", error: false)
                return true
            } catch {
                setStatus("Could not export \(url.lastPathComponent).", error: true)
                return false
            }
        }
    }

    private func extractedText() -> String {
        guard let document else { return "" }
        return (0..<document.pageCount).compactMap { index in
            document.page(at: index)?.string
        }.joined(separator: "\n\n")
    }

    func saveAs() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = fileName.isEmpty ? "Document.pdf" : fileName
        panel.canCreateDirectories = true
        OfficeSaveFolder.shared.prepareSavePanel(panel)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(document, to: url)
        if fileURL != url {
            stopAccessing()
            if url.startAccessingSecurityScopedResource() {
                accessedURL = url
            }
            fileURL = url
            fileName = url.lastPathComponent
            rememberBookmark(for: url)
        }
        OfficeSaveFolder.shared.noteSaved(url)
    }

    func find(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !trimmed.isEmpty else { return }
        let matches = document.findString(trimmed, withOptions: [.caseInsensitive])
        guard let first = matches.first else {
            pdfView?.highlightedSelections = nil
            setStatus("No matches for “\(trimmed)”.", error: false)
            return
        }
        pdfView?.highlightedSelections = matches
        pdfView?.setCurrentSelection(first, animate: true)
        pdfView?.scrollSelectionToVisible(nil)
        refreshPageIndex()
        setStatus(matches.count == 1 ? "1 match" : "\(matches.count) matches", error: false)
    }

    func goToPage(_ index: Int) {
        guard let document, let page = document.page(at: index) else { return }
        pdfView?.go(to: page)
        refreshPageIndex()
    }

    func thumbnail(forPageAt index: Int) -> NSImage? {
        if thumbnailCacheRevision != pageRevision {
            thumbnailCache.removeAll()
            thumbnailCacheRevision = pageRevision
        }
        if let cached = thumbnailCache[index] { return cached }
        guard let page = document?.page(at: index) else { return nil }
        let image = page.thumbnail(of: CGSize(width: 640, height: 820), for: .cropBox)
        thumbnailCache[index] = image
        return image
    }

    /// Moves a page so it lands in front of `target`. `target == pageCount` moves it to the end.
    func movePage(from source: Int, before target: Int) {
        guard let document else { return }
        guard source >= 0, source < document.pageCount else { return }
        guard target >= 0, target <= document.pageCount else { return }
        guard source != target, source + 1 != target else { return }
        guard let page = document.page(at: source) else { return }
        document.removePage(at: source)
        let destination = target > source ? target - 1 : target
        document.insert(page, at: min(destination, document.pageCount))
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        if let moved = document.page(at: min(destination, document.pageCount - 1)) {
            pdfView?.go(to: moved)
        }
        pdfView?.layoutDocumentView()
        refreshPageIndex()
        markDirtyAndSave()
        setStatus("Moved page \(source + 1).", error: false)
    }

    func goToPreviousPage() {
        pdfView?.goToPreviousPage(nil)
        refreshPageIndex()
    }

    func goToNextPage() {
        pdfView?.goToNextPage(nil)
        refreshPageIndex()
    }

    func zoomIn() {
        guard let pdfView else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = min(pdfView.scaleFactor * 1.2, pdfView.maxScaleFactor)
    }

    func zoomOut() {
        guard let pdfView else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = max(pdfView.scaleFactor / 1.2, pdfView.minScaleFactor)
    }

    func fitPage() {
        pdfView?.autoScales = true
    }

    func rotateCurrentPage() {
        guard let page = currentPage else { return }
        page.rotation = (page.rotation + 90) % 360
        pageRevision += 1
        thumbnailCache.removeAll()
        pdfView?.layoutDocumentView()
        markDirtyAndSave()
        setStatus("Rotated page \(pageIndex + 1).", error: false)
    }

    func deleteCurrentPage() {
        deletePage(at: pageIndex)
    }

    func deletePage(at index: Int) {
        guard let document, canDeletePage else { return }
        guard index >= 0, index < document.pageCount else { return }
        document.removePage(at: index)
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        let next = min(index, max(0, pageCount - 1))
        if let page = document.page(at: next) {
            pdfView?.go(to: page)
        }
        refreshPageIndex()
        markDirtyAndSave()
        setStatus("Deleted a page.", error: false)
    }

    func applyMarkupFromSelection() {
        guard tool == .highlight || tool == .underline || tool == .strike else { return }
        guard let pdfView, let selection = pdfView.currentSelection else {
            setStatus("Select text, then choose \(tool.title).", error: false)
            return
        }
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else {
            setStatus("Select text, then choose \(tool.title).", error: false)
            return
        }
        for line in lines {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 1, bounds.height > 1 else { continue }
                let subtype: PDFAnnotationSubtype
                let color: NSColor
                switch tool {
                case .underline:
                    subtype = .underline
                    color = NSColor.systemBlue
                case .strike:
                    subtype = .strikeOut
                    color = NSColor.systemRed
                default:
                    subtype = .highlight
                    color = NSColor.systemYellow.withAlphaComponent(0.45)
                }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = color
                page.addAnnotation(annotation)
            }
        }
        pdfView.clearSelection()
        markDirtyAndSave()
        setStatus("\(tool.title) added.", error: false)
    }

    func beginPlacement(at viewPoint: CGPoint) {
        guard tool == .text || tool == .note, let pdfView, let page = pdfView.page(for: viewPoint, nearest: true) else { return }
        editingAnnotation = nil
        editingPage = nil
        pendingEditText = ""
        pendingPage = page
        pendingPoint = pdfView.convert(viewPoint, to: page)
        wantsTextEntry = true
    }

    /// Opens an existing note or text mark so its words can be changed.
    @discardableResult
    func beginAnnotationEdit(at viewPoint: CGPoint) -> Bool {
        guard let pdfView, let page = pdfView.page(for: viewPoint, nearest: true) else { return false }
        let pagePoint = pdfView.convert(viewPoint, to: page)
        guard let annotation = page.annotation(at: pagePoint) else { return false }
        return beginAnnotationEdit(annotation, on: page)
    }

    /// Opens one note or text mark so its words can be changed.
    @discardableResult
    func beginAnnotationEdit(_ annotation: PDFAnnotation, on page: PDFPage) -> Bool {
        let kind = annotation.type ?? ""
        guard kind == "Text" || kind == "FreeText" else { return false }
        editingAnnotation = annotation
        editingPage = page
        pendingPage = nil
        pendingPoint = nil
        pendingEditText = annotation.contents ?? ""
        wantsTextEntry = true
        return true
    }

    /// Saves the PDF after a note has been dragged to a new place.
    func noteWasMoved() {
        pdfView?.layoutDocumentView()
        pageRevision += 1
        thumbnailCache.removeAll()
        markDirtyAndSave()
        setStatus("Note moved.", error: false)
    }

    func placePendingText(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let annotation = editingAnnotation, !text.isEmpty {
            annotation.contents = text
            editingAnnotation = nil
            editingPage = nil
            pendingEditText = ""
            pdfView?.layoutDocumentView()
            pageRevision += 1
            thumbnailCache.removeAll()
            markDirtyAndSave()
            setStatus(annotation.type == "Text" ? "Note updated." : "Text updated.", error: false)
            return
        }
        guard !text.isEmpty, let page = pendingPage, let point = pendingPoint else {
            cancelPendingPlacement()
            return
        }
        if tool == .note {
            let bounds = CGRect(x: point.x, y: point.y - 18, width: 22, height: 22)
            let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
            annotation.contents = text
            annotation.color = NSColor.systemYellow
            page.addAnnotation(annotation)
        } else {
            let bounds = CGRect(x: point.x, y: point.y - 20, width: 220, height: 28)
            let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            annotation.contents = text
            annotation.font = NSFont.systemFont(ofSize: 14)
            annotation.fontColor = .black
            annotation.color = .clear
            page.addAnnotation(annotation)
        }
        cancelPendingPlacement()
        markDirtyAndSave()
        setStatus(tool == .note ? "Note added." : "Text added.", error: false)
    }

    func cancelPendingPlacement() {
        pendingPage = nil
        pendingPoint = nil
        editingAnnotation = nil
        editingPage = nil
        pendingEditText = ""
    }

    func addInk(path: NSBezierPath, bounds: CGRect, on page: PDFPage) {
        let annotation = PDFAnnotation(bounds: bounds.insetBy(dx: -4, dy: -4), forType: .ink, withProperties: nil)
        annotation.color = NSColor.systemBlue
        annotation.border = PDFBorder()
        annotation.border?.lineWidth = 2
        annotation.add(path)
        page.addAnnotation(annotation)
        markDirtyAndSave()
        setStatus("Drawing added.", error: false)
    }

    /// Form fields edit in place. Mark the document edited when one of those fields finishes.
    func noteFormEdit(from object: Any?) {
        guard let pdfView, let view = object as? NSView else { return }
        guard view === pdfView || view.isDescendant(of: pdfView) else { return }
        isDirty = true
        if fileURL != nil {
            save()
        }
    }

    func refreshPageIndex() {
        guard let pdfView, let document, let page = pdfView.currentPage else {
            pageIndex = 0
            pageCount = document?.pageCount ?? 0
            return
        }
        pageCount = document.pageCount
        pageIndex = document.index(for: page)
    }

    private var currentPage: PDFPage? {
        if let page = pdfView?.currentPage { return page }
        return document?.page(at: pageIndex)
    }

    private func write(_ document: PDFDocument, to url: URL) {
        let alreadyHolding = accessedURL?.standardizedFileURL == url.standardizedFileURL
        let started = alreadyHolding ? false : url.startAccessingSecurityScopedResource()
        let target: PDFDocument
        if placedImages.isEmpty {
            target = document
        } else if let data = document.dataRepresentation(), let copy = PDFDocument(data: data) {
            stampPlacedImages(onto: copy)
            target = copy
        } else {
            target = document
            stampPlacedImages(onto: document)
        }
        let wrote = target.write(to: url)
        if started { url.stopAccessingSecurityScopedResource() }
        if wrote {
            if !placedImages.isEmpty {
                stampPlacedImages(onto: document)
                placedImages = []
                selectedImageID = nil
                pageRevision += 1
                pdfView?.document = document
            }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
        } else {
            isDirty = true
            setStatus("Could not save \(url.lastPathComponent).", error: true)
        }
    }

    func insertImage() {
        guard document != nil, let url = PlacedImagePicker.choose() else { return }
        placeImage(at: url)
    }

    func placeImage(at url: URL) {
        guard let page = currentPage, let document else { return }
        let pageIndex = document.index(for: page)
        let bounds = page.bounds(for: .mediaBox)
        let origin = CGPoint(x: bounds.minX + 36, y: bounds.maxY - 220)
        guard var item = PlacedImageItem.load(url: url, at: origin) else { return }
        item.y = origin.y - item.height
        placedImages.append(PDFPlacedImage(id: item.id, pageIndex: pageIndex, item: item))
        selectedImageID = item.id
        tool = .select
        isDirty = true
        pdfView?.needsDisplay = true
    }

    func placeDroppedImages(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url, PlacedImageItem.isImageFile(url) else { return }
            DispatchQueue.main.async { self.placeImage(at: url) }
        }
        return true
    }

    private func stampPlacedImages(onto document: PDFDocument) {
        for placed in placedImages {
            guard let page = document.page(at: placed.pageIndex), let image = placed.item.renderedImage() else { continue }
            let bounds = placed.item.frame
            let annotation = PDFAnnotation(bounds: bounds, forType: .stamp, withProperties: nil)
            let stamp = ImageStampAnnotation(bounds: bounds, image: image, rotation: placed.item.rotation)
            page.addAnnotation(stamp)
            _ = annotation
        }
    }

    private func markDirtyAndSave() {
        isDirty = true
        if fileURL != nil {
            save()
        }
    }

    private func rememberBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private func stopAccessing() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    private func setStatus(_ message: String?, error: Bool) {
        statusMessage = message
        statusIsError = error
    }

    /// Adds every page of another PDF in front of `target`.
    private func insertPages(from url: URL, before target: Int) {
        guard let document else {
            open(url: url)
            return
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        guard let incoming = PDFDocument(url: url), incoming.pageCount > 0 else {
            setStatus("Could not open \(url.lastPathComponent).", error: true)
            return
        }
        var insertAt = min(max(0, target), document.pageCount)
        for index in 0..<incoming.pageCount {
            guard let page = incoming.page(at: index), let copy = page.copy() as? PDFPage else { continue }
            document.insert(copy, at: insertAt)
            insertAt += 1
        }
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        pdfView?.document = document
        pdfView?.layoutDocumentView()
        if let page = document.page(at: min(target, max(0, document.pageCount - 1))) {
            pdfView?.go(to: page)
        }
        refreshPageIndex()
        markDirtyAndSave()
        setStatus("Added \(incoming.pageCount) page\(incoming.pageCount == 1 ? "" : "s") from \(url.lastPathComponent).", error: false)
    }

    private func temporaryPagePDF(at index: Int) -> URL? {
        guard let page = document?.page(at: index), let copy = page.copy() as? PDFPage else { return nil }
        let outgoing = PDFDocument()
        outgoing.insert(copy, at: 0)
        let stem = (fileName as NSString).deletingPathExtension
        let name = "\(stem.isEmpty ? "Page" : stem) page \(index + 1).pdf"
        return writeTemporaryPDF(outgoing, named: name)
    }

    private func temporaryDocumentPDF() -> URL? {
        guard let document else { return nil }
        if !isDirty, let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        let name = fileName.isEmpty ? "Document.pdf" : fileName
        return writeTemporaryPDF(document, named: name)
    }

    private func writeTemporaryPDF(_ document: PDFDocument, named name: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskPDFDrag", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safe = name.replacingOccurrences(of: "/", with: "_")
            let url = dir.appendingPathComponent(safe.lowercased().hasSuffix(".pdf") ? safe : safe + ".pdf")
            guard document.write(to: url) else { return nil }
            return url
        } catch {
            return nil
        }
    }

    private func registerPDFFile(_ url: URL, on provider: NSItemProvider) {
        provider.suggestedName = url.lastPathComponent
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.pdf.identifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            completion(url, false, nil)
            return nil
        }
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.fileURL.identifier,
            visibility: .all
        ) { completion in
            completion(url.dataRepresentation, nil)
            return nil
        }
    }

    nonisolated private static func fileURL(from item: NSSecureCoding?) -> URL? {
        if let data = item as? Data {
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if let url = item as? URL {
            return url
        }
        if let raw = item as? String {
            return fileURL(from: raw)
        }
        if let raw = item as? NSString {
            return fileURL(from: raw as String)
        }
        return nil
    }

    nonisolated private static func fileURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file:"), let url = URL(string: trimmed) {
            return url
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        return URL(string: trimmed)
    }
}

private struct PDFKitView: NSViewRepresentable {
    @ObservedObject var session: PDFViewerSession
    var isActive: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> EditingPDFView {
        let view = EditingPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
        view.roundsPageCorners = true
        view.session = session
        session.pdfView = view
        view.document = session.document
        context.coordinator.observe(view)
        return view
    }

    func updateNSView(_ view: EditingPDFView, context: Context) {
        view.session = session
        context.coordinator.session = session
        session.pdfView = view
        if view.document !== session.document {
            view.document = session.document
        }
        if view.isHidden == isActive {
            view.isHidden = !isActive
        }
        view.needsDisplay = true
        view.refreshPageCornerMasks()
    }

    static func dismantleNSView(_ view: EditingPDFView, coordinator: Coordinator) {
        coordinator.stop()
        if view.session?.pdfView === view {
            view.session?.pdfView = nil
        }
    }

    final class Coordinator {
        var session: PDFViewerSession
        private var observer: NSObjectProtocol?

        init(session: PDFViewerSession) {
            self.session = session
        }

        func observe(_ view: PDFView) {
            stop()
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.session.refreshPageIndex()
                }
            }
        }

        func stop() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
        }
    }
}

/// File URLs from a Finder drag, including the filenames pasteboard type.
private enum PDFDroppedFiles {
    static let draggedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType("public.file-url"),
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        .URL,
        NSPasteboard.PasteboardType(UTType.pdf.identifier)
    ]

    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let read = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] {
            urls.append(contentsOf: read.filter(\.isFileURL))
        }
        if urls.isEmpty,
           let names = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls.append(contentsOf: names.map { URL(fileURLWithPath: $0) })
        }
        if urls.isEmpty {
            for item in pasteboard.pasteboardItems ?? [] {
                let raw = item.string(forType: .fileURL)
                    ?? item.string(forType: NSPasteboard.PasteboardType("public.file-url"))
                    ?? item.string(forType: .URL)
                guard let raw, let url = URL(string: raw), url.isFileURL else { continue }
                urls.append(url)
            }
        }
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        if !urls(from: pasteboard).isEmpty { return true }
        let types = Set(pasteboard.types ?? [])
        return draggedTypes.contains { types.contains($0) }
    }
}

/// Takes a Finder file drag before PDFKit or the page list can refuse it. Clicks still reach the view underneath.
private struct PDFFileDropCatcher: NSViewRepresentable {
    var ignorePageDrags: Bool
    var onTargeted: (Bool) -> Void
    var onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> PDFFileDropView {
        let view = PDFFileDropView()
        view.ignorePageDrags = ignorePageDrags
        view.onTargeted = onTargeted
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ view: PDFFileDropView, context: Context) {
        view.ignorePageDrags = ignorePageDrags
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

private final class PDFFileDropView: NSView {
    var ignorePageDrags = false
    var onTargeted: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(PDFDroppedFiles.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(PDFDroppedFiles.draggedTypes)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsCurrentDrag else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = PDFDroppedFiles.canAccept(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        PDFDroppedFiles.canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        PDFDroppedFiles.canAccept(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        let urls = PDFDroppedFiles.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private var acceptsCurrentDrag: Bool {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { return false }
        guard let type = NSApp.currentEvent?.type else { return false }
        switch type {
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            break
        default:
            return false
        }
        let pasteboard = NSPasteboard(name: .drag)
        if ignorePageDrags, Self.isPageReorder(pasteboard) { return false }
        return PDFDroppedFiles.canAccept(pasteboard)
    }

    private static func isPageReorder(_ pasteboard: NSPasteboard) -> Bool {
        let text = pasteboard.string(forType: .string)
            ?? pasteboard.string(forType: NSPasteboard.PasteboardType("public.utf8-plain-text"))
        return text?.hasPrefix("dagomail.pdf.page:") == true
    }
}

/// Image placed on one PDF page. The frame uses page coordinates.
struct PDFPlacedImage: Identifiable, Equatable {
    var id: UUID
    var pageIndex: Int
    var item: PlacedImageItem
}

/// Draws a placed image into the PDF when the file is saved.
private final class ImageStampAnnotation: PDFAnnotation {
    private let image: NSImage
    private let rotation: Double

    init(bounds: CGRect, image: NSImage, rotation: Double) {
        self.image = image
        self.rotation = rotation
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let rect = bounds
        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX, yBy: rect.midY)
        transform.rotate(byDegrees: CGFloat(-rotation))
        transform.translateX(by: -rect.midX, yBy: -rect.midY)
        transform.concat()
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        _ = box
    }
}

/// A blank PDF page whose displayed corners are rounded.
private final class RoundedPDFPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let pageBounds = bounds(for: box)
        context.saveGState()
        context.addPath(CGPath(roundedRect: pageBounds, cornerWidth: 10, cornerHeight: 10, transform: nil))
        context.clip()
        NSColor.white.setFill()
        context.fill(pageBounds)
        super.draw(with: box, to: context)
        context.restoreGState()
    }
}

/// Covers the square corners of a PDF page so the page looks rounded.
private final class PageCornerMaskView: NSView {
    var radius: CGFloat = 8
    var fill = NSColor.windowBackgroundColor

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius))
        path.windingRule = .evenOdd
        fill.setFill()
        path.fill()
    }
}

/// PDF view that applies the current markup tool to clicks, selections, and drags.
@MainActor
private final class EditingPDFView: PDFView {
    weak var session: PDFViewerSession?
    var roundsPageCorners = false
    private var cornerMasks: [PageCornerMaskView] = []
    private var inkPage: PDFPage?
    private var inkPoints: [CGPoint] = []
    private var imageDrag: ImageDrag?
    private var noteDrag: NoteDrag?
    private var imageMenuActions: [PDFImageMenuAction] = []
    private var croppingImageID: UUID?
    private var cropStart: CGPoint?
    private var cropEnd: CGPoint?

    private struct ImageDrag {
        var id: UUID
        var start: PlacedImageItem
        var mode: Mode
        var startPoint: CGPoint
        enum Mode { case move, resize(ResizeEdge), rotate }
    }

    private struct NoteDrag {
        var annotation: PDFAnnotation
        var page: PDFPage
        /// Page point where the drag started, relative to the note's origin.
        var grabOffset: CGPoint
        var startViewPoint: CGPoint
        var moved = false
    }

    override func layout() {
        super.layout()
        refreshPageCornerMasks()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        refreshPageCornerMasks()
        drawPlacedImages()
        guard session?.tool == .draw, inkPoints.count > 1, let inkPage else { return }
        let path = NSBezierPath()
        path.lineWidth = 2
        NSColor.systemBlue.setStroke()
        let start = convert(inkPoints[0], from: inkPage)
        path.move(to: start)
        for point in inkPoints.dropFirst() {
            path.line(to: convert(point, from: inkPage))
        }
        path.stroke()
    }

    func refreshPageCornerMasks() {
        guard roundsPageCorners, let document else {
            cornerMasks.forEach { $0.removeFromSuperview() }
            cornerMasks.removeAll()
            return
        }
        while cornerMasks.count < document.pageCount {
            let mask = PageCornerMaskView()
            addSubview(mask)
            cornerMasks.append(mask)
        }
        while cornerMasks.count > document.pageCount {
            cornerMasks.removeLast().removeFromSuperview()
        }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let mask = cornerMasks[index]
            mask.frame = convert(page.bounds(for: displayBox), from: page)
            mask.radius = 8
            mask.fill = backgroundColor
            mask.needsDisplay = true
            addSubview(mask, positioned: .above, relativeTo: nil)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let id = imageID(at: point) {
            session?.selectedImageID = id
            needsDisplay = true
            showImageMenu(for: id, event: event)
            return
        }
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if croppingImageID != nil {
            cropStart = point
            cropEnd = point
            return
        }
        if beginImageDrag(at: point) { return }
        if session?.selectedImageID != nil {
            session?.selectedImageID = nil
            needsDisplay = true
        }
        if beginNoteDrag(at: point) { return }
        switch session?.tool {
        case .text, .note:
            session?.beginPlacement(at: point)
        case .select:
            if session?.beginAnnotationEdit(at: point) == true {
                return
            }
            super.mouseDown(with: event)
        case .draw:
            inkPage = page(for: point, nearest: true)
            if let inkPage {
                inkPoints = [convert(point, to: inkPage)]
            }
        default:
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if croppingImageID != nil {
            cropEnd = convert(event.locationInWindow, from: nil)
            needsDisplay = true
            return
        }
        if imageDrag != nil {
            continueImageDrag(at: convert(event.locationInWindow, from: nil))
            return
        }
        if noteDrag != nil {
            continueNoteDrag(at: convert(event.locationInWindow, from: nil))
            return
        }
        guard session?.tool == .draw, let inkPage else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        inkPoints.append(convert(point, to: inkPage))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if croppingImageID != nil {
            finishCrop()
            return
        }
        if imageDrag != nil {
            imageDrag = nil
            session?.isDirty = true
            return
        }
        if let drag = noteDrag {
            noteDrag = nil
            if drag.moved {
                session?.noteWasMoved()
            } else {
                session?.beginAnnotationEdit(drag.annotation, on: drag.page)
            }
            return
        }
        switch session?.tool {
        case .draw:
            finishInk()
        case .text, .note:
            break
        case .select:
            if session?.isEditingAnnotation == true || session?.wantsTextEntry == true {
                return
            }
            super.mouseUp(with: event)
        case .highlight, .underline, .strike:
            super.mouseUp(with: event)
            session?.applyMarkupFromSelection()
        default:
            super.mouseUp(with: event)
        }
    }

    private func finishInk() {
        defer {
            inkPage = nil
            inkPoints = []
            needsDisplay = true
        }
        guard let inkPage, inkPoints.count > 1 else { return }
        let path = NSBezierPath()
        path.move(to: inkPoints[0])
        for point in inkPoints.dropFirst() {
            path.line(to: point)
        }
        var bounds = CGRect(origin: inkPoints[0], size: .zero)
        for point in inkPoints {
            bounds = bounds.union(CGRect(origin: point, size: .zero))
        }
        session?.addInk(path: path, bounds: bounds, on: inkPage)
    }

    private func drawPlacedImages() {
        guard let session else { return }
        for placed in session.placedImages {
            guard let page = document?.page(at: placed.pageIndex), let image = NSImage(data: placed.item.imageData) else { continue }
            let rect = convert(placed.item.frame, from: page)
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX, yBy: rect.midY)
            transform.rotate(byDegrees: CGFloat(-placed.item.rotation))
            transform.translateX(by: -rect.midX, yBy: -rect.midY)
            transform.concat()
            let flip = NSAffineTransform()
            flip.translateX(by: rect.midX, yBy: rect.midY)
            flip.scaleX(by: placed.item.flippedHorizontally ? -1 : 1, yBy: placed.item.flippedVertically ? -1 : 1)
            flip.translateX(by: -rect.midX, yBy: -rect.midY)
            flip.concat()
            let faded = placed.item.wrap == "In Background" || placed.item.wrap == "Through"
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: faded ? 0.45 : 1)
            if !placed.item.caption.isEmpty {
                let caption = placed.item.caption as NSString
                caption.draw(at: CGPoint(x: rect.minX, y: rect.minY - 16), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.black
                ])
            }
            if croppingImageID == placed.id, let cropStart, let cropEnd {
                NSColor.white.setStroke()
                let crop = NSBezierPath(rect: CGRect(
                    x: min(cropStart.x, cropEnd.x),
                    y: min(cropStart.y, cropEnd.y),
                    width: abs(cropEnd.x - cropStart.x),
                    height: abs(cropEnd.y - cropStart.y)
                ))
                crop.lineWidth = 1
                crop.stroke()
            }
            if session.selectedImageID == placed.id {
                NSColor(calibratedRed: 52 / 255, green: 120 / 255, blue: 246 / 255, alpha: 1).setStroke()
                let outline = NSBezierPath(rect: rect)
                outline.lineWidth = 2
                outline.stroke()
                for handle in handleRects(in: rect) {
                    NSColor.white.setFill()
                    handle.fill()
                    let handlePath = NSBezierPath(rect: handle)
                    handlePath.lineWidth = 1
                    handlePath.stroke()
                }
                let rotate = NSBezierPath(ovalIn: CGRect(x: rect.midX - 6, y: rect.maxY + 10, width: 12, height: 12))
                NSColor.white.setFill()
                rotate.fill()
                rotate.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func handleRects(in rect: CGRect) -> [CGRect] {
        let points = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        return points.map { CGRect(x: $0.x - 5, y: $0.y - 5, width: 10, height: 10) }
    }

    /// Starts a note drag when the click lands on a note. A click that does not move still opens the note.
    private func beginNoteDrag(at point: CGPoint) -> Bool {
        guard let page = page(for: point, nearest: true) else { return false }
        let pagePoint = convert(point, to: page)
        guard let annotation = page.annotation(at: pagePoint) else { return false }
        let kind = annotation.type ?? ""
        guard kind == "Text" || kind == "/Text" else { return false }
        noteDrag = NoteDrag(
            annotation: annotation,
            page: page,
            grabOffset: CGPoint(x: pagePoint.x - annotation.bounds.origin.x, y: pagePoint.y - annotation.bounds.origin.y),
            startViewPoint: point
        )
        return true
    }

    private func continueNoteDrag(at point: CGPoint) {
        guard var drag = noteDrag else { return }
        let distance = hypot(point.x - drag.startViewPoint.x, point.y - drag.startViewPoint.y)
        guard drag.moved || distance > 3 else { return }
        drag.moved = true
        let targetPage = page(for: point, nearest: true) ?? drag.page
        if targetPage !== drag.page {
            drag.page.removeAnnotation(drag.annotation)
            targetPage.addAnnotation(drag.annotation)
            drag.page = targetPage
        }
        let pagePoint = convert(point, to: drag.page)
        var bounds = drag.annotation.bounds
        bounds.origin = CGPoint(
            x: pagePoint.x - drag.grabOffset.x,
            y: pagePoint.y - drag.grabOffset.y
        )
        drag.annotation.bounds = bounds
        noteDrag = drag
        needsDisplay = true
        session?.pdfView?.layoutDocumentView()
    }

    private func beginImageDrag(at point: CGPoint) -> Bool {
        guard let session else { return false }
        for placed in session.placedImages.reversed() {
            guard let page = document?.page(at: placed.pageIndex) else { continue }
            let rect = convert(placed.item.frame, from: page)
            let rotate = CGRect(x: rect.midX - 8, y: rect.maxY + 8, width: 16, height: 16)
            if session.selectedImageID == placed.id, rotate.contains(point) {
                imageDrag = ImageDrag(id: placed.id, start: placed.item, mode: .rotate, startPoint: point)
                return true
            }
            if session.selectedImageID == placed.id, let edge = hitEdge(point, in: rect) {
                imageDrag = ImageDrag(id: placed.id, start: placed.item, mode: .resize(edge), startPoint: point)
                return true
            }
            if rect.contains(point) {
                session.selectedImageID = placed.id
                imageDrag = ImageDrag(id: placed.id, start: placed.item, mode: .move, startPoint: point)
                needsDisplay = true
                return true
            }
        }
        return false
    }

    private func hitEdge(_ point: CGPoint, in rect: CGRect) -> ResizeEdge? {
        let handles: [(ResizeEdge, CGPoint)] = [
            (.bottomLeading, CGPoint(x: rect.minX, y: rect.minY)),
            (.bottom, CGPoint(x: rect.midX, y: rect.minY)),
            (.bottomTrailing, CGPoint(x: rect.maxX, y: rect.minY)),
            (.leading, CGPoint(x: rect.minX, y: rect.midY)),
            (.trailing, CGPoint(x: rect.maxX, y: rect.midY)),
            (.topLeading, CGPoint(x: rect.minX, y: rect.maxY)),
            (.top, CGPoint(x: rect.midX, y: rect.maxY)),
            (.topTrailing, CGPoint(x: rect.maxX, y: rect.maxY))
        ]
        return handles.first { hypot(point.x - $0.1.x, point.y - $0.1.y) <= 8 }?.0
    }

    private func continueImageDrag(at point: CGPoint) {
        guard let session, let drag = imageDrag,
              let index = session.placedImages.firstIndex(where: { $0.id == drag.id }),
              let page = document?.page(at: session.placedImages[index].pageIndex) else { return }
        let startView = convert(drag.start.frame, from: page)
        let dx = point.x - drag.startPoint.x
        let dy = point.y - drag.startPoint.y
        var frame = startView
        switch drag.mode {
        case .move:
            guard !drag.start.protectPosition else { return }
            frame.origin.x += dx
            frame.origin.y += dy
        case .rotate:
            let center = CGPoint(x: startView.midX, y: startView.midY)
            session.placedImages[index].item.rotation = atan2(point.x - center.x, point.y - center.y) * 180 / .pi
            needsDisplay = true
            return
        case .resize(let edge):
            guard !drag.start.protectSize else { return }
            frame = resized(startView, edge: edge, dx: dx, dy: dy)
        }
        let pageRect = convert(frame, to: page)
        session.placedImages[index].item.x = pageRect.origin.x
        session.placedImages[index].item.y = pageRect.origin.y
        session.placedImages[index].item.width = pageRect.width
        session.placedImages[index].item.height = pageRect.height
        needsDisplay = true
    }

    private func resized(_ rect: CGRect, edge: ResizeEdge, dx: CGFloat, dy: CGFloat) -> CGRect {
        var next = rect
        switch edge {
        case .leading, .topLeading, .bottomLeading:
            next.origin.x += dx
            next.size.width -= dx
        case .trailing, .topTrailing, .bottomTrailing:
            next.size.width += dx
        default:
            break
        }
        switch edge {
        case .bottom, .bottomLeading, .bottomTrailing:
            next.origin.y += dy
            next.size.height -= dy
        case .top, .topLeading, .topTrailing:
            next.size.height += dy
        default:
            break
        }
        next.size.width = max(28, next.size.width)
        next.size.height = max(28, next.size.height)
        return next
    }

    private func imageID(at point: CGPoint) -> UUID? {
        guard let session else { return nil }
        for placed in session.placedImages.reversed() {
            guard let page = document?.page(at: placed.pageIndex) else { continue }
            if convert(placed.item.frame, from: page).contains(point) {
                return placed.id
            }
        }
        return nil
    }

    private func finishCrop() {
        defer {
            croppingImageID = nil
            cropStart = nil
            cropEnd = nil
            needsDisplay = true
        }
        guard let id = croppingImageID,
              let cropStart,
              let cropEnd,
              let session,
              let index = session.placedImages.firstIndex(where: { $0.id == id }),
              let page = document?.page(at: session.placedImages[index].pageIndex) else { return }
        let viewRect = convert(session.placedImages[index].item.frame, from: page)
        let crop = CGRect(
            x: min(cropStart.x, cropEnd.x),
            y: min(cropStart.y, cropEnd.y),
            width: abs(cropEnd.x - cropStart.x),
            height: abs(cropEnd.y - cropStart.y)
        ).intersection(viewRect)
        guard crop.width > 4, crop.height > 4, viewRect.width > 0, viewRect.height > 0 else { return }
        let unit = CGRect(
            x: (crop.minX - viewRect.minX) / viewRect.width,
            y: (viewRect.maxY - crop.maxY) / viewRect.height,
            width: crop.width / viewRect.width,
            height: crop.height / viewRect.height
        )
        session.placedImages[index].item.crop(to: unit)
        let pageRect = convert(crop, to: page)
        session.placedImages[index].item.x = pageRect.origin.x
        session.placedImages[index].item.y = pageRect.origin.y
        session.placedImages[index].item.width = max(28, pageRect.width)
        session.placedImages[index].item.height = max(28, pageRect.height)
        session.isDirty = true
    }

    private func showImageMenu(for id: UUID, event: NSEvent) {
        guard let session, let index = session.placedImages.firstIndex(where: { $0.id == id }) else { return }
        imageMenuActions.removeAll()
        let menu = NSMenu()
        let item = session.placedImages[index].item
        addMenuItem(menu, "Cut") { [weak self] in self?.cutImage(id) }
        addMenuItem(menu, "Copy") { [weak self] in self?.copyImage(id) }
        addMenuItem(menu, "Paste", enabled: PlacedImageClipboard.item != nil) { [weak self] in self?.pasteImage() }
        addMenuItem(menu, "Delete") { [weak self] in self?.deleteImage(id) }
        menu.addItem(.separator())
        addMenuItem(menu, "Crop") { [weak self] in
            self?.croppingImageID = id
            self?.session?.selectedImageID = id
        }
        addMenuItem(menu, "Edit with External Tool") { [weak self] in self?.openImageExternally(id) }
        addMenuItem(menu, "Replace...") { [weak self] in self?.replaceImage(id) }
        addMenuItem(menu, "Compress...") { [weak self] in self?.updateImage(id) { $0.compress() } }
        let protect = NSMenu()
        addMenuItem(protect, "Position", checked: item.protectPosition) { [weak self] in
            self?.updateImage(id) { $0.protectPosition.toggle() }
        }
        addMenuItem(protect, "Size", checked: item.protectSize) { [weak self] in
            self?.updateImage(id) { $0.protectSize.toggle() }
        }
        let protectItem = NSMenuItem(title: "Protect", action: nil, keyEquivalent: "")
        protectItem.submenu = protect
        menu.addItem(protectItem)
        addMenuItem(menu, "Save...") { [weak self] in self?.saveImage(id) }
        menu.addItem(.separator())
        menu.addItem(choiceMenu(title: "Anchor", choices: ["To Page", "To Paragraph", "To Character", "As Character"], current: item.anchor) { [weak self] choice in
            self?.updateImage(id) { $0.anchor = choice }
        })
        let wrap = NSMenu()
        for choice in ["None", "Parallel", "Optimal", "Before", "After"] {
            addMenuItem(wrap, choice, checked: item.wrap == choice) { [weak self] in
                self?.updateImage(id) { $0.wrap = choice }
            }
        }
        wrap.addItem(.separator())
        for choice in ["Through", "In Background"] {
            addMenuItem(wrap, choice, checked: item.wrap == choice) { [weak self] in
                self?.updateImage(id) { $0.wrap = choice }
            }
        }
        wrap.addItem(.separator())
        addMenuItem(wrap, "Contour", checked: item.wrap == "Contour") { [weak self] in
            self?.updateImage(id) { $0.wrap = "Contour" }
        }
        addMenuItem(wrap, "Edit Contour...") { [weak self] in
            self?.updateImage(id) { $0.wrap = "Contour" }
        }
        let wrapItem = NSMenuItem(title: "Wrap", action: nil, keyEquivalent: "")
        wrapItem.submenu = wrap
        menu.addItem(wrapItem)
        let align = NSMenu()
        addMenuItem(align, "Left") { [weak self] in self?.alignImage(id, horizontal: 0) }
        addMenuItem(align, "Centered") { [weak self] in self?.alignImage(id, horizontal: 0.5) }
        addMenuItem(align, "Right") { [weak self] in self?.alignImage(id, horizontal: 1) }
        align.addItem(.separator())
        addMenuItem(align, "Top") { [weak self] in self?.alignImage(id, vertical: 1) }
        addMenuItem(align, "Center") { [weak self] in self?.alignImage(id, vertical: 0.5) }
        addMenuItem(align, "Bottom") { [weak self] in self?.alignImage(id, vertical: 0) }
        let alignItem = NSMenuItem(title: "Align Objects", action: nil, keyEquivalent: "")
        alignItem.submenu = align
        menu.addItem(alignItem)
        let arrange = NSMenu()
        addMenuItem(arrange, "Bring to Front") { [weak self] in self?.arrangeImage(id, "Bring to Front") }
        addMenuItem(arrange, "Bring Forward") { [weak self] in self?.arrangeImage(id, "Bring Forward") }
        addMenuItem(arrange, "Send Backward") { [weak self] in self?.arrangeImage(id, "Send Backward") }
        addMenuItem(arrange, "Send to Back") { [weak self] in self?.arrangeImage(id, "Send to Back") }
        let arrangeItem = NSMenuItem(title: "Arrange", action: nil, keyEquivalent: "")
        arrangeItem.submenu = arrange
        menu.addItem(arrangeItem)
        let rotate = NSMenu()
        addMenuItem(rotate, "Rotate 90° Left") { [weak self] in self?.updateImage(id) { $0.rotation -= 90 } }
        addMenuItem(rotate, "Rotate 90° Right") { [weak self] in self?.updateImage(id) { $0.rotation += 90 } }
        rotate.addItem(.separator())
        addMenuItem(rotate, "Flip Horizontally") { [weak self] in self?.updateImage(id) { $0.flippedHorizontally.toggle() } }
        addMenuItem(rotate, "Flip Vertically") { [weak self] in self?.updateImage(id) { $0.flippedVertically.toggle() } }
        let rotateItem = NSMenuItem(title: "Rotate or Flip", action: nil, keyEquivalent: "")
        rotateItem.submenu = rotate
        menu.addItem(rotateItem)
        menu.addItem(.separator())
        addMenuItem(menu, "Insert Caption...") { [weak self] in self?.captionImage(id) }
        addMenuItem(menu, "Properties...") { [weak self] in self?.showImageProperties(id) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func choiceMenu(title: String, choices: [String], current: String, apply: @escaping (String) -> Void) -> NSMenuItem {
        let submenu = NSMenu()
        for choice in choices {
            addMenuItem(submenu, choice, checked: current == choice) { apply(choice) }
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    private func addMenuItem(_ menu: NSMenu, _ title: String, enabled: Bool = true, checked: Bool = false, _ run: @escaping () -> Void) {
        let action = PDFImageMenuAction(run)
        imageMenuActions.append(action)
        let item = NSMenuItem(title: title, action: #selector(PDFImageMenuAction.invoke), keyEquivalent: "")
        item.target = action
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        menu.addItem(item)
    }

    private func updateImage(_ id: UUID, _ change: (inout PlacedImageItem) -> Void) {
        guard let session, let index = session.placedImages.firstIndex(where: { $0.id == id }) else { return }
        change(&session.placedImages[index].item)
        session.isDirty = true
        needsDisplay = true
    }

    private func copyImage(_ id: UUID) {
        PlacedImageClipboard.item = session?.placedImages.first(where: { $0.id == id })?.item
    }

    private func cutImage(_ id: UUID) {
        copyImage(id)
        deleteImage(id)
    }

    private func deleteImage(_ id: UUID) {
        session?.placedImages.removeAll { $0.id == id }
        if session?.selectedImageID == id { session?.selectedImageID = nil }
        session?.isDirty = true
        needsDisplay = true
    }

    private func pasteImage() {
        guard let session, var item = PlacedImageClipboard.item, let page = self.currentPage ?? document?.page(at: session.pageIndex), let document else { return }
        item.id = UUID()
        item.x += 16
        item.y -= 16
        let pageIndex = document.index(for: page)
        session.placedImages.append(PDFPlacedImage(id: item.id, pageIndex: pageIndex, item: item))
        session.selectedImageID = item.id
        session.isDirty = true
        needsDisplay = true
    }

    private func arrangeImage(_ id: UUID, _ command: String) {
        guard let session, let index = session.placedImages.firstIndex(where: { $0.id == id }) else { return }
        let placed = session.placedImages.remove(at: index)
        switch command {
        case "Bring to Front":
            session.placedImages.append(placed)
        case "Bring Forward":
            session.placedImages.insert(placed, at: min(index + 1, session.placedImages.count))
        case "Send Backward":
            session.placedImages.insert(placed, at: max(index - 1, 0))
        default:
            session.placedImages.insert(placed, at: 0)
        }
        session.isDirty = true
        needsDisplay = true
    }

    private func alignImage(_ id: UUID, horizontal: CGFloat? = nil, vertical: CGFloat? = nil) {
        guard let session, let index = session.placedImages.firstIndex(where: { $0.id == id }),
              !session.placedImages[index].item.protectPosition,
              let page = document?.page(at: session.placedImages[index].pageIndex) else { return }
        let bounds = page.bounds(for: .mediaBox)
        if let horizontal {
            session.placedImages[index].item.x = bounds.minX + (bounds.width - session.placedImages[index].item.width) * horizontal
        }
        if let vertical {
            session.placedImages[index].item.y = bounds.minY + (bounds.height - session.placedImages[index].item.height) * vertical
        }
        session.isDirty = true
        needsDisplay = true
    }

    private func openImageExternally(_ id: UUID) {
        guard let item = session?.placedImages.first(where: { $0.id == id })?.item,
              let rendered = item.renderedImage(),
              let data = rendered.tiffRepresentation else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DagoDesk-image-\(id.uuidString).tiff")
        try? data.write(to: url)
        NSWorkspace.shared.open(url)
    }

    private func replaceImage(_ id: UUID) {
        guard let url = PlacedImagePicker.choose(),
              let replacement = PlacedImageItem.load(url: url, at: .zero) else { return }
        updateImage(id) { $0.imageData = replacement.imageData }
    }

    private func saveImage(_ id: UUID) {
        guard let item = session?.placedImages.first(where: { $0.id == id })?.item,
              let rendered = item.renderedImage(),
              let tiff = rendered.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Image.png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url)
    }

    private func captionImage(_ id: UUID) {
        guard let item = session?.placedImages.first(where: { $0.id == id })?.item else { return }
        let alert = NSAlert()
        alert.messageText = "Insert Caption"
        let field = NSTextField(string: item.caption)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        updateImage(id) { $0.caption = field.stringValue }
    }

    private func showImageProperties(_ id: UUID) {
        guard let item = session?.placedImages.first(where: { $0.id == id })?.item else { return }
        let alert = NSAlert()
        alert.messageText = "Image Properties"
        alert.informativeText = "Width \(Int(item.width)), height \(Int(item.height)), rotation \(Int(item.rotation))°. Wrap: \(item.wrap). Anchor: \(item.anchor)."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Holds a PDF image menu action while the menu is open.
private final class PDFImageMenuAction: NSObject {
    private let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc func invoke() {
        run()
    }
}

/// Delete or Forward Delete asks the open PDF tab to delete the current page.
/// Typing in a text field keeps the key.
@MainActor
private enum PDFPageDeleteMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 51 || event.keyCode == 117, !event.isARepeat else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard flags.isEmpty else { return event }
            guard NSApp.modalWindow == nil else { return event }
            if textInputHasFocus() { return event }
            let workspace = UserDefaults.standard.string(forKey: "dagomail.workspace")
            guard workspace == "PDF" else { return event }
            NotificationCenter.default.post(name: .dagoMailPDFDeletePage, object: nil)
            return nil
        }
    }

    private static func textInputHasFocus() -> Bool {
        var responder: NSResponder? = NSApp.keyWindow?.firstResponder
        while let current = responder {
            if current is NSTextView || current is NSTextField || current is WKWebView {
                return true
            }
            responder = current.nextResponder
        }
        return false
    }
}
