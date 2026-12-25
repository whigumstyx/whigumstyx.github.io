import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Rich-text word processor with a standard editing toolbar.
struct WordProcessorView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = WordProcessorSession()
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            fileBar
            Divider().overlay(appearance.themeTemplate.hairline)
            formatBar
            Divider().overlay(appearance.themeTemplate.hairline)
            ZStack {
                WordTextView(session: session, isActive: isWorkspaceVisible)
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            session.openDropped(providers)
        }
        .onAppear { openPendingWord() }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenWordFile)) { note in
            if openPendingWord() { return }
            guard let path = note.userInfo?["path"] as? String else { return }
            if session.fileURL?.path == path { return }
            session.open(url: URL(fileURLWithPath: path))
        }
    }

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
            Button("New") { session.newDocument() }
            Button("Open…") { session.openFromPanel() }
            Button("Save") { session.save() }
                .disabled(!session.isDirty && session.fileURL != nil)
            Button("Save As…") { session.saveAs() }
            Button("Save as PDF") { session.saveAsPDF() }
            Menu("Export") {
                Button("Export to PDF") { session.saveAsPDF() }
                Button("Export to Spreadsheet") { session.exportToSpreadsheet() }
            }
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

    private var formatBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                toolButton("arrow.uturn.backward", "Undo") { session.undo() }
                toolButton("arrow.uturn.forward", "Redo") { session.redo() }
                Divider().frame(height: 18)
                Picker("Font", selection: $session.fontName) {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .frame(width: 150)
                .onChange(of: session.fontName) { _, name in
                    session.applyFont(name)
                }
                Picker("Size", selection: $session.fontSize) {
                    ForEach([10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36], id: \.self) { size in
                        Text("\(size)").tag(CGFloat(size))
                    }
                }
                .frame(width: 64)
                .onChange(of: session.fontSize) { _, size in
                    session.applyFontSize(size)
                }
                Divider().frame(height: 18)
                toolButton("bold", "Bold") { session.toggleTrait(.boldFontMask) }
                toolButton("italic", "Italic") { session.toggleTrait(.italicFontMask) }
                toolButton("underline", "Underline") { session.toggleUnderline() }
                toolButton("strikethrough", "Strikethrough") { session.toggleStrike() }
                Divider().frame(height: 18)
                toolButton("text.alignleft", "Align left") { session.align(.left) }
                toolButton("text.aligncenter", "Align center") { session.align(.center) }
                toolButton("text.alignright", "Align right") { session.align(.right) }
                toolButton("text.justify", "Justify") { session.align(.justified) }
                Divider().frame(height: 18)
                toolButton("list.bullet", "Bulleted list") { session.toggleList(ordered: false) }
                toolButton("list.number", "Numbered list") { session.toggleList(ordered: true) }
                ColorPicker("Text color", selection: $session.textColor, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 36)
                    .onChange(of: session.textColor) { _, color in
                        session.applyTextColor(NSColor(color))
                    }
                    .help("Text color")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(appearance.themeTemplate.chromeBackground)
    }

    @discardableResult
    private func openPendingWord() -> Bool {
        guard let url = OfficeOpenRequest.shared.take(for: .word) else { return false }
        session.open(url: url)
        return true
    }

    private func toolButton(_ image: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 24)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

@MainActor
final class WordProcessorSession: ObservableObject {
    @Published var fileName = "Untitled"
    @Published var fileURL: URL?
    @Published var isDirty = false
    @Published var status: String?
    @Published var statusIsError = false
    @Published var fontName = "System"
    @Published var fontSize: CGFloat = 14
    @Published var textColor = Color.primary
    @Published var revision = 0

    weak var textView: NSTextView?
    private var accessedURL: URL?
    private var applying = false
    private var pendingText: NSAttributedString?

    func attach(_ textView: NSTextView) {
        self.textView = textView
        if let pendingText {
            applying = true
            textView.textStorage?.setAttributedString(pendingText)
            applying = false
            self.pendingText = nil
        } else if textView.string.isEmpty {
            textView.font = NSFont.systemFont(ofSize: 14)
        }
    }

    func noteEdit() {
        guard !applying else { return }
        isDirty = true
    }

    func newDocument() {
        if isDirty { save() }
        stopAccessing()
        applying = true
        pendingText = nil
        textView?.string = ""
        textView?.font = NSFont.systemFont(ofSize: 14)
        applying = false
        fileURL = nil
        fileName = "Untitled"
        isDirty = false
        status = nil
        revision += 1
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
        if isDirty { save() }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        do {
            let attributed = try Self.readDocument(url)
            applying = true
            if let textView {
                textView.textStorage?.setAttributedString(attributed)
                pendingText = nil
            } else {
                pendingText = attributed
            }
            applying = false
            if accessed { accessedURL = url }
            fileURL = url
            fileName = url.lastPathComponent
            isDirty = false
            setStatus("Opened \(url.lastPathComponent).", error: false)
            revision += 1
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
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.rtf, .plainText]
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "Document.rtf"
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

    private func write(to url: URL) {
        guard let textView, let storage = textView.textStorage else { return }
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
            if started { url.stopAccessingSecurityScopedResource() }
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
        } catch {
            setStatus("Could not save \(url.lastPathComponent).", error: true)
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
        let textView = NSTextView()
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.usesFindBar = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textContainerInset = NSSize(width: 18, height: 16)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.delegate = context.coordinator
        scroll.documentView = textView
        session.attach(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.session = session
        if let textView = scroll.documentView as? NSTextView {
            session.attach(textView)
            textView.isHidden = !isActive
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var session: WordProcessorSession

        init(session: WordProcessorSession) {
            self.session = session
        }

        func textDidChange(_ notification: Notification) {
            Task { @MainActor in
                session.noteEdit()
            }
        }
    }
}
