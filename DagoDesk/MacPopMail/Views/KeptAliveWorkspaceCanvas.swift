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

/// Opens a message reader window from a page hosted outside the main SwiftUI tree.
private struct HostedMessageOpenKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    var hostedComposeOpen: ((UUID) -> Void)? {
        get { self[HostedComposeOpenKey.self] }
        set { self[HostedComposeOpenKey.self] = newValue }
    }

    var hostedMessageOpen: ((UUID) -> Void)? {
        get { self[HostedMessageOpenKey.self] }
        set { self[HostedMessageOpenKey.self] = newValue }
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
                .environment(\.hostedMessageOpen) { messageID in
                    if MessageReaderWindows.bringExistingToFront(messageID: messageID) {
                        return
                    }
                    openWindow(id: "message-reader", value: messageID)
                }
                .environment(\.windowContentWidth, windowContentWidth)
                .preferredColorScheme(appearance.preferredColorScheme)
                .tint(appearance.accentColor)
        )
    }
}

/// A workspace hosting view that does not lay out while it is hidden.
/// The window layout pass otherwise walks every prepared page on a tab switch.
private final class WorkspaceHostView: NSHostingView<AnyView> {
    /// Set while a prepared page is being shown from its last frame.
    var holdsLayout = false
    /// Set for the one layout that prepares a hidden page before it is shown.
    var preparesLayout = false

    override func layout() {
        guard preparesLayout || (!isHidden && !holdsLayout) else { return }
        super.layout()
    }

    override func layoutSubtreeIfNeeded() {
        guard preparesLayout || (!isHidden && !holdsLayout) else { return }
        super.layoutSubtreeIfNeeded()
    }
}

