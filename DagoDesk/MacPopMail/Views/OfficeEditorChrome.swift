import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// The command toolbar under the formatting toolbar, with an arrow that folds it away.
struct OfficeCollapsibleToolbar<Content: View>: View {
    @AppStorage private var expanded: Bool
    @ViewBuilder var content: () -> Content
    @EnvironmentObject private var appearance: AppearanceSettings

    init(storageKey: String, @ViewBuilder content: @escaping () -> Content) {
        _expanded = AppStorage(wrappedValue: true, storageKey)
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if expanded {
                Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                HStack(alignment: .top, spacing: 0) {
                    content()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    arrow
                        .padding(.top, 6)
                        .padding(.trailing, 8)
                }
            } else {
                Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text("Commands")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                    arrow
                }
                .padding(.trailing, 8)
                .padding(.vertical, 2)
            }
        }
    }

    private var arrow: some View {
        let label = expanded ? "Collapse command toolbar" : "Expand command toolbar"
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
        } label: {
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 12, weight: .bold))
                .frame(width: 26, height: expanded ? 30 : 20)
        }
        .buttonStyle(OfficeToolbarButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// One choice in a Save As format picker.
struct OfficeSaveFormat: Equatable {
    var ext: String
    var title: String
    var note: String
    /// Exports write a copy and leave the open document where it is.
    var isExport = false

    var label: String { "\(title) (.\(ext))" }

    var contentType: UTType {
        switch ext {
        case "rtf": return .rtf
        case "txt": return .plainText
        case "html": return .html
        case "pdf": return .pdf
        case "csv": return .commaSeparatedText
        case "tsv": return .tabSeparatedText
        case "epub": return .epub
        default: return UTType(filenameExtension: ext) ?? .data
        }
    }

    static let word: [OfficeSaveFormat] = [
        OfficeSaveFormat(ext: "docx", title: "Word Document", note: "Keeps text formatting, tables, headers, and footers."),
        OfficeSaveFormat(ext: "doc", title: "Word 97-2004 Document", note: "Keeps text formatting. Headers and footers stay with DagoDocs."),
        OfficeSaveFormat(ext: "odt", title: "OpenDocument Text", note: "Keeps text formatting, headers, and footers."),
        OfficeSaveFormat(ext: "rtf", title: "Rich Text Format", note: "Keeps the whole DagoDocs document inside the file."),
        OfficeSaveFormat(ext: "rtfd", title: "Rich Text with Attachments", note: "Keeps text formatting and pictures."),
        OfficeSaveFormat(ext: "txt", title: "Plain Text", note: "Saves the text only."),
        OfficeSaveFormat(ext: "pdf", title: "PDF", note: "Exports the printed pages as a copy.", isExport: true),
        OfficeSaveFormat(ext: "html", title: "Web Page", note: "Keeps text formatting, pictures, header, and footer."),
        OfficeSaveFormat(ext: "md", title: "Markdown", note: "Keeps headings, emphasis, lists, and links."),
        OfficeSaveFormat(ext: "epub", title: "EPUB eBook", note: "Exports an eBook copy.", isExport: true)
    ]

    static let sheet: [OfficeSaveFormat] = [
        OfficeSaveFormat(ext: "dagosheet", title: "DagoDigits Workbook", note: "Keeps everything in the workbook."),
        OfficeSaveFormat(ext: "xlsx", title: "Excel Workbook", note: "Keeps sheets, formulas, cell formatting, headers, and footers."),
        OfficeSaveFormat(ext: "xls", title: "Excel 97-2003 Workbook", note: "Keeps sheets, values, and cell formatting."),
        OfficeSaveFormat(ext: "ods", title: "OpenDocument Spreadsheet", note: "Keeps sheets, values, cell formatting, headers, and footers."),
        OfficeSaveFormat(ext: "csv", title: "Comma-Separated Values", note: "Saves the values of the current sheet."),
        OfficeSaveFormat(ext: "tsv", title: "Tab-Separated Values", note: "Saves the values of the current sheet."),
        OfficeSaveFormat(ext: "pdf", title: "PDF", note: "Exports the printed pages as a copy.", isExport: true),
        OfficeSaveFormat(ext: "html", title: "Web Page", note: "Exports the workbook as a web page copy.", isExport: true)
    ]

    static func match(_ ext: String, in formats: [OfficeSaveFormat]) -> OfficeSaveFormat? {
        let lower = ext.lowercased()
        let alias = ["htm": "html", "markdown": "md", "tab": "tsv", "text": "txt"][lower] ?? lower
        return formats.first { $0.ext == alias }
    }
}

/// Save As panel with a format picker under the file name.
@MainActor
final class OfficeSaveAsPanel: NSObject, NSOpenSavePanelDelegate {
    /// Folder shown in the last successful Save As panel. That URL can carry the sandbox grant for the directory.
    static var lastDirectoryURL: URL?
    private let panel = NSSavePanel()
    private let formats: [OfficeSaveFormat]
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let note = NSTextField(wrappingLabelWithString: "")
    private var capturedDirectoryURL: URL?
    private var capturedDirectoryBookmark: Data?

    private init(formats: [OfficeSaveFormat]) {
        self.formats = formats
        super.init()
    }

    /// Remembers the folder while the Save As panel still has it, including a security-scoped bookmark when macOS allows one.
    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) {
        guard let url else { return }
        capturedDirectoryURL = url
        let started = url.startAccessingSecurityScopedResource()
        capturedDirectoryBookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        if started { url.stopAccessingSecurityScopedResource() }
    }

    static func run(suggestedName: String, formats: [OfficeSaveFormat], fallback: String, folder: URL? = nil) -> (url: URL, format: OfficeSaveFormat)? {
        let picker = OfficeSaveAsPanel(formats: formats)
        return picker.present(suggestedName: suggestedName, fallback: fallback, folder: folder)
    }

    private var chosen: OfficeSaveFormat {
        formats[max(0, min(popup.indexOfSelectedItem, formats.count - 1))]
    }

    private func present(suggestedName: String, fallback: String, folder: URL? = nil) -> (url: URL, format: OfficeSaveFormat)? {
        let name = suggestedName as NSString
        let initial = OfficeSaveFormat.match(name.pathExtension, in: formats)
            ?? OfficeSaveFormat.match(fallback, in: formats) ?? formats[0]
        let stem = name.pathExtension.isEmpty ? suggestedName : name.deletingPathExtension

        for format in formats { popup.addItem(withTitle: format.label) }
        popup.selectItem(at: formats.firstIndex(of: initial) ?? 0)
        popup.target = self
        popup.action = #selector(formatChanged)
        popup.setAccessibilityLabel("File Format")

        let label = NSTextField(labelWithString: "File Format:")
        note.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 340
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.spacing = 8
        let stack = NSStackView(views: [row, note])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        note.alignment = .center
        stack.frame = NSRect(x: 0, y: 0, width: 420, height: 70)

        panel.canCreateDirectories = true
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.accessoryView = stack
        panel.message = "Choose a file format and a place to save"
        panel.delegate = self
        OfficeSaveFolder.shared.prepareSavePanel(panel, documents: true, folder: folder)
        apply(initial, stem: stem.isEmpty ? "Untitled" : stem)

        guard panel.runModal() == .OK, var url = panel.url else { return nil }
        let format = chosen
        if url.pathExtension.lowercased() != format.ext {
            url = url.appendingPathExtension(format.ext)
        }
        let directory = capturedDirectoryURL ?? panel.directoryURL ?? url.deletingLastPathComponent()
        var resolvedDirectory = directory
        if let bookmark = capturedDirectoryBookmark {
            var stale = false
            if let scoped = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
                resolvedDirectory = scoped
            }
        }
        OfficeSaveAsPanel.lastDirectoryURL = resolvedDirectory
        return (url, format)
    }

    @objc private func formatChanged() {
        var stem = panel.nameFieldStringValue
        let ext = (stem as NSString).pathExtension
        if OfficeSaveFormat.match(ext, in: formats) != nil {
            stem = (stem as NSString).deletingPathExtension
        }
        apply(chosen, stem: stem.isEmpty ? "Untitled" : stem)
    }

    private func apply(_ format: OfficeSaveFormat, stem: String) {
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = stem + "." + format.ext
        note.stringValue = format.note
    }
}

enum OfficeXML {
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                let v = scalar.value
                if v < 0x20 && v != 9 && v != 10 && v != 13 { continue }
                if v == 0xFFFE || v == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func hex(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        func part(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", part(rgb.redComponent), part(rgb.greenComponent), part(rgb.blueComponent))
    }
}
