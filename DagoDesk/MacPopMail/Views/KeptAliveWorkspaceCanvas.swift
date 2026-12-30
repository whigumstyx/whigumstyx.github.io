import AppKit
import SwiftUI

/// One prepared workspace. The canvas builds a page only when that page is shown,
/// hidden, or mounted for the first time.
struct KeptAliveCanvasPage {
    let id: String
    let make: () -> AnyView
}

/// Opens a compose window from a page hosted outside the main SwiftUI tree.
/// `openWindow` itself cannot be written back into the environment on this SDK.
private struct HostedComposeOpenKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    var hostedComposeOpen: ((UUID) -> Void)? {
        get { self[HostedComposeOpenKey.self] }
        set { self[HostedComposeOpenKey.self] = newValue }
    }
}

/// Keeps each visited workspace alive in its own hosting view.
/// Only the shown workspace is updated and laid out, so a tab switch does not
/// redraw every hidden page. Hidden pages keep their state and stay out of layout.
struct KeptAliveWorkspaceCanvas: NSViewRepresentable {
    var visibleID: String
    var pages: [KeptAliveCanvasPage]
    var store: MailStore
    var mailService: MailService
    var appearance: AppearanceSettings
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.windowContentWidth) private var windowContentWidth

    func makeNSView(context: Context) -> KeptAliveCanvasView {
        let view = KeptAliveCanvasView()
        view.sync(visibleID: visibleID, pages: pages, root: hostedRoot)
        return view
    }

    func updateNSView(_ view: KeptAliveCanvasView, context: Context) {
        view.sync(visibleID: visibleID, pages: pages, root: hostedRoot)
    }

    private func hostedRoot(_ content: AnyView) -> AnyView {
        AnyView(
            content
                .environmentObject(store)
                .environmentObject(mailService)
                .environmentObject(appearance)
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
                .environmentObject(CalendarStore.shared)
                .environmentObject(SavedWebsitesStore.shared)
                .environmentObject(WebsiteWorkspaceStore.shared)
                .environment(\.openURL, openURL)
                .environment(\.hostedComposeOpen) { sessionID in
                    openWindow(id: "compose", value: sessionID)
                }
                .environment(\.windowContentWidth, windowContentWidth)
                .preferredColorScheme(appearance.preferredColorScheme)
                .tint(appearance.accentColor)
        )
    }
}

final class KeptAliveCanvasView: NSView {
    private var hosts: [String: NSHostingView<AnyView>] = [:]
    private var visibleID = ""

    override var isFlipped: Bool { true }

    func sync(
        visibleID: String,
        pages: [KeptAliveCanvasPage],
        root: (AnyView) -> AnyView
    ) {
        let liveIDs = Set(pages.map(\.id))
        for id in hosts.keys where !liveIDs.contains(id) {
            hosts[id]?.removeFromSuperview()
            hosts[id] = nil
        }

        let previousID = self.visibleID
        let switching = previousID != visibleID

        // Put the destination on screen before telling the page being left to pause.
        if let page = pages.first(where: { $0.id == visibleID }) {
            let host = host(for: page.id)
            host.rootView = root(page.make())
            host.isHidden = false
            host.frame = bounds
            addSubview(host, positioned: .above, relativeTo: nil)
        }

        if switching, !previousID.isEmpty, let page = pages.first(where: { $0.id == previousID }) {
            let host = host(for: page.id)
            host.isHidden = true
            // Pause web views, emulators, and timers on the page that just left.
            host.rootView = root(page.make())
        }

        for page in pages where page.id != visibleID && page.id != previousID {
            guard hosts[page.id] == nil else { continue }
            let host = host(for: page.id)
            host.isHidden = true
            // Build the page once so a later visit keeps this same tree.
            host.rootView = root(page.make())
            addSubview(host, positioned: .below, relativeTo: nil)
        }

        self.visibleID = visibleID
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let host = hosts[visibleID], !host.isHidden else { return }
        if host.frame != bounds {
            host.frame = bounds
        }
    }

    private func host(for id: String) -> NSHostingView<AnyView> {
        if let existing = hosts[id] {
            return existing
        }
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = []
        hosts[id] = host
        return host
    }
}
