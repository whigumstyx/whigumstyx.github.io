import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// Saves a PDF from a print operation and opens it in the DagoDesk PDF viewer.
enum PagePDFExport {
    @MainActor
    static func saveAndOpen(suggestedName: String, message: String, write: @escaping (URL) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(url)
    }

    @MainActor
    static func openWrittenPDF(_ url: URL, wrote: Bool) {
        guard wrote else {
            TransferStatus.fail("Couldn’t save PDF", detail: url.lastPathComponent)
            return
        }
        PDFTabStore.shared.open(url: url)
        NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
        TransferStatus.succeed("Saved \(url.lastPathComponent)")
    }

    /// Writes the same pages the print panel would print, without showing that panel.
    @MainActor
    static func writePrintOperation(_ operation: NSPrintOperation, to url: URL) -> Bool {
        let info = operation.printInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        let accessed = url.startAccessingSecurityScopedResource()
        let ran = operation.run()
        if accessed { url.stopAccessingSecurityScopedResource() }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ran && size > 0 && PDFDocument(url: url)?.pageCount ?? 0 > 0
    }
}

/// Prints a web page, or writes those printed pages as a PDF.
enum WebPagePrinter {
    @MainActor
    static func print(_ webView: WKWebView, jobTitle: String) {
        let operation = makeOperation(webView, jobTitle: jobTitle)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        if let window = webView.window ?? NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    @MainActor
    static func savePDF(_ webView: WKWebView, suggestedName: String, jobTitle: String) {
        PagePDFExport.saveAndOpen(
            suggestedName: suggestedName,
            message: "Save this page as a PDF"
        ) { url in
            TransferStatus.beginExport(title: "Saving PDF…", detail: jobTitle.isEmpty ? url.lastPathComponent : jobTitle, fraction: nil)
            // WKWebView print-to-file can keep writing a page that never ends.
            // createPDF writes the current page once, then the PDF viewer opens it.
            webView.createPDF(configuration: WKPDFConfiguration()) { result in
                Task { @MainActor in
                    let wrote: Bool
                    if case .success(let data) = result, !data.isEmpty {
                        let accessed = url.startAccessingSecurityScopedResource()
                        wrote = (try? data.write(to: url, options: .atomic)) != nil
                            && (PDFDocument(data: data)?.pageCount ?? 0) > 0
                        if accessed { url.stopAccessingSecurityScopedResource() }
                    } else {
                        wrote = false
                    }
                    PagePDFExport.openWrittenPDF(url, wrote: wrote)
                }
            }
        }
    }

    @MainActor
    private static func makeOperation(_ webView: WKWebView, jobTitle: String) -> NSPrintOperation {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        let operation = webView.printOperation(with: info)
        operation.jobTitle = jobTitle
        operation.view?.frame = NSRect(origin: .zero, size: webView.bounds.size == .zero
            ? NSSize(width: 612, height: 792)
            : webView.bounds.size)
        return operation
    }
}

/// Prints the selected mail message, including the subject and headers the reader shows.
@MainActor
enum MailMessagePrinter {
    private static var activeRenderer: MailPrintRenderer?

    static func print(_ message: MailMessage) {
        renderedPDF(for: message) { data in
            if let data, printPDF(data, jobTitle: message.displaySubject) { return }
            printPlainText(message)
        }
    }

    static func savePDF(_ message: MailMessage) {
        let stem = sanitizedFileName(message.displaySubject)
        PagePDFExport.saveAndOpen(
            suggestedName: "\(stem).pdf",
            message: "Save this message as a PDF"
        ) { url in
            TransferStatus.beginExport(title: "Saving PDF…", detail: url.lastPathComponent, fraction: nil)
            renderedPDF(for: message) { data in
                let payload = data ?? plainTextPDF(message)
                let wrote = !(payload?.isEmpty ?? true)
                    && (try? payload!.write(to: url, options: .atomic)) != nil
                    && (PDFDocument(url: url)?.pageCount ?? 0) > 0
                PagePDFExport.openWrittenPDF(url, wrote: wrote)
            }
        }
    }

    private static func renderedPDF(for message: MailMessage, then: @escaping (Data?) -> Void) {
        let renderer = MailPrintRenderer(html: printableHTML(for: message))
        activeRenderer = renderer
        renderer.load { finished in
            finished.makePDF { data in
                activeRenderer = nil
                then(data)
            }
        }
    }

