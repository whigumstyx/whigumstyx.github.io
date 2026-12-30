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
    private var builtIDs: Set<String> = []
    private var visibleID = ""
    private var latestPages: [KeptAliveCanvasPage] = []
    private var latestRoot: ((AnyView) -> AnyView)?
    private var deferredApplyScheduled = false
    private var deferredMountScheduled = false
    /// Pages hidden by a switch that still need their paused tree.
    private var pagesToPause: Set<String> = []

    override var isFlipped: Bool { true }

    func sync(
        visibleID: String,
        pages: [KeptAliveCanvasPage],
        root: @escaping (AnyView) -> AnyView
    ) {
        latestPages = pages
        latestRoot = root

        let liveIDs = Set(pages.map(\.id))
        for id in hosts.keys where !liveIDs.contains(id) {
            hosts[id]?.removeFromSuperview()
            hosts[id] = nil
            builtIDs.remove(id)
        }

        let previousID = self.visibleID
        let switching = previousID != visibleID
        if switching {
            NSLog(
                "DagoDesk tab sync previous=%@ next=%@ built=%@ host=%@ pages=%ld",
                previousID,
                visibleID,
                builtIDs.contains(visibleID) ? "yes" : "no",
                hosts[visibleID] == nil ? "no" : "yes",
                pages.count
            )
        }

        // A prepared page is already built. Show that tree on this click, and
        // rebuild it after the page has been displayed. Rebuilding first kept
        // the previous page on screen until the new tree finished laying out.
        if switching, builtIDs.contains(visibleID), let host = hosts[visibleID] {
            let started = CFAbsoluteTimeGetCurrent()
            host.isHidden = false
            host.frame = bounds
            addSubview(host, positioned: .above, relativeTo: nil)
            if !previousID.isEmpty, let previous = hosts[previousID] {
                previous.isHidden = true
                pagesToPause.insert(previousID)
            }
            self.visibleID = visibleID
            needsLayout = true
            // A main-queue rebuild still runs before the window paints, so the
            // prepared page is drawn first and rebuilt on the following turn.
            scheduleDeferredApply()
            scheduleDeferredMount()
            NSLog("DagoDesk tab fast show %.1f ms", (CFAbsoluteTimeGetCurrent() - started) * 1000)
            return
        }

        if switching {
            NSLog("DagoDesk tab slow path next=%@", visibleID)
        }

        // The shown page is already on screen. Leave its tree alone until the
        // deferred rebuild runs, so a second update in the same click cannot
        // hold the previous page up.
        if deferredApplyScheduled && !switching {
            scheduleDeferredMount()
            self.visibleID = visibleID
            return
        }

        // Put the destination on screen before telling the page being left to pause.
        if let page = pages.first(where: { $0.id == visibleID }) {
            let host = host(for: page.id)
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
            host.isHidden = false
            host.frame = bounds
            addSubview(host, positioned: .above, relativeTo: nil)
        }

        if switching, !previousID.isEmpty, let page = pages.first(where: { $0.id == previousID }) {
            let host = host(for: page.id)
            host.isHidden = true
            // Pause web views, emulators, and timers on the page that just left.
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
        }

        mountMissingHiddenPages(pages: pages, root: root, visibleID: visibleID)

        self.visibleID = visibleID
        needsLayout = true
    }

    private func mountMissingHiddenPages(
        pages: [KeptAliveCanvasPage],
        root: (AnyView) -> AnyView,
        visibleID: String
    ) {
        for page in pages where page.id != visibleID && !builtIDs.contains(page.id) {
            let host = host(for: page.id)
            host.isHidden = true
            // Build the page once so a later visit keeps this same tree.
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
            addSubview(host, positioned: .below, relativeTo: nil)
        }
    }

    private func scheduleDeferredApply() {
        guard !deferredApplyScheduled else { return }
        deferredApplyScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let paintStarted = CFAbsoluteTimeGetCurrent()
            self.layoutSubtreeIfNeeded()
            self.window?.displayIfNeeded()
            NSLog("DagoDesk tab paint %.1f ms", (CFAbsoluteTimeGetCurrent() - paintStarted) * 1000)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let rebuildStarted = CFAbsoluteTimeGetCurrent()
                self.deferredApplyScheduled = false
                self.applyDeferredSwitch()
                NSLog("DagoDesk tab rebuild %.1f ms", (CFAbsoluteTimeGetCurrent() - rebuildStarted) * 1000)
            }
        }
    }

    private func scheduleDeferredMount() {
        guard !deferredMountScheduled else { return }
        deferredMountScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.deferredMountScheduled = false
            guard let root = self.latestRoot else { return }
            self.mountMissingHiddenPages(pages: self.latestPages, root: root, visibleID: self.visibleID)
        }
    }

    private func applyDeferredSwitch() {
        guard let root = latestRoot else { return }
        if let page = latestPages.first(where: { $0.id == visibleID }), let host = hosts[visibleID] {
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
        }
        for pauseID in pagesToPause where pauseID != visibleID {
            guard let page = latestPages.first(where: { $0.id == pauseID }),
                  let host = hosts[pauseID] else { continue }
            // Pause web views, emulators, and timers on the page that just left.
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
        }
        pagesToPause.removeAll()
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
