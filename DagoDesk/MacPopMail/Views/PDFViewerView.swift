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
    @State private var confirmDeletePage = false
    @State private var pendingDeleteIndex: Int?
    @State private var pageDropTarget: Int?
    @State private var pageDropAtEnd = false
    @State private var sidebarFileDropTargeted = false
    @State private var sidebarDropZone: PDFSidebarDropZone?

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
            viewerBars
            documentArea
        }
        .background(appearance.windowBackground)
        .onAppear {
            if isWorkspaceVisible { session.editorWasShown = true }
            OfficeSaveFolder.shared.restore()
            session.restoreLastDocumentIfNeeded()
            if let url = session.fileURL {
                OfficeSaveFolder.shared.rememberFile(url)
            }
            PDFPageDeleteMonitor.install()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailPDFDeletePage)) { _ in
            guard isWorkspaceVisible, !session.isEditingBox else { return }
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
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible { session.editorWasShown = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { notification in
            session.noteFormEdit(from: notification.object)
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
    }

    /// File drops outside the page sidebar open new PDF tabs. The sidebar is left out of these areas.
    private var viewerBars: some View {
        VStack(spacing: 0) {
            chromeBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
            toolBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            PDFTabStore.shared.openDropped(providers)
        }
    }

    private var documentArea: some View {
        HStack(spacing: 0) {
            pageSidebar
            sidebarDivider
            documentCanvas
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var sidebarDivider: some View {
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
    }

    private var documentCanvas: some View {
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
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            PDFTabStore.shared.openDropped(providers)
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

            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "pdf.file",
                    entries: Self.pdfFileEntries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    pdfFileButton(id)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .defaultScrollAnchor(.trailing)

            pdfFileButton("pages")
            pdfFileButton("magnification")
            pdfFileButton("fit")
        }
        .buttonStyle(OfficeFolderTabButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("pdf.file", title: "PDF File Buttons", entries: Self.pdfFileEntries)
    }

    private static let pdfFileEntries = [
        ButtonBarEntry(id: "new", title: "New"),
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "export", title: "Export")
    ]

    private var pdfHasDocument: Bool { session.document != nil }

    @ViewBuilder
    private func pdfFileButton(_ id: String) -> some View {
        switch id {
        case "new":
            Button("New") { PDFTabStore.shared.addBlank() }
        case "open":
            Button("Open…") { PDFTabStore.shared.openFromPanel() }
        case "save":
            Button("Save") { session.save() }
                .disabled(!pdfHasDocument)
        case "saveAs":
            Button("Save As…") { session.saveAs() }
                .disabled(!pdfHasDocument)
        case "savePDF":
            Button("Save as PDF") { session.saveAsPDF() }
                .disabled(!pdfHasDocument)
        case "print":
            Button("Print") { session.printDocument() }
                .disabled(!pdfHasDocument)
                .help("Print this PDF")
        case "printAsPDF":
            Button("Print as PDF") { session.printAsPDF() }
                .disabled(!pdfHasDocument)
                .help("Print this PDF as a PDF")
        case "export":
            Menu("Export") {
                Button("Export to DagoDocs") { session.exportToWord() }
                Button("Export to DagoDigits") { session.exportToSpreadsheet() }
            }
            .menuStyle(.button)
            .buttonStyle(OfficeFolderTabButtonStyle())
            .disabled(!pdfHasDocument)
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
        case "magnification":
            PDFMagnificationControl(session: session)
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
        WrappingBarLayout(spacing: 8) {
            ButtonBarItems(bar: "pdf.tools", entries: Self.pdfToolEntries, spacing: 8, wraps: true) { id in
                pdfToolButton(id)
            }

            WrappingBarGap()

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
            Text("Drop a PDF onto the page sidebar, or choose Open. Once a PDF is open, drop more PDFs onto the page sidebar to add their pages at the end. Drag a page out of that sidebar to save a copy. Click a thumbnail to open that page, and drag a thumbnail to change its place. Highlight text, add a note or text, draw, fill form fields, right-click the page to add text or a note, drag a text box or note to move it, and click one to edit it in place.")
                .font(appearance.uiFont)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Open PDF…") { PDFTabStore.shared.openFromPanel() }
                .buttonStyle(EmulatorBarButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pageSidebar: some View {
        pageSidebarContent
            .frame(width: pdfSidebarWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .background(appearance.themeTemplate.chromeBackground)
            .overlay { sidebarDropHighlight }
            .onDrop(of: Self.sidebarDropTypes, isTargeted: sidebarTargetBinding(.sidebar)) { providers in
                finishSidebarDrop(providers, before: session.pageCount)
            }
            .overlay { sidebarDropCatcher }
    }

    private var pageSidebarContent: some View {
        Group {
            if pageSidebarExpanded {
                expandedPageSidebar
            } else {
                collapsedPageSidebar
            }
        }
    }

    @ViewBuilder
    private var sidebarDropHighlight: some View {
        if sidebarFileDropTargeted {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(appearance.mailboxIconColor.opacity(0.16))
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                if pageSidebarExpanded {
                    Text(session.document == nil ? "Open PDF" : "Add pages to the end")
                        .font(appearance.uiFontCaption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(appearance.themeTemplate.chromeBackground, in: Capsule())
                        .padding(10)
                }
            }
            .padding(4)
            .allowsHitTesting(false)
        }
    }

    private var sidebarDropCatcher: some View {
        PDFFileDropCatcher(
            ignorePageDrags: true,
            isEnabled: isWorkspaceVisible,
            onTargeted: { targeted in
                setSidebarFileDrop(.catcher, targeted: targeted)
            },
            onDrop: { urls in
                session.appendDroppedPDFURLs(urls)
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func setSidebarFileDrop(_ zone: PDFSidebarDropZone, targeted: Bool) {
        if targeted {
            sidebarDropZone = zone
            sidebarFileDropTargeted = true
            pageDropTarget = nil
            pageDropAtEnd = false
        } else if sidebarDropZone == zone {
            sidebarDropZone = nil
            sidebarFileDropTargeted = false
        }
    }

    private func sidebarTargetBinding(_ zone: PDFSidebarDropZone) -> Binding<Bool> {
        Binding(
            get: {
                if sidebarDropZone == zone { return true }
                switch zone {
                case .page(let index): return pageDropTarget == index
                case .end: return pageDropAtEnd
                case .sidebar, .catcher: return false
                }
            },
            set: { targeted in
                updateSidebarTarget(targeted, zone: zone)
            }
        )
    }

    private func finishSidebarDrop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        sidebarDropZone = nil
        sidebarFileDropTargeted = false
        pageDropTarget = nil
        pageDropAtEnd = false
        return handleSidebarDrop(providers, before: target)
    }

    private func updateSidebarTarget(_ targeted: Bool, zone: PDFSidebarDropZone) {
        switch zone {
        case .sidebar, .catcher:
            setSidebarFileDrop(zone, targeted: targeted && PDFSidebarDrag.isExternalFile())
        case .page(let index):
            if targeted, PDFSidebarDrag.isExternalFile() {
                setSidebarFileDrop(zone, targeted: true)
            } else if targeted {
                pageDropTarget = index
                pageDropAtEnd = false
            } else {
                setSidebarFileDrop(zone, targeted: false)
                if pageDropTarget == index { pageDropTarget = nil }
            }
        case .end:
            if targeted, PDFSidebarDrag.isExternalFile() {
                setSidebarFileDrop(zone, targeted: true)
            } else if targeted {
                pageDropAtEnd = true
            } else {
                setSidebarFileDrop(zone, targeted: false)
                pageDropAtEnd = false
            }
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
                    .font(appearance.sidebarTitleFont(.pdfPages, weight: .semibold))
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
    }

    private var expandedPageSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Pages")
                    .font(appearance.sidebarTitleFont(.pdfPages))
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
                    .font(appearance.sidebarListFont(.pdfPages, delta: -2))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(10)
                    .contentShape(Rectangle())
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(0..<session.pageCount, id: \.self) { index in
                            pageThumbnail(index)
                        }
                        Color.clear
                            .frame(height: 28)
                            .contentShape(Rectangle())
                            .overlay {
                                if pageDropAtEnd {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                                }
                            }
                            .onDrop(of: Self.sidebarDropTypes, isTargeted: sidebarTargetBinding(.end)) { providers in
                                finishSidebarDrop(providers, before: session.pageCount)
                            }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }

            SidebarColumnFontControls(appearance: appearance, column: .pdfPages)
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
                    .font(appearance.sidebarListFont(.pdfPages, delta: -2))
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
        .onDrop(of: Self.sidebarDropTypes, isTargeted: sidebarTargetBinding(.page(index))) { providers in
            finishSidebarDrop(providers, before: index)
        }
    }

    private static let pageDragPrefix = PDFSidebarDrag.pagePrefix
    private static let sidebarDropTypes: [UTType] = [.fileURL, .url, .pdf, .plainText, .utf8PlainText, .text]

    private static func pageDragPayload(_ index: Int) -> String {
        pageDragPrefix + String(index)
    }

    /// Reorders a dragged page at `target`. Dropped PDF files always go after the last page.
    private func handleSidebarDrop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        guard let provider = providers.first else { return false }
        let pasteboard = NSPasteboard(name: .drag)
        if let from = PDFSidebarDrag.pageIndex(on: pasteboard) {
            session.movePage(from: from, before: target)
            return true
        }
        if PDFSidebarDrag.isInternal(pasteboard) {
            reorderDroppedPage(provider, before: target)
            return true
        }
        guard providers.contains(where: { PDFViewerSession.canProvidePDF($0) }) else { return false }
        // The drag pasteboard keeps the dropped order and the sandbox access granted for this drop.
        let urls = PDFDroppedFiles.urls(from: pasteboard)
        let hasFileURL = providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if hasFileURL, !urls.isEmpty {
            session.appendDroppedPDFURLs(urls)
            return true
        }
        return session.appendDroppedPDFs(providers)
    }

    private func reorderDroppedPage(_ provider: NSItemProvider, before target: Int) {
        guard provider.canLoadObject(ofClass: NSString.self) else { return }
        let current = session
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, let from = PDFSidebarDrag.pageIndex(from: raw) else { return }
            DispatchQueue.main.async {
                current.movePage(from: from, before: target)
            }
        }
    }

    private func toolHelp(_ tool: PDFEditTool) -> String {
        switch tool {
        case .select: return "Select text, fill in form fields, drag a text box or note to move it, and click one to edit it in place"
        case .highlight: return "Select text to highlight it"
        case .underline: return "Select text to underline it"
        case .strike: return "Select text to strike it through"
        case .text: return "Click the page to place a text box and type in it"
        case .note: return "Click the page to place a note and type in it, or drag a note to move it"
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

    /// Opens in-memory pages as a new unsaved PDF in its own document tab and shows the PDF workspace.
    @discardableResult
    static func openNewDocument(_ data: Data, named name: String) -> Bool {
        guard PDFTabStore.shared.openNewDocument(data, named: name) else { return false }
        NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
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
final class PDFViewerSession: ObservableObject, OfficeClosableDocument {
    static var shared: PDFViewerSession { PDFTabStore.shared.active }

    @Published var document: PDFDocument?
    @Published var fileName = ""
    @Published var fileURL: URL?
    @Published var tool: PDFEditTool = .select {
        didSet {
            guard tool != oldValue else { return }
            finishBoxEditing()
            if tool == .text || tool == .note {
                setStatus(tool == .note ? "Click the page to place a note." : "Click the page to place a text box.", error: false)
            }
        }
    }
    @Published var pageIndex = 0
    @Published var pageCount = 0
    /// Bumps when pages are added, removed, rotated, or reordered so thumbnails redraw.
    @Published var pageRevision = 0
    @Published var isDirty = false
    @Published var statusMessage: String?
    @Published var statusIsError = false
    @Published var placedImages: [PDFPlacedImage] = []
    @Published var selectedImageID: UUID?
    /// PDF scale shown in the magnification control. 1 is 100%.
    @Published var magnification: CGFloat = 1
    private(set) var fitsPage = false

    weak var pdfView: PDFView?

    var isEditingBox: Bool { (pdfView as? EditingPDFView)?.isEditingBox == true }

    /// Keeps what was typed in an open text box or note and closes its editor.
    func finishBoxEditing(saveChange: Bool = true) {
        applyPendingBoxEdits()
        (pdfView as? EditingPDFView)?.finishBoxEditing(saveChange: saveChange)
    }

    /// Box edits that finished while the view was updating. They are applied before any close or save.
    func deferBoxEdit(_ apply: @escaping () -> Void) {
        pendingBoxEdits.append(apply)
        DispatchQueue.main.async { [weak self] in self?.applyPendingBoxEdits() }
    }

    private func applyPendingBoxEdits() {
        guard !pendingBoxEdits.isEmpty else { return }
        let pending = pendingBoxEdits
        pendingBoxEdits.removeAll()
        for apply in pending { apply() }
    }

    private var accessedURL: URL?
    /// In-memory PDFs whose pages were appended. Copied pages share their data with these documents.
    private var appendedSources: [PDFDocument] = []
    private var thumbnailCache: [Int: NSImage] = [:]
    private var thumbnailCacheRevision = -1
    private let bookmarkKey = "dagomail.pdf.bookmark"
    /// Form field values as they were when the user started filling the form or the PDF was last saved.
    private var savedFormValues: [ObjectIdentifier: String] = [:]
    /// True after the user clicks or types in this PDF. Until then, form values are not compared.
    private var formTouched = false
    private var endingFormEdit = false
    private var pendingBoxEdits: [() -> Void] = []
    var editorWasShown = false

    var pageLabel: String {
        guard pageCount > 0 else { return "No PDF" }
        return "\(pageIndex + 1) of \(pageCount)"
    }

    var canGoToPreviousPage: Bool { document != nil && pageIndex > 0 }
    var canGoToNextPage: Bool { document != nil && pageIndex + 1 < pageCount }
    var canDeletePage: Bool { document != nil && pageCount > 1 }

    func newBlankDocument() {
        guard OfficeClosePrompt.confirmClose(self) else { return }
        stopAccessing()
        appendedSources.removeAll()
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
        resetFormValues()
        tool = .select
        pdfView?.document = document
        resetMagnification()
        setStatus("New PDF.", error: false)
        refreshPageIndex()
    }

    /// Fills this empty session with unsaved pages that have no file yet.
    func loadNewDocument(_ data: Data, named name: String) -> Bool {
        guard document == nil, let loaded = PDFDocument(data: data), loaded.pageCount > 0 else { return false }
        document = loaded
        fileURL = nil
        fileName = name.lowercased().hasSuffix(".pdf") ? name : name + ".pdf"
        pageCount = loaded.pageCount
        pageIndex = 0
        pageRevision += 1
        thumbnailCache.removeAll()
        resetFormValues()
        tool = .select
        pdfView?.document = loaded
        resetMagnification()
        refreshPageIndex()
        editorWasShown = true
        isDirty = true
        setStatus("New PDF. Save it to keep it.", error: false)
        return true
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

    /// Adds the pages of dropped PDF files after the last page, in drop order.
    /// With no PDF open, the first dropped PDF is opened.
    func appendDroppedPDFURLs(_ urls: [URL]) {
        applyDroppedPDFs(urls.filter(\.isFileURL).map { PDFDropFile(url: $0) })
    }

    /// Loads every dropped PDF and adds their pages after the last page, in the order they were dropped.
    func appendDroppedPDFs(_ providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { Self.canProvidePDF($0) }
        guard !usable.isEmpty else { return false }
        let group = DispatchGroup()
        let ordered = PDFOrderedDrops(count: usable.count)
        for (index, provider) in usable.enumerated() {
            group.enter()
            Self.loadDroppedURL(from: provider) { url in
                if let url, url.isFileURL {
                    ordered.set(PDFDropFile(url: url), at: index)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            self.applyDroppedPDFs(ordered.files)
        }
        return true
    }

    nonisolated static func canProvidePDF(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
    }

    private func applyDroppedPDFs(_ files: [PDFDropFile]) {
        finishBoxEditing()
        var seen = Set<String>()
        let pdfs = files.filter { file in
            file.isPDF && seen.insert(file.url.standardizedFileURL.path).inserted
        }
        guard !pdfs.isEmpty else {
            setStatus("Drop a PDF file into the page sidebar.", error: true)
            return
        }
        var failed: [String] = []
        var firstAdded: Int?
        var addedPages = 0
        var addedFrom: [String] = []
        let showBar = TransferStatusController.showsImport(fileCount: pdfs.count)
        if showBar {
            TransferStatus.beginImport(
                title: "Importing PDFs…",
                detail: TransferStatusController.count(pdfs.count, "file"),
                fraction: 0
            )
        }
        for (index, file) in pdfs.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Importing \(file.url.lastPathComponent)…",
                    detail: "\(index + 1) of \(pdfs.count)",
                    done: index,
                    total: pdfs.count
                )
            }
            let name = file.url.lastPathComponent
            if document == nil {
                open(url: file.url)
                if document == nil { failed.append(name) }
                continue
            }
            guard let document else { continue }
            guard let data = file.data, let incoming = PDFDocument(data: data),
                  !incoming.isLocked, incoming.pageCount > 0 else {
                failed.append(name)
                continue
            }
            let start = document.pageCount
            var count = 0
            for index in 0..<incoming.pageCount {
                guard let page = incoming.page(at: index), let copy = page.copy() as? PDFPage else { continue }
                document.insert(copy, at: document.pageCount)
                count += 1
            }
            guard count > 0 else {
                failed.append(name)
                continue
            }
            appendedSources.append(incoming)
            if firstAdded == nil { firstAdded = start }
            addedPages += count
            addedFrom.append(name)
        }
        let failure = failed.isEmpty ? nil : "Could not add \(failed.joined(separator: ", "))."
        guard let firstAdded, let document else {
            if let failure { setStatus(failure, error: true) }
            if showBar {
                TransferStatus.fail("Couldn’t import PDFs", detail: failure ?? "No PDF pages were added.")
            }
            return
        }
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        PDFBoxMarks.hideNotes(in: document)
        reloadPDFView(showing: firstAdded)
        refreshPageIndex()
        if pdfView == nil { pageIndex = firstAdded }
        setStatus(nil, error: false)
        markDirtyAndSave()
        if isDirty, statusIsError { return }
        if let failure {
            setStatus(failure, error: true)
            if showBar { TransferStatus.fail("Imported PDFs with some errors", detail: failure) }
        } else {
            let source = addedFrom.count == 1 ? addedFrom[0] : "\(addedFrom.count) PDFs"
            let message = "Added \(addedPages) page\(addedPages == 1 ? "" : "s") from \(source)."
            setStatus(message, error: false)
            if showBar { TransferStatus.succeed(message) }
        }
    }

    private func reloadPDFView(showing index: Int) {
        guard let pdfView, let document else { return }
        let autoScales = pdfView.autoScales
        let scale = pdfView.scaleFactor
        pdfView.document = nil
        pdfView.document = document
        pdfView.autoScales = autoScales
        if !autoScales { pdfView.scaleFactor = scale }
        pdfView.layoutDocumentView()
        if let page = document.page(at: index) {
            pdfView.go(to: page)
        }
    }

    nonisolated private static func loadDroppedURL(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        let box = PDFDropProviderBox(provider)
        let identifiers = [UTType.fileURL.identifier, UTType.url.identifier]
        if let identifier = identifiers.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                if let url = fileURL(from: item), url.isFileURL {
                    completion(url)
                } else {
                    loadDroppedPDFFile(from: box.provider, completion: completion)
                }
            }
            return
        }
        if provider.canLoadObject(ofClass: NSURL.self) {
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                if let url = object as? URL, url.isFileURL {
                    completion(url)
                } else {
                    loadDroppedPDFFile(from: box.provider, completion: completion)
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

    nonisolated private static func loadDroppedPDFFile(from provider: NSItemProvider, completion: @escaping (URL?) -> Void) {
        guard provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) else {
            loadDroppedURLString(from: provider, completion: completion)
            return
        }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
            completion(url.flatMap { copyDroppedPDF($0) })
        }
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
        let url = temporaryPagePDF(at: index)
        if let url {
            registerPDFFile(url, on: provider)
        }
        PDFSidebarDrag.begin(page: index, file: url)
        return provider
    }

    /// Drag provider for the open PDF, so it can be dragged out of the page sidebar.
    func pdfDragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let url = temporaryDocumentPDF()
        if let url {
            registerPDFFile(url, on: provider)
        }
        PDFSidebarDrag.begin(page: nil, file: url)
        return provider
    }

    func open(url: URL) {
        guard OfficeClosePrompt.confirmClose(self) else { return }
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
        PDFBoxMarks.hideNotes(in: loaded)
        appendedSources.removeAll()
        document = loaded
        fileURL = url
        fileName = url.lastPathComponent
        OfficeSaveFolder.shared.rememberFile(url)
        pageCount = loaded.pageCount
        pageIndex = 0
        pageRevision += 1
        thumbnailCache.removeAll()
        isDirty = false
        resetFormValues()
        tool = .select
        placedImages = []
        selectedImageID = nil
        pdfView?.document = loaded
        resetMagnification()
        rememberBookmark(for: url)
        setStatus(nil, error: false)
        refreshPageIndex()
    }

    var closePromptName: String { fileName.isEmpty ? "Untitled PDF" : fileName }
    var closeSaveError: String? { statusMessage }
    var hasUnsavedChanges: Bool { document != nil && isDirty }

    /// Finishes a form field still being edited and notices form values that changed.
    func prepareForClose() {
        guard document != nil else { return }
        finishBoxEditing()
        guard editorWasShown, formTouched else { return }
        if let pdfView, let window = pdfView.window,
           let responder = window.firstResponder as? NSView,
           responder is NSTextView || responder is NSControl,
           responder.isDescendant(of: pdfView) {
            endingFormEdit = true
            window.makeFirstResponder(nil)
            endingFormEdit = false
        }
        noticeFormChanges()
    }

    func discardUnsavedChanges() {
        finishBoxEditing(saveChange: false)
        isDirty = false
        resetFormValues()
    }

    private func resetFormValues() {
        formTouched = false
        savedFormValues = [:]
    }

    /// Called before the user clicks or types in the visible PDF.
    func userWillTouchForm() {
        guard document != nil, editorWasShown, !formTouched else { return }
        savedFormValues = formValues()
        formTouched = !savedFormValues.isEmpty
    }

    private func noticeFormChanges() {
        guard formTouched else { return }
        let current = formValues()
        let changed = savedFormValues.contains { key, value in
            guard let now = current[key] else { return false }
            return now != value
        }
        guard changed else { return }
        savedFormValues = current
        markDirtyAndSave()
    }

    /// Stops the next empty PDF workspace from reopening a PDF the user closed.
    func forgetBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    private func formValues() -> [ObjectIdentifier: String] {
        guard let document else { return [:] }
        var values: [ObjectIdentifier: String] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where PDFBoxMarks.kind(of: annotation) == "Widget" {
                let value: String
                switch annotation.widgetFieldType {
                case .button:
                    guard annotation.widgetControlType != .pushButtonControl else { continue }
                    value = annotation.buttonWidgetState == .onState ? "on" : "off"
                default:
                    value = (annotation.widgetStringValue ?? "")
                        .replacingOccurrences(of: "\r\n", with: "\n")
                        .replacingOccurrences(of: "\r", with: "\n")
                }
                values[ObjectIdentifier(annotation)] = value
            }
        }
        return values
    }

    /// Only a PDF that already has a lasting file saves itself after an edit.
    private var canAutosave: Bool {
        guard let fileURL, !OfficeSaveFolder.isTemporary(fileURL) else { return false }
        guard let folder = OfficeSaveFolder.shared.folderURL else { return true }
        return !OfficeSaveFolder.isTemporary(folder)
    }

    func save() {
        guard let document else { return }
        let suggested = fileName.isEmpty ? "Document.pdf" : (fileName.lowercased().hasSuffix(".pdf") ? fileName : fileName + ".pdf")
        guard let chosen = OfficeSaveFolder.shared.saveURL(fileURL: fileURL, suggestedName: suggested) else {
            guard OfficeSaveFolder.shared.chooseFolder() != nil else { return }
            save()
            return
        }
        guard let url = OfficeSaveFolder.shared.lastingSaveURL(chosen, suggestedName: suggested) else { return }
        guard write(document, to: url) else { return }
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

    /// Saves this tab into `folder`. Overwrites a file of the same name; otherwise asks for the name.
    func saveIntoFolder(_ folder: URL) {
        guard let document else { return }
        finishBoxEditing()
        let suggested = fileName.isEmpty ? "Document.pdf" : (fileName.lowercased().hasSuffix(".pdf") ? fileName : fileName + ".pdf")
        let untitled = fileURL == nil || fileName.isEmpty || fileName == "Untitled PDF"
        let destination = folder.appendingPathComponent(suggested)
        if !untitled, FileManager.default.fileExists(atPath: destination.path) {
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            guard write(document, to: destination) else { return }
            if fileURL != destination {
                stopAccessing()
                if destination.startAccessingSecurityScopedResource() {
                    accessedURL = destination
                }
                fileURL = destination
                fileName = destination.lastPathComponent
                rememberBookmark(for: destination)
            }
            OfficeSaveFolder.shared.noteSaved(destination)
            return
        }
        DocumentTabSaveDrag.shared.end()
        saveAs(folder: folder)
    }

    /// Saves the PDF text as a Word document and opens it in Word.
    @MainActor
    func exportToWord() {
        guard document != nil else { return }
        finishBoxEditing()
        let stem = ((fileName as NSString).deletingPathExtension)
        let suggested = (stem.isEmpty ? "Document" : stem) + ".rtf"
        let text = extractedText()
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .rtf,
            message: "Export this PDF to DagoDocs"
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
        finishBoxEditing()
        let stem = ((fileName as NSString).deletingPathExtension)
        let suggested = (stem.isEmpty ? "Document" : stem) + ".csv"
        let rows = OfficeExport.rows(fromText: extractedText())
        OfficeExport.saveAndOpen(
            suggestedName: suggested,
            contentType: .commaSeparatedText,
            message: "Export this PDF to DagoDigits"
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

    /// Saves a PDF copy of the open document and opens that copy in the PDF viewer.
    func saveAsPDF() {
        writePDFCopy(panelMessage: "Save this PDF as a PDF")
    }

    /// Asks where to save the printed PDF, then opens that PDF.
    func printAsPDF() {
        writePDFCopy(panelMessage: "Print this PDF as a PDF")
    }

    private func writePDFCopy(panelMessage: String) {
        guard let document else { return }
        finishBoxEditing()
        let stem = ((fileName as NSString).deletingPathExtension)
        let suggested = (stem.isEmpty ? "Document" : stem) + ".pdf"
        OfficePDFExport.saveAndOpen(suggestedName: suggested, message: panelMessage) { url in
            let wrote = writeCopy(document, to: url)
            setStatus(wrote ? "Saved \(url.lastPathComponent)." : "Could not save \(url.lastPathComponent).", error: !wrote)
            return wrote
        }
    }

    /// Writes the current PDF, including placed pictures, without changing this tab's file.
    private func writeCopy(_ document: PDFDocument, to url: URL) -> Bool {
        finishBoxEditing(saveChange: false)
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return PDFBoxMarks.revealingNotes(in: document) { () -> Bool in
            if placedImages.isEmpty {
                return document.write(to: url)
            }
            guard let data = document.dataRepresentation(), let copy = PDFDocument(data: data) else { return false }
            stampPlacedImages(onto: copy)
            return copy.write(to: url)
        }
    }

    func saveAs(folder: URL? = nil) {
        guard let document else { return }
        finishBoxEditing(saveChange: false)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = fileName.isEmpty ? "Document.pdf" : fileName
        panel.canCreateDirectories = true
        OfficeSaveFolder.shared.prepareSavePanel(panel, folder: folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        TransferStatus.beginExport(title: "Saving PDF…", detail: url.lastPathComponent, fraction: nil)
        guard write(document, to: url) else {
            TransferStatus.fail("Couldn’t save PDF", detail: url.lastPathComponent)
            return
        }
        TransferStatus.succeed("Saved \(url.lastPathComponent)")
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

    /// Prints the open PDF, including edits that are not saved yet.
    func printDocument() {
        guard let document else { return }
        finishBoxEditing()
        let printable = PDFBoxMarks.revealingNotes(in: document) { () -> PDFDocument? in
            guard let data = document.dataRepresentation(), let copy = PDFDocument(data: data) else { return nil }
            if !placedImages.isEmpty {
                stampPlacedImages(onto: copy)
            }
            return copy
        }
        guard let printable else {
            setStatus("Could not print this PDF.", error: true)
            return
        }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        guard let operation = printable.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true) else {
            setStatus("Could not print this PDF.", error: true)
            return
        }
        operation.jobTitle = fileName.isEmpty ? "PDF" : fileName
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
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
        finishBoxEditing()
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
        fitsPage = false
        magnification = min(max(value, Self.minMagnification), Self.maxMagnification)
        if let pdfView { applyMagnification(to: pdfView) }
    }

    func fitPage() {
        fitsPage = true
        if let pdfView { applyMagnification(to: pdfView) }
    }

    private func resetMagnification() {
        fitsPage = false
        magnification = 1
        if let pdfView { applyMagnification(to: pdfView) }
    }

    /// Gives a PDF view this document's magnification.
    func applyMagnification(to view: PDFView) {
        let target = magnification
        let fitting = fitsPage
        view.minScaleFactor = Self.minMagnification
        view.maxScaleFactor = Self.maxMagnification
        view.autoScales = fitting
        if !fitting, view.scaleFactor != target { view.scaleFactor = target }
        (view as? EditingPDFView)?.refreshNoteIcons()
        if fitting {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let view else { return }
                self?.syncMagnification(from: view)
            }
        }
    }

    /// Follows pinch zooming, Fit, and the PDF context menu's zoom items.
    func syncMagnification(from view: PDFView) {
        guard view === pdfView, view.document != nil, view.document === document else { return }
        fitsPage = view.autoScales
        let scale = view.scaleFactor
        guard scale.isFinite, scale > 0, abs(scale - magnification) > 0.0005 else { return }
        magnification = scale
    }

    func rotateCurrentPage() {
        guard let page = currentPage else { return }
        finishBoxEditing()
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
        finishBoxEditing()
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
        var added = false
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
                added = true
            }
        }
        guard added else { return }
        pdfView.clearSelection()
        markDirtyAndSave()
        setStatus("\(tool.title) added.", error: false)
    }

    /// Records a change to a text box or note once its editor closes or a drag ends.
    func boxWasChanged(_ message: String, saveChange: Bool = true) {
        pageRevision += 1
        thumbnailCache.removeAll()
        if saveChange {
            markDirtyAndSave()
        } else {
            isDirty = true
        }
        setStatus(message, error: false)
    }

    func recordBoxEdit(_ message: String?, wasDirty: Bool, saveChange: Bool) {
        if let message {
            boxWasChanged(message, saveChange: saveChange)
        } else if isDirty != wasDirty {
            isDirty = wasDirty
        }
    }

    func deleteBox(_ annotation: PDFAnnotation, on page: PDFPage) {
        finishBoxEditing()
        let isNote = PDFBoxMarks.isNote(annotation)
        if let popup = annotation.popup, page.annotations.contains(where: { $0 === popup }) {
            page.removeAnnotation(popup)
        }
        page.removeAnnotation(annotation)
        if let pdfView { PDFBoxMarks.redraw(page, in: pdfView) }
        boxWasChanged(isNote ? "Note deleted." : "Text deleted.")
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
        guard !endingFormEdit, formTouched, let pdfView, let view = object as? NSView else { return }
        guard view === pdfView || view.isDescendant(of: pdfView) else { return }
        let owner = document
        DispatchQueue.main.async { [weak self] in
            guard let self, self.document === owner else { return }
            self.noticeFormChanges()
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

    @discardableResult
    private func write(_ document: PDFDocument, to url: URL) -> Bool {
        finishBoxEditing(saveChange: false)
        let alreadyHolding = accessedURL?.standardizedFileURL == url.standardizedFileURL
        let started = alreadyHolding ? false : url.startAccessingSecurityScopedResource()
        let wrote = PDFBoxMarks.revealingNotes(in: document) { () -> Bool in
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
            return target.write(to: url)
        }
        if let pdfView, pdfView.document === document {
            for page in pdfView.visiblePages where page.annotations.contains(where: PDFBoxMarks.isNote) {
                PDFBoxMarks.redraw(page, in: pdfView)
            }
        }
        if started { url.stopAccessingSecurityScopedResource() }
        if wrote {
            if !placedImages.isEmpty {
                stampPlacedImages(onto: document)
                placedImages = []
                selectedImageID = nil
                pageRevision += 1
                if let pdfView {
                    pdfView.document = document
                    applyMagnification(to: pdfView)
                }
            }
            isDirty = false
            resetFormValues()
            setStatus("Saved \(url.lastPathComponent).", error: false)
        } else {
            isDirty = true
            setStatus("Could not save \(url.lastPathComponent).", error: true)
        }
        return wrote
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
        if canAutosave {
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

    private func temporaryPagePDF(at index: Int) -> URL? {
        finishBoxEditing()
        guard let page = document?.page(at: index) else { return nil }
        let copied = PDFBoxMarks.revealingNotes(on: page) { page.copy() as? PDFPage }
        guard let copy = copied else { return nil }
        let outgoing = PDFDocument()
        outgoing.insert(copy, at: 0)
        let stem = (fileName as NSString).deletingPathExtension
        let name = "\(stem.isEmpty ? "Page" : stem) page \(index + 1).pdf"
        return writeTemporaryPDF(outgoing, named: name)
    }

    private func temporaryDocumentPDF() -> URL? {
        guard let document else { return nil }
        finishBoxEditing()
        if !isDirty, let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        let name = fileName.isEmpty ? "Document.pdf" : fileName
        return PDFBoxMarks.revealingNotes(in: document) { writeTemporaryPDF(document, named: name) }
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

/// Minus, an editable percentage, and plus for the PDF scale.
private struct PDFMagnificationControl: View {
    @ObservedObject var session: PDFViewerSession
    @State private var draft = "100"
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 6) {
            zoomOutButton
            percentField
            zoomInButton
        }
        .disabled(session.document == nil)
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
        .disabled(session.magnification <= PDFViewerSession.minMagnification + 0.001)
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
        .disabled(session.magnification >= PDFViewerSession.maxMagnification - 0.001)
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
                .accessibilityLabel("PDF magnification percent")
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
        if session.document != nil, let value = Double(cleaned), value.isFinite, value > 0,
           value != Double(session.magnificationPercent) {
            session.setMagnification(CGFloat(value / 100))
        }
        showCurrent()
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
        view.autoScales = false
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
        view.roundsPageCorners = true
        view.session = session
        session.pdfView = view
        view.isHidden = !isActive
        if isActive { session.editorWasShown = true }
        view.watchFormInput()
        view.document = session.document
        session.applyMagnification(to: view)
        context.coordinator.observe(view)
        return view
    }

    func updateNSView(_ view: EditingPDFView, context: Context) {
        view.session = session
        context.coordinator.session = session
        session.pdfView = view
        if isActive { session.editorWasShown = true }
        if view.document !== session.document {
            view.finishBoxEditing(deferred: true)
            view.document = session.document
            session.applyMagnification(to: view)
        }
        if view.isHidden == isActive {
            if !isActive { view.finishBoxEditing(deferred: true) }
            view.isHidden = !isActive
        }
        view.needsDisplay = true
        view.refreshNoteIcons()
        view.refreshPageCornerMasks()
    }

    static func dismantleNSView(_ view: EditingPDFView, coordinator: Coordinator) {
        view.stopWatchingFormInput()
        view.finishBoxEditing(deferred: true)
        view.stopWatchingScroll()
        coordinator.stop()
        if view.session?.pdfView === view {
            view.session?.pdfView = nil
        }
    }

    final class Coordinator {
        var session: PDFViewerSession
        private var observer: NSObjectProtocol?
        private var scaleObserver: NSObjectProtocol?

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
            scaleObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewScaleChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                Task { @MainActor in
                    guard let view else { return }
                    self?.session.syncMagnification(from: view)
                }
            }
        }

        func stop() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
            if let scaleObserver {
                NotificationCenter.default.removeObserver(scaleObserver)
            }
            scaleObserver = nil
        }
    }
}

/// A dropped file read into memory while its security-scoped access is held.
private final class PDFDropFile: @unchecked Sendable {
    let url: URL
    let data: Data?
    private let accessed: Bool

    init(url: URL) {
        self.url = url
        accessed = url.startAccessingSecurityScopedResource()
        data = Self.read(url)
    }

    deinit {
        if accessed { url.stopAccessingSecurityScopedResource() }
    }

    var isPDF: Bool {
        if PDFOpening.looksLikePDF(url) { return true }
        guard let data else { return false }
        return data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
    }

    private static func read(_ url: URL) -> Data? {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return nil
        }
        if !PDFOpening.looksLikePDF(url), !PDFOpening.isPDFFile(url) {
            return nil
        }
        if let data = try? Data(contentsOf: url) {
            return data
        }
        guard let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return nil }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        let scoped = resolved.startAccessingSecurityScopedResource()
        defer {
            if scoped { resolved.stopAccessingSecurityScopedResource() }
        }
        return try? Data(contentsOf: resolved)
    }
}

/// Keeps asynchronously loaded drops in the order their providers arrived.
private final class PDFOrderedDrops: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [PDFDropFile?]

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    func set(_ file: PDFDropFile, at index: Int) {
        lock.lock()
        slots[index] = file
        lock.unlock()
    }

    var files: [PDFDropFile] {
        lock.lock()
        defer { lock.unlock() }
        return slots.compactMap { $0 }
    }
}

private enum PDFSidebarDropZone: Equatable {
    case sidebar
    case catcher
    case page(Int)
    case end
}

/// Recognizes drags that started in the page sidebar, which also carry a PDF file.
private enum PDFSidebarDrag {
    static let pagePrefix = "dagomail.pdf.page:"

    private struct Started {
        var page: Int?
        var path: String?
        var changeCount: Int
        var time: TimeInterval
    }

    private static var started: Started?
    private static var monitor: Any?

    static func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
            started = nil
            return event
        }
    }

    static func begin(page: Int?, file: URL?) {
        watch()
        let time = ProcessInfo.processInfo.systemUptime
        started = Started(
            page: page,
            path: file?.standardizedFileURL.path,
            changeCount: NSPasteboard(name: .drag).changeCount,
            time: time
        )
        // SwiftUI fills the drag pasteboard after it takes the provider.
        let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
            guard var current = started, current.time == time else { return }
            current.changeCount = NSPasteboard(name: .drag).changeCount
            started = current
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    static func isInternal(_ pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> Bool {
        if payloadIndex(on: pasteboard) != nil { return true }
        return matching(pasteboard) != nil
    }

    static func isExternalFile() -> Bool {
        let pasteboard = NSPasteboard(name: .drag)
        return !isInternal(pasteboard) && PDFDroppedFiles.canAccept(pasteboard)
    }

    static func pageIndex(on pasteboard: NSPasteboard) -> Int? {
        payloadIndex(on: pasteboard) ?? matching(pasteboard)?.page
    }

    static func pageIndex(from raw: String) -> Int? {
        guard raw.hasPrefix(pagePrefix) else { return nil }
        return Int(raw.dropFirst(pagePrefix.count))
    }

    private static func matching(_ pasteboard: NSPasteboard) -> Started? {
        let urls = PDFDroppedFiles.urls(from: pasteboard)
        guard var current = started else { return nil }
        if current.page != nil, let path = current.path,
           urls.contains(where: { $0.standardizedFileURL.path == path }) {
            return current
        }
        let count = pasteboard.changeCount
        if count == current.changeCount { return current }
        guard ProcessInfo.processInfo.systemUptime - current.time < 1 else {
            started = nil
            return nil
        }
        current.changeCount = count
        started = current
        return current
    }

    private static func payloadIndex(on pasteboard: NSPasteboard) -> Int? {
        let types: [NSPasteboard.PasteboardType] = [
            .string,
            NSPasteboard.PasteboardType(UTType.plainText.identifier),
            NSPasteboard.PasteboardType(UTType.text.identifier)
        ]
        for item in pasteboard.pasteboardItems ?? [] {
            for type in types where item.types.contains(type) {
                if let raw = item.string(forType: type), let index = pageIndex(from: raw) {
                    return index
                }
            }
        }
        return nil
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

    static func containsPDF(_ pasteboard: NSPasteboard) -> Bool {
        let files = urls(from: pasteboard)
        guard !files.isEmpty else { return false }
        if files.contains(where: { PDFOpening.looksLikePDF($0) }) { return true }
        return (pasteboard.types ?? []).contains(NSPasteboard.PasteboardType(UTType.pdf.identifier))
    }
}

/// Takes a Finder file drag before PDFKit or the page list can refuse it. Clicks still reach the view underneath.
private struct PDFFileDropCatcher: NSViewRepresentable {
    var ignorePageDrags: Bool
    var isEnabled: Bool = true
    var onTargeted: (Bool) -> Void
    var onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> PDFFileDropView {
        let view = PDFFileDropView()
        configure(view)
        return view
    }

    func updateNSView(_ view: PDFFileDropView, context: Context) {
        configure(view)
    }

    private func configure(_ view: PDFFileDropView) {
        view.isSidebar = ignorePageDrags
        view.isEnabled = isEnabled
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

private final class PDFFileDropView: NSView {
    var isSidebar = false
    var isEnabled = true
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard isSidebar else { return }
        registerForDraggedTypes(PDFDroppedFiles.draggedTypes)
        EmulatorROMDrop.startWatchingDrags()
        PDFSidebarDrag.watch()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, acceptsCurrentDrag else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = accepts(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
        if isSidebar { EmulatorROMDrop.noteDragFinished() }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        accepts(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        guard isEnabled else { return false }
        let urls = PDFDroppedFiles.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func accepts(_ pasteboard: NSPasteboard) -> Bool {
        guard isEnabled else { return false }
        guard isSidebar else { return PDFDroppedFiles.canAccept(pasteboard) }
        return !PDFSidebarDrag.isInternal(pasteboard) && PDFDroppedFiles.containsPDF(pasteboard)
    }

    private var acceptsCurrentDrag: Bool {
        if isSidebar {
            // A drag from Finder does not arrive as a mouse-dragged event in this app.
            return EmulatorROMDrop.isFileDragActive && accepts(NSPasteboard(name: .drag))
        }
        guard NSEvent.pressedMouseButtons & 1 != 0 else { return false }
        guard let type = NSApp.currentEvent?.type else { return false }
        switch type {
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            break
        default:
            return false
        }
        return PDFDroppedFiles.canAccept(NSPasteboard(name: .drag))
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
private final class EditingPDFView: PDFView, PDFBoxEditorHost {
    weak var session: PDFViewerSession?
    var roundsPageCorners = false
    private var cornerMasks: [PageCornerMaskView] = []
    private var inkPage: PDFPage?
    private var inkPoints: [CGPoint] = []
    private var imageDrag: ImageDrag?
    private var noteDrag: NoteDrag?
    private var boxEditor: PDFBoxEditor?
    private var boxLayer: PDFBoxEditorLayer?
    private let iconLayer = PDFNoteIconLayer(frame: .zero)
    private var scrollObservers: [NSObjectProtocol] = []
    private weak var observedClip: NSClipView?
    private var positioningOverlays = false
    private var syncsMagnification = false
    private var boxClickMonitor: Any?
    private var boxMenuActions: [PDFImageMenuAction] = []
    private var pendingPlacement: (tool: PDFEditTool, point: CGPoint)?
    private var swallowsMouseUp = false
    private var imageMenuActions: [PDFImageMenuAction] = []
    private var formInputMonitor: Any?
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
        /// View point where the drag started, relative to the mark's top-left corner.
        var grabOffset: CGPoint
        var startViewPoint: CGPoint
        var moved = false
    }

    /// Notices clicks and typing in the PDF, which PDFKit's inner views otherwise keep to themselves.
    func watchFormInput() {
        guard formInputMonitor == nil else { return }
        formInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            self?.noteFormInput(event)
            return event
        }
    }

    func stopWatchingFormInput() {
        if let formInputMonitor { NSEvent.removeMonitor(formInputMonitor) }
        formInputMonitor = nil
    }

    private func noteFormInput(_ event: NSEvent) {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor, NSApp.modalWindow == nil,
              let session, session.pdfView === self else { return }
        if event.type == .keyDown {
            // Quitting or closing with a shortcut is not form input, but pasting is.
            let closes = event.modifierFlags.contains(.command) && (event.keyCode == 12 || event.keyCode == 13)
            guard !closes,
                  let responder = window.firstResponder as? NSView, responder.isDescendant(of: self) else { return }
        } else {
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        }
        session.userWillTouchForm()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let session, session.pdfView === self, document === session.document {
            session.applyMagnification(to: self)
        }
    }

    override func layout() {
        super.layout()
        watchScrolling()
        refreshPageCornerMasks()
        positionOverlays()
    }

    private func watchScrolling() {
        if iconLayer.pdfView == nil {
            iconLayer.pdfView = self
            iconLayer.frame = bounds
            addSubview(iconLayer, positioned: .above, relativeTo: nil)
            let center = NotificationCenter.default
            for name: Notification.Name in [.PDFViewScaleChanged, .PDFViewPageChanged, .PDFViewDocumentChanged, .PDFViewVisiblePagesChanged] {
                scrollObservers.append(center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.watchScrolling()
                        self?.viewportChanged()
                    }
                })
            }
        }
        guard let clip = documentView?.enclosingScrollView?.contentView, clip !== observedClip else { return }
        observedClip = clip
        clip.postsBoundsChangedNotifications = true
        scrollObservers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewportChanged() }
        })
        if let documentView {
            documentView.postsFrameChangedNotifications = true
            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: documentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.viewportChanged() }
            })
        }
    }

    private func viewportChanged() {
        positionOverlays()
        guard let session, abs(session.magnification - scaleFactor) > 0.0005, !syncsMagnification else { return }
        syncsMagnification = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.syncsMagnification = false
            self.session?.syncMagnification(from: self)
            self.positionOverlays()
        }
    }

    func refreshNoteIcons() {
        watchScrolling()
        positionOverlays()
    }

    func stopWatchingScroll() {
        for observer in scrollObservers { NotificationCenter.default.removeObserver(observer) }
        scrollObservers.removeAll()
        observedClip = nil
        iconLayer.pdfView = nil
        iconLayer.removeFromSuperview()
    }

    private func positionOverlays() {
        guard !positioningOverlays else { return }
        positioningOverlays = true
        defer { positioningOverlays = false }
        if iconLayer.frame != bounds { iconLayer.frame = bounds }
        if document != nil {
            for page in visiblePages {
                var changed = false
                for annotation in page.annotations where PDFBoxMarks.isNote(annotation) && annotation.shouldDisplay {
                    PDFBoxMarks.hide(annotation)
                    if !annotation.shouldDisplay { changed = true }
                }
                if changed { annotationsChanged(on: page) }
            }
        }
        iconLayer.needsDisplay = true
        positionBoxEditor()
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
            if iconLayer.superview === self {
                addSubview(mask, positioned: .below, relativeTo: iconLayer)
            } else {
                addSubview(mask, positioned: .above, relativeTo: nil)
            }
        }
    }

    /// Sends context clicks and clicks meant for text boxes and notes here, instead of to PDFKit's inner views.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let found = super.hitTest(point)
        guard let hit = found, hit !== self, let event = NSApp.currentEvent else { return found }
        if let boxLayer, hit.isDescendant(of: boxLayer) { return hit }
        if hit is NSScroller { return hit }
        let local = convert(point, from: superview)
        switch event.type {
        case .rightMouseDown:
            if hit is NSTextView || hit is NSTextField { return hit }
            return self
        case .leftMouseDown:
            if event.modifierFlags.contains(.control) {
                return hit is NSTextView || hit is NSTextField ? hit : self
            }
            if boxEditor != nil || session?.tool == .text || session?.tool == .note { return self }
            if session?.tool != .draw, mark(at: local) != nil { return self }
            return hit
        default:
            return hit
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        finishBoxEditing()
        if let id = imageID(at: point) {
            session?.selectedImageID = id
            needsDisplay = true
            showImageMenu(for: id, event: event)
            return
        }
        if let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event)
        let point = convert(event.locationInWindow, from: nil)
        let hit = mark(at: point)
        guard document != nil, let page = page(for: point, nearest: false) ?? hit?.page else { return base }
        let menu = base ?? NSMenu()
        let tag = 0x44_44_42
        for item in menu.items where item.tag == tag { menu.removeItem(item) }
        boxMenuActions.removeAll()
        var added: [NSMenuItem] = []
        func add(_ title: String, _ run: @escaping () -> Void) {
            let boxed = PDFImageMenuRun(run)
            let action = PDFImageMenuAction {
                DispatchQueue.main.async {
                    boxed.run()
                }
            }
            boxMenuActions.append(action)
            let item = NSMenuItem(title: title, action: #selector(PDFImageMenuAction.invoke), keyEquivalent: "")
            item.target = action
            item.tag = tag
            added.append(item)
        }

        let pagePoint = convert(point, to: page)
        if let hit {
            let annotation = hit.annotation
            let markPage = hit.page
            let name = PDFBoxMarks.isNote(annotation) ? "Note" : "Text"
            add("Edit \(name)") { [weak self] in self?.editBox(annotation, on: markPage, isNew: false) }
            add("Delete \(name)") { [weak self] in self?.session?.deleteBox(annotation, on: markPage) }
            let separator = NSMenuItem.separator()
            separator.tag = tag
            added.append(separator)
        }
        add("Add Text") { [weak self] in self?.placeBox(.text, on: page, at: pagePoint) }
        add("Add Note") { [weak self] in self?.placeBox(.note, on: page, at: pagePoint) }
        if !menu.items.isEmpty {
            let separator = NSMenuItem.separator()
            separator.tag = tag
            added.append(separator)
        }
        for (index, item) in added.enumerated() {
            menu.insertItem(item, at: index)
        }
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pendingPlacement = nil
        swallowsMouseUp = false
        if event.modifierFlags.contains(.control), croppingImageID == nil {
            swallowsMouseUp = true
            rightMouseDown(with: event)
            return
        }
        if boxEditor != nil {
            finishBoxEditing()
            swallowsMouseUp = true
            return
        }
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
        if session?.tool != .draw, beginNoteDrag(at: point) { return }
        switch session?.tool {
        case .text, .note:
            if let tool = session?.tool, page(for: point, nearest: false) != nil {
                pendingPlacement = (tool, point)
            }
            swallowsMouseUp = true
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
        if swallowsMouseUp { return }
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
        if swallowsMouseUp {
            swallowsMouseUp = false
            if let placement = pendingPlacement, let page = page(for: placement.point, nearest: false) {
                pendingPlacement = nil
                placeBox(placement.tool, on: page, at: convert(placement.point, to: page))
            }
            pendingPlacement = nil
            return
        }
        if croppingImageID != nil {
            finishCrop()
            return
        }
        if let drag = imageDrag {
            imageDrag = nil
            if let current = session?.placedImages.first(where: { $0.id == drag.id })?.item, current != drag.start {
                session?.isDirty = true
            }
            return
        }
        if let drag = noteDrag {
            noteDrag = nil
            NSCursor.arrow.set()
            if drag.moved {
                session?.boxWasChanged(PDFBoxMarks.isNote(drag.annotation) ? "Note moved." : "Text moved.")
            } else {
                editBox(drag.annotation, on: drag.page, isNew: false)
            }
            return
        }
        switch session?.tool {
        case .draw:
            finishInk()
        case .text, .note:
            break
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

    /// The text box or note under `point`. A small note icon gets a little extra room to click.
    private func mark(at point: CGPoint) -> (annotation: PDFAnnotation, page: PDFPage)? {
        guard let page = page(for: point, nearest: true) else { return nil }
        let annotations = page.annotations
        for annotation in annotations.reversed() where PDFBoxMarks.isNote(annotation) && PDFBoxMarks.isShown(annotation) {
            if markFrame(annotation, on: page).insetBy(dx: -4, dy: -4).contains(point) { return (annotation, page) }
        }
        for annotation in annotations.reversed() where PDFBoxMarks.isText(annotation) {
            if convert(annotation.bounds, from: page).contains(point) { return (annotation, page) }
        }
        return nil
    }

    /// Where a text box or note icon is drawn in this view.
    private func markFrame(_ annotation: PDFAnnotation, on page: PDFPage) -> CGRect {
        let rect = convert(PDFBoxMarks.visibleRect(for: annotation), from: page)
        return PDFBoxMarks.isNote(annotation) ? PDFBoxMarks.iconFrame(at: rect) : rect
    }

    /// Starts a drag on a text box or note. A click that does not move opens it for editing.
    private func beginNoteDrag(at point: CGPoint) -> Bool {
        guard let hit = mark(at: point) else { return false }
        let rect = markFrame(hit.annotation, on: hit.page)
        noteDrag = NoteDrag(
            annotation: hit.annotation,
            page: hit.page,
            grabOffset: CGPoint(x: point.x - rect.minX, y: point.y - rect.maxY),
            startViewPoint: point
        )
        return true
    }

    private func continueNoteDrag(at point: CGPoint) {
        guard var drag = noteDrag else { return }
        let distance = hypot(point.x - drag.startViewPoint.x, point.y - drag.startViewPoint.y)
        guard drag.moved || distance > 3 else { return }
        drag.moved = true
        NSCursor.closedHand.set()
        let targetPage = page(for: point, nearest: true) ?? drag.page
        if targetPage !== drag.page {
            drag.page.removeAnnotation(drag.annotation)
            PDFBoxMarks.redraw(drag.page, in: self)
            targetPage.addAnnotation(drag.annotation)
            drag.page = targetPage
        }
        moveMark(drag.annotation, on: drag.page, topLeft: CGPoint(x: point.x - drag.grabOffset.x, y: point.y - drag.grabOffset.y))
        noteDrag = drag
    }

    /// Puts the top-left corner of a mark at `topLeft`, keeping it on its page.
    private func moveMark(_ annotation: PDFAnnotation, on page: PDFPage, topLeft: CGPoint) {
        let anchor = convert(PDFBoxMarks.visibleRect(for: annotation), from: page)
        let shown = PDFBoxMarks.isNote(annotation) ? PDFBoxMarks.iconFrame(at: anchor).size : anchor.size
        let pageView = convert(page.bounds(for: displayBox), from: page)
        let placed = PDFBoxMarks.clamp(CGRect(x: topLeft.x, y: topLeft.y - shown.height, width: shown.width, height: shown.height), in: pageView)
        let viewRect = CGRect(x: placed.minX, y: placed.maxY - anchor.height, width: anchor.width, height: anchor.height)
        PDFBoxMarks.move(annotation, toVisible: convert(viewRect, to: page))
        PDFBoxMarks.redraw(page, in: self)
    }

    var isEditingBox: Bool { boxEditor != nil }

    private func placeBox(_ tool: PDFEditTool, on page: PDFPage, at pagePoint: CGPoint) {
        guard let document, page.document === document else { return }
        finishBoxEditing()
        if session?.tool == .text || session?.tool == .note { session?.tool = .select }
        let point = convert(pagePoint, from: page)
        let scale = max(0.1, scaleFactor)
        let area = page.bounds(for: displayBox)
        let pageView = convert(area, from: page)
        let annotation: PDFAnnotation
        if tool == .note {
            let side = PDFBoxMarks.noteIconSide
            let icon = PDFBoxMarks.clamp(CGRect(x: point.x, y: point.y - side, width: side, height: side), in: pageView)
            let viewRect = CGRect(x: icon.minX, y: icon.maxY - side * scale, width: side * scale, height: side * scale)
            annotation = PDFAnnotation(bounds: convert(viewRect, to: page), forType: .text, withProperties: nil)
            annotation.color = NSColor.systemYellow
            annotation.iconType = .note
            let anchorRect = PDFBoxMarks.iconRect(for: annotation)
            annotation.bounds = CGRect(x: anchorRect.minX, y: anchorRect.maxY - 20, width: 20, height: 20)
            PDFBoxMarks.hide(annotation)
        } else {
            let width = min(PDFBoxMarks.textWidth * scale, pageView.width)
            let height = 22 * scale
            let viewRect = PDFBoxMarks.clamp(CGRect(x: point.x, y: point.y - height, width: width, height: height), in: pageView)
            annotation = PDFAnnotation(bounds: convert(viewRect, to: page), forType: .freeText, withProperties: nil)
            annotation.font = NSFont.systemFont(ofSize: PDFBoxMarks.textFontSize)
            annotation.fontColor = .black
            annotation.color = .clear
            let border = PDFBorder()
            border.lineWidth = 0
            annotation.border = border
        }
        annotation.contents = ""
        page.addAnnotation(annotation)
        PDFBoxMarks.redraw(page, in: self)
        editBox(annotation, on: page, isNew: true)
    }

    private func editBox(_ annotation: PDFAnnotation, on page: PDFPage, isNew: Bool) {
        guard let session, let document, page.document === document else { return }
        session.finishBoxEditing()
        guard page.annotations.contains(where: { $0 === annotation }) else { return }
        if !isNew { clearSelection() }
        let editor = PDFBoxEditor(annotation: annotation, page: page, isNew: isNew, wasDirty: session.isDirty)
        editor.host = self
        boxEditor = editor
        let holder = PDFBoxEditorLayer(frame: bounds)
        addSubview(holder, positioned: .above, relativeTo: nil)
        holder.addSubview(editor)
        boxLayer = holder
        positionBoxEditor()
        watchBoxEditor()
        editor.focus()
        DispatchQueue.main.async { [weak self, weak editor] in
            guard let self, let editor, self.boxEditor === editor else { return }
            editor.focus()
        }
    }

    private func watchBoxEditor() {
        watchScrolling()
        boxClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let editor = self.boxEditor, let window = self.window else { return }
                guard event.window === window else { return }
                let inside = editor.bounds.contains(editor.convert(event.locationInWindow, from: nil))
                let onView = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                if !inside && !onView { self.finishBoxEditing() }
            }
            return event
        }
    }

    private func positionBoxEditor() {
        guard let editor = boxEditor else { return }
        if let boxLayer, boxLayer.frame != bounds { boxLayer.frame = bounds }
        let anchor = markFrame(editor.annotation, on: editor.page)
        let base = boxLayer?.convert(anchor, from: self) ?? anchor
        if editor.isNote {
            let content = CGRect(x: base.minX, y: base.maxY - 120, width: 220, height: 120)
            editor.place(PDFBoxEditor.outerFrame(around: content), scale: 1)
        } else {
            editor.place(PDFBoxEditor.outerFrame(around: base), scale: scaleFactor)
        }
    }

    func boxEditorTextChanged(_ editor: PDFBoxEditor) {
        guard boxEditor === editor, let session else { return }
        editor.annotation.contents = editor.text
        if !editor.isNote { fitTextBox(editor) }
        PDFBoxMarks.redraw(editor.page, in: self)
        let changed = editor.textChanged || editor.moved
        let dirty = editor.wasDirty || (changed && !(editor.isNew && editor.isEmpty))
        if session.isDirty != dirty { session.isDirty = dirty }
    }

    /// Grows or shrinks a text box downward so its words fit.
    private func fitTextBox(_ editor: PDFBoxEditor) {
        let scale = max(0.1, scaleFactor)
        var rect = convert(editor.annotation.bounds, from: editor.page)
        let pageView = convert(editor.page.bounds(for: displayBox), from: editor.page)
        let line = (editor.pageFont.pointSize + 8) * scale
        var wanted = max(line, editor.neededTextHeight + 6 * scale)
        if !editor.isNew {
            wanted = max(wanted, convert(editor.originalBounds, from: editor.page).height)
        }
        wanted = min(wanted, pageView.height)
        guard abs(wanted - rect.height) > 0.5 else { return }
        rect.origin.y = rect.maxY - wanted
        rect.size.height = wanted
        editor.annotation.bounds = convert(PDFBoxMarks.clamp(rect, in: pageView), to: editor.page)
        positionBoxEditor()
    }

    func boxEditorDragged(_ editor: PDFBoxEditor, by delta: CGPoint) {
        guard boxEditor === editor else { return }
        let rect = markFrame(editor.annotation, on: editor.page)
        let dy = isFlipped ? -delta.y : delta.y
        moveMark(editor.annotation, on: editor.page, topLeft: CGPoint(x: rect.minX + delta.x, y: rect.maxY + dy))
        editor.moved = editor.annotation.bounds != editor.originalBounds
        positionBoxEditor()
        if editor.moved, !editor.isEmpty, session?.isDirty == false { session?.isDirty = true }
    }

    func boxEditorDragEnded(_ editor: PDFBoxEditor) {
        guard boxEditor === editor else { return }
        positionBoxEditor()
    }

    func boxEditorWantsToFinish(_ editor: PDFBoxEditor) {
        guard boxEditor === editor else { return }
        finishBoxEditing()
    }

    func finishBoxEditing(saveChange: Bool = true, deferred: Bool = false) {
        guard let editor = boxEditor else { return }
        boxEditor = nil
        if let boxClickMonitor { NSEvent.removeMonitor(boxClickMonitor) }
        boxClickMonitor = nil

        let name = editor.isNote ? "Note" : "Text"
        let annotation = editor.annotation
        let page = editor.page
        let text = editor.text
        let empty = editor.isEmpty
        let edited = editor.textChanged
        let moved = editor.moved
        editor.close()
        boxLayer?.removeFromSuperview()
        boxLayer = nil

        var message: String?
        if empty, editor.isNew || edited {
            if let popup = annotation.popup, page.annotations.contains(where: { $0 === popup }) {
                page.removeAnnotation(popup)
            }
            page.removeAnnotation(annotation)
            if !editor.isNew { message = "\(name) deleted." }
        } else {
            if edited { annotation.contents = text }
            if !edited, !editor.isNew, Self.boxText(annotation.contents) != Self.boxText(editor.originalText) {
                annotation.contents = editor.originalText
            }
            if edited || moved || editor.isNew { annotation.modificationDate = Date() }
            if editor.isNew {
                message = "\(name) added."
            } else if edited {
                message = "\(name) updated."
            } else if moved {
                message = "\(name) moved."
            }
        }
        PDFBoxMarks.redraw(page, in: self)

        guard let session else { return }
        let result = message
        let wasDirty = editor.wasDirty
        if deferred {
            let owner = document
            session.deferBoxEdit { [weak session] in
                guard let session, session.document === owner else { return }
                session.recordBoxEdit(result, wasDirty: wasDirty, saveChange: saveChange)
            }
        } else {
            session.recordBoxEdit(result, wasDirty: wasDirty, saveChange: saveChange)
        }
    }

    private static func boxText(_ text: String?) -> String {
        (text ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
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

/// Menu callbacks are not Sendable. The delayed main-queue hop can still run the action it started from.
private final class PDFImageMenuRun: @unchecked Sendable {
    let run: () -> Void
    init(_ run: @escaping () -> Void) {
        self.run = run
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