final class KeptAliveCanvasView: NSView {
    private var hosts: [String: WorkspaceHostView] = [:]
    private var builtIDs: Set<String> = []
    private var visibleID = ""
    private var latestPages: [KeptAliveCanvasPage] = []
    private var latestRoot: ((AnyView) -> AnyView)?
    private var deferredApplyScheduled = false
    private var deferredMountScheduled = false
    /// Pages hidden by a switch that still need their paused tree.
    private var pagesToPause: Set<String> = []
    /// Pages that have already been laid out at the canvas size.
    private var laidOutIDs: Set<String> = []
    private var prepareScheduled = false
    /// Last painted frame of a prepared page, shown before the live view is attached.
    private var snapshots: [String: NSImage] = [:]
    private let snapshotView = NSImageView()
    /// The live page is attached after its snapshot has been displayed.
    private var liveAttachPending = false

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
            laidOutIDs.remove(id)
            snapshots[id] = nil
        }

        let previousID = self.visibleID
        let switching = previousID != visibleID

        // A prepared page is already built. Show that tree on this click, and
        // rebuild it after the page has been displayed. Rebuilding first kept
        // the previous page on screen until the new tree finished laying out.
        if switching, builtIDs.contains(visibleID), let host = hosts[visibleID] {
            attachLivePageIfNeeded()
            // A prepared page can be shown from its last frame. Attaching the
            // live Documents view first spent hundreds of milliseconds updating
            // accessibility focus before the window painted.
            if showSnapshot(for: visibleID) {
                self.visibleID = visibleID
                liveAttachPending = true
                window?.displayIfNeeded()
                if !previousID.isEmpty, let previous = hosts[previousID] {
                    rememberSnapshot(of: previous, id: previousID)
                    detach(previous)
                    pagesToPause.insert(previousID)
                }
                scheduleDeferredApply()
                scheduleDeferredMount()
                return
            }
            // Hold layout before the page enters the window. Attaching it first
            // let Documents lay out its toolbars and file tree before the window painted.
            host.holdsLayout = true
            attach(host, hidden: false)
            self.visibleID = visibleID
            window?.displayIfNeeded()
            if !previousID.isEmpty, let previous = hosts[previousID] {
                // Keep the page alive, but take it out of the window so its
                // layout cannot run while another tab is being shown.
                rememberSnapshot(of: previous, id: previousID)
                detach(previous)
                pagesToPause.insert(previousID)
            }
            // A main-queue rebuild still runs before the window paints, so the
            // prepared page is drawn first and rebuilt on the following turn.
            scheduleDeferredApply()
            scheduleDeferredMount()
            return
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
            laidOutIDs.remove(page.id)
            attach(host, hidden: false)
        }

        if switching, !previousID.isEmpty, let page = pages.first(where: { $0.id == previousID }) {
            let host = host(for: page.id)
            // Pause web views, emulators, and timers on the page that just left.
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
            detach(host)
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
            // Build the page once so a later visit keeps this same tree.
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
            attach(host, hidden: true)
        }
        schedulePrepareLayout()
    }

    /// Lay out one hidden page per turn so the first click can show a page that
    /// already has a frame. Website tabs stay unlaid until they are shown.
    /// Browser and Altirra are laid out only after they are mounted hidden, with
    /// their web views left inactive.
    private func schedulePrepareLayout() {
        guard !prepareScheduled else { return }
        prepareScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.prepareNextHiddenPage()
        }
    }

    private func prepareNextHiddenPage() {
        prepareScheduled = false
        guard !deferredApplyScheduled, bounds.width > 1, bounds.height > 1 else {
            if builtIDs.contains(where: { canPrepare($0) && !laidOutIDs.contains($0) }) {
                schedulePrepareLayout()
            }
            return
        }
        guard let id = builtIDs.first(where: { $0 != visibleID && canPrepare($0) && !laidOutIDs.contains($0) }),
              let host = hosts[id] else { return }
        attach(host, hidden: true)
        host.frame = bounds
        host.preparesLayout = true
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        host.preparesLayout = false
        if host.bounds.width > 1, host.bounds.height > 1 {
            laidOutIDs.insert(id)
            rememberSnapshot(of: host, id: id)
        }
        detach(host)
        if builtIDs.contains(where: { $0 != visibleID && canPrepare($0) && !laidOutIDs.contains($0) }) {
            schedulePrepareLayout()
        }
    }

    private func canPrepare(_ id: String) -> Bool {
        !id.hasPrefix("site:")
    }

    private func scheduleDeferredApply() {
        guard !deferredApplyScheduled else { return }
        deferredApplyScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Paint the prepared page before laying it out. A main-queue layout
            // still runs before the window paints, and that layout kept the
            // previous page on screen.
            self.window?.displayIfNeeded()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.attachLivePageIfNeeded()
                if let host = self.hosts[self.visibleID] {
                    host.holdsLayout = false
                    host.needsLayout = true
                }
                self.layoutSubtreeIfNeeded()
                self.window?.displayIfNeeded()
                if let host = self.hosts[self.visibleID] {
                    self.rememberSnapshot(of: host, id: self.visibleID)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.deferredApplyScheduled = false
                    self.applyDeferredSwitch()
                }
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
            laidOutIDs.remove(page.id)
            host.needsLayout = true
        }
        for pauseID in pagesToPause where pauseID != visibleID {
            guard let page = latestPages.first(where: { $0.id == pauseID }),
                  let host = hosts[pauseID] else { continue }
            // Pause web views, emulators, and timers on the page that just left.
            host.holdsLayout = false
            host.rootView = root(page.make())
            builtIDs.insert(page.id)
            detach(host)
        }
        pagesToPause.removeAll()
    }

    override func layout() {
        super.layout()
        if snapshotView.superview === self, snapshotView.frame != bounds {
            snapshotView.frame = bounds
        }
        guard let host = hosts[visibleID], host.superview === self, !host.isHidden else { return }
        if host.frame != bounds {
            host.frame = bounds
        }
        host.layoutSubtreeIfNeeded()
        if host.bounds.width > 1, host.bounds.height > 1 {
            laidOutIDs.insert(visibleID)
        }
    }

    private func showSnapshot(for id: String) -> Bool {
        guard let image = snapshots[id], image.size == bounds.size else { return false }
        snapshotView.image = image
        snapshotView.imageScaling = .scaleAxesIndependently
        snapshotView.frame = bounds
        if snapshotView.superview !== self {
            addSubview(snapshotView, positioned: .above, relativeTo: nil)
        } else {
            addSubview(snapshotView, positioned: .above, relativeTo: nil)
        }
        snapshotView.isHidden = false
        return true
    }

    private func attachLivePageIfNeeded() {
        guard liveAttachPending, let host = hosts[visibleID] else { return }
        liveAttachPending = false
        host.holdsLayout = false
        attach(host, hidden: false)
        snapshotView.isHidden = true
        snapshotView.removeFromSuperview()
    }

    private func rememberSnapshot(of host: NSView, id: String) {
        guard host.bounds.width > 1, host.bounds.height > 1 else { return }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = NSImage(size: host.bounds.size)
        image.addRepresentation(rep)
        snapshots[id] = image
    }

    private func attach(_ host: WorkspaceHostView, hidden: Bool) {
        host.isHidden = hidden
        if host.frame != bounds {
            host.frame = bounds
        }
        if host.superview !== self {
            addSubview(host, positioned: hidden ? .below : .above, relativeTo: nil)
        }
    }

    private func detach(_ host: WorkspaceHostView) {
        host.holdsLayout = false
        host.isHidden = true
        host.removeFromSuperview()
    }

    private func host(for id: String) -> WorkspaceHostView {
        if let existing = hosts[id] {
            return existing
        }
        let host = WorkspaceHostView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = []
        hosts[id] = host
        return host
    }
}
