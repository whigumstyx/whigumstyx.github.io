import AppKit
import SwiftUI
import WebKit

/// Finds words on the Browser page that is showing. Uses WebKit’s find, not a web search.
@MainActor
enum BrowserPageFind {
    struct Outcome {
        var matchFound: Bool
        var matchCount: Int
    }

    static func search(
        in webView: WKWebView,
        query: String,
        backwards: Bool,
        fromStart: Bool
    ) async -> Outcome {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await clear(in: webView)
            return Outcome(matchFound: false, matchCount: 0)
        }
        if fromStart {
            await resetSelection(in: webView)
        }
        let configuration = WKFindConfiguration()
        configuration.caseSensitive = false
        configuration.wraps = true
        configuration.backwards = backwards
        let found = await find(trimmed, in: webView, configuration: configuration)
        let count = await matchCount(of: trimmed, in: webView)
        return Outcome(matchFound: found, matchCount: found ? max(count, 1) : 0)
    }

    static func clear(in webView: WKWebView) async {
        let configuration = WKFindConfiguration()
        configuration.caseSensitive = false
        configuration.wraps = false
        configuration.backwards = false
        _ = await find("", in: webView, configuration: configuration)
        await resetSelection(in: webView)
    }

    private static func find(
        _ query: String,
        in webView: WKWebView,
        configuration: WKFindConfiguration
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            webView.find(query, configuration: configuration) { result in
                continuation.resume(returning: result.matchFound)
            }
        }
    }

    private static func resetSelection(in webView: WKWebView) async {
        _ = try? await webView.evaluateJavaScript(
            "window.getSelection() && window.getSelection().removeAllRanges(); true"
        )
    }

    /// Counts case-insensitive matches in the page text so the find bar can show “2 of 5”.
    private static func matchCount(of query: String, in webView: WKWebView) async -> Int {
        let script = """
        if (!needle || !document.body) return 0;
        const lower = String(needle).toLowerCase();
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        let count = 0;
        while (walker.nextNode()) {
          const text = (walker.currentNode.nodeValue || "").toLowerCase();
          let index = 0;
          while ((index = text.indexOf(lower, index)) !== -1) {
            count += 1;
            index += Math.max(lower.length, 1);
          }
        }
        return count;
        """
        do {
            let value = try await webView.callAsyncJavaScript(
                script,
                arguments: ["needle": query],
                in: nil,
                contentWorld: .page
            )
            if let number = value as? Int { return max(number, 0) }
            if let number = value as? Double { return max(Int(number), 0) }
            if let number = value as? NSNumber { return max(number.intValue, 0) }
        } catch {
            return 0
        }
        return 0
    }
}

/// Search field for words on the current Browser page.
struct BrowserFindBar: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @Binding var query: String
    @FocusState.Binding var focused: Bool
    var canSearch: Bool
    var statusText: String
    var onQueryChange: () -> Void
    var onNext: () -> Void
    var onPrevious: () -> Void
    var onClose: () -> Void

    var body: some View {
        let corner: CGFloat = appearance.themeTemplate == .tron ? 2 : 8
        let findBlue = Color.blue
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(findBlue)
            TextField("Find on page", text: $query)
                .textFieldStyle(.plain)
                .font(appearance.browserFont)
                .focused($focused)
                .disabled(!canSearch)
                .onSubmit(onNext)
                .onChange(of: query) { _, _ in
                    onQueryChange()
                }
                .searchClearButton($query)
                .onExitCommand(perform: onClose)

            Text(statusText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(statusText == "No matches" ? Color.orange : Color.secondary)
                .lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
                .accessibilityLabel(statusText.isEmpty ? "Find status" : statusText)

            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(findBlue)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSearch || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Previous match")
            .accessibilityLabel("Previous match")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(findBlue)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSearch || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Next match")
            .accessibilityLabel("Next match")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(findBlue)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close find")
            .accessibilityLabel("Close find")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
        .opacity(canSearch ? 1 : 0.55)
        .help(canSearch ? "Find words on this page" : "Open a page to find words on it")
    }
}

/// Browser toolbar Find button. Matches the other bar buttons until find is open, then fills blue.
struct BrowserFindToolbarButtonStyle: ButtonStyle {
    var highlighted: Bool

    func makeBody(configuration: Configuration) -> some View {
        BrowserFindToolbarButtonBody(configuration: configuration, highlighted: highlighted)
    }
}

private struct BrowserFindToolbarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    var highlighted: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private let blue = Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255)
    private let labelBlue = Color(red: 118 / 255, green: 174 / 255, blue: 255 / 255)

    var body: some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(highlighted ? Color.blue : labelBlue)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(blue.opacity(fillOpacity))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(blue, lineWidth: 2.5)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
    }

    private var fillOpacity: Double {
        if highlighted { return hovering || configuration.isPressed ? 0.42 : 0.32 }
        return hovering || configuration.isPressed ? 0.22 : 0
    }
}