    @discardableResult
    private static func printPDF(_ data: Data, jobTitle: String) -> Bool {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return false }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true) else {
            return false
        }
        operation.jobTitle = jobTitle
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
        return true
    }

    private static func printPlainText(_ message: MailMessage) {
        let view = plainTextView(message)
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        let operation = NSPrintOperation(view: view, printInfo: printInfo)
        operation.jobTitle = message.displaySubject
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    private static func plainTextPDF(_ message: MailMessage) -> Data? {
        let view = plainTextView(message)
        let data = view.dataWithPDF(inside: view.bounds)
        return data.isEmpty ? nil : data
    }

    private static func plainTextView(_ message: MailMessage) -> NSTextView {
        let text = """
        Subject: \(message.displaySubject)
        From: \(message.displayFrom)
        To: \(message.displayTo)
        Date: \(message.date.formatted())

        \(message.body.isEmpty ? message.preview : message.body)
        """
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        view.allowsUndo = false
        view.string = text
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        let used = view.layoutManager?.usedRect(for: view.textContainer!) ?? view.bounds
        view.frame = NSRect(x: 0, y: 0, width: 612, height: max(792, used.height + 72))
        return view
    }

    static func printableHTML(for message: MailMessage) -> String {
        let body: String
        if message.hasHTML, let html = message.htmlBody {
            body = html
        } else {
            let text = message.body.isEmpty ? message.preview : message.body
            body = "<pre>\(escape(text))</pre>"
        }
        var rows = [
            headerRow("From", message.displayFrom),
            headerRow("To", message.displayTo.isEmpty ? "—" : message.displayTo),
            headerRow("Date", message.date.formatted()),
            headerRow("Subject", message.displaySubject)
        ]
        let replyTo = message.replyTo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !replyTo.isEmpty { rows.insert(headerRow("Reply-To", replyTo), at: 2) }
        let cc = message.cc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cc.isEmpty { rows.insert(headerRow("Cc", cc), at: min(2, rows.count)) }
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          html, body { margin: 0; padding: 0; background: #ffffff; color: #111111; }
          body { font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; padding: 28px; }
          h1 { font-size: 20px; margin: 0 0 12px; }
          table.headers { border-collapse: collapse; margin: 0 0 18px; width: 100%; }
          table.headers th { text-align: left; padding: 2px 12px 2px 0; vertical-align: top; white-space: nowrap; }
          table.headers td { padding: 2px 0; }
          hr { border: 0; border-top: 1px solid #cccccc; margin: 0 0 16px; }
          img, video { max-width: 100%; height: auto; }
          pre { white-space: pre-wrap; overflow-wrap: break-word; font: inherit; }
        </style>
        </head>
        <body>
        <h1>\(escape(message.displaySubject))</h1>
        <table class="headers">\(rows.joined())</table>
        <hr>
        \(body)
        </body>
        </html>
        """
    }

    private static func headerRow(_ label: String, _ value: String) -> String {
        "<tr><th>\(escape(label)):</th><td>\(escape(value))</td></tr>"
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func sanitizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Message" : String(cleaned.prefix(80))
    }
}

/// Hidden web view that lays out one message, then turns those pages into a PDF.
@MainActor
final class MailPrintRenderer: NSObject, WKNavigationDelegate {
    private let html: String
    private let webView: WKWebView
    private weak var hostView: NSView?
    private var onReady: ((MailPrintRenderer) -> Void)?
    private var finished = false

    init(html: String) {
        self.html = html
        let frame = NSRect(x: 0, y: 0, width: 612, height: 792)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: frame, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
    }

    func load(then: @escaping (MailPrintRenderer) -> Void) {
        onReady = then
        if let host = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView {
            hostView = host
            webView.frame = NSRect(x: 0, y: 0, width: 612, height: 792)
            host.addSubview(webView, positioned: .below, relativeTo: nil)
        }
        webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.finishIfNeeded()
        }
    }

    func makePDF(then: @escaping (Data?) -> Void) {
        webView.createPDF(configuration: WKPDFConfiguration()) { [weak self] result in
            Task { @MainActor in
                let data: Data?
                if case .success(let pdf) = result, !pdf.isEmpty, (PDFDocument(data: pdf)?.pageCount ?? 0) > 0 {
                    data = pdf
                } else {
                    data = nil
                }
                self?.close()
                then(data)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") { [weak self] result, _ in
            Task { @MainActor in
                guard let self else { return }
                let height = max(792, CGFloat((result as? NSNumber)?.doubleValue ?? 792) + 48)
                self.webView.frame = NSRect(x: 0, y: 0, width: 612, height: height)
                self.finishIfNeeded()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishIfNeeded()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishIfNeeded()
    }

    private func finishIfNeeded() {
        guard !finished else { return }
        finished = true
        let ready = onReady
        onReady = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            ready?(self)
        }
    }

    private func close() {
        webView.navigationDelegate = nil
        webView.removeFromSuperview()
        hostView = nil
    }
}
