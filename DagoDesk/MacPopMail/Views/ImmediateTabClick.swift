import AppKit
import SwiftUI

/// Selects a tab on mouse-down. A SwiftUI button waits for mouse-up, and `.onDrag`
/// can wait longer while macOS decides whether the press is a drag.
/// The click is not consumed, so tab dragging still starts from the same press.
struct ImmediateTabClick: NSViewRepresentable {
    var stackOrder: Double
    var isEnabled: Bool = true
    /// Browser page tab that can be dragged to a new place on its tab bar.
    var browserTabID: UUID? = nil
    /// Pinned Browser tabs select only when the press lands inside the pin outline.
    var usesPinShape: Bool = false
    /// Waits for mouse-up and skips drags, so `action` runs once per click.
    var onceGuard: SingleTabClickGuard? = nil
    var action: () -> Void

    func makeNSView(context: Context) -> ImmediateTabClickView {
        let view = ImmediateTabClickView()
        view.stackOrder = stackOrder
        view.isClickEnabled = isEnabled
        view.browserTabID = browserTabID
        view.usesPinShape = usesPinShape
        view.onceGuard = onceGuard
        view.action = action
        return view
    }

    func updateNSView(_ nsView: ImmediateTabClickView, context: Context) {
        nsView.stackOrder = stackOrder
        nsView.isClickEnabled = isEnabled
        nsView.browserTabID = browserTabID
        nsView.usesPinShape = usesPinShape
        nsView.onceGuard = onceGuard
        nsView.action = action
    }

    static func dismantleNSView(_ nsView: ImmediateTabClickView, coordinator: ()) {
        nsView.unregister()
    }
}

final class ImmediateTabClickView: NSView, NSDraggingSource {
    var stackOrder: Double = 0
    var isClickEnabled = true
    var browserTabID: UUID?
    var usesPinShape = false
    var onceGuard: SingleTabClickGuard?
    var action: (() -> Void)?

    var windowFrame: CGRect { convert(bounds, to: nil) }

    func beginBrowserTabDrag(from event: NSEvent) {
        guard let browserTabID else { return }
        let item = NSPasteboardItem()
        item.setString(BrowserDragPayload.tabPayload(for: browserTabID), forType: .string)
        let dragging = NSDraggingItem(pasteboardWriter: item)
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        bounds.fill()
        image.unlockFocus()
        dragging.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .move]
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Pass the press through so the button, drag, and context menu still receive it.
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            unregister()
        } else {
            ImmediateTabClickHub.shared.register(self)
        }
    }

    func unregister() {
        ImmediateTabClickHub.shared.unregister(self)
    }

    /// True when this tab is on screen and the press landed inside its visible area.
    func containsVisiblePress(_ windowPoint: NSPoint) -> Bool {
        guard isClickEnabled, window != nil, !isHiddenOrHasHiddenAncestor else { return false }
        guard isVisuallyVisible else { return false }
        let local = convert(windowPoint, from: nil)
        guard visibleRect.contains(local) else { return false }
        guard bounds.contains(local) else { return false }
        if usesPinShape {
            // AppKit y grows upward; the pin path is drawn with y growing downward.
            let flipped = CGPoint(x: local.x, y: bounds.height - local.y)
            return PinTabShape().path(in: bounds).contains(flipped)
        }
        return true
    }

    private var isVisuallyVisible: Bool {
        var node: NSView? = self
        while let current = node {
            if current.isHidden { return false }
            if current.alphaValue < 0.05 { return false }
            if let layer = current.layer {
                if layer.isHidden || layer.opacity < 0.05 { return false }
            }
            node = current.superview
        }
        return true
    }
}

/// One mouse-down monitor for every tab. Overlapping tabs keep the front tab.
@MainActor
private final class ImmediateTabClickHub {
    static let shared = ImmediateTabClickHub()

    private let views = NSHashTable<ImmediateTabClickView>.weakObjects()
    private var monitor: Any?
    private var pressedBrowserTabID: UUID?
    private var mouseDownEvent: NSEvent?
    private var didDrag = false
    private weak var releaseClickView: ImmediateTabClickView?
    private var releaseClickStart = NSPoint.zero

    func register(_ view: ImmediateTabClickView) {
        views.add(view)
        installMonitorIfNeeded()
    }

    func unregister(_ view: ImmediateTabClickView) {
        views.remove(view)
        if views.allObjects.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            pressedBrowserTabID = nil
            mouseDownEvent = nil
            didDrag = false
            releaseClickView = nil
            guard let window = event.window else { return event }
            let point = event.locationInWindow
            let candidates = views.allObjects.filter { view in
                view.window === window && view.containsVisiblePress(point)
            }
            guard let winner = candidates.max(by: { lhs, rhs in
                if lhs.stackOrder != rhs.stackOrder {
                    return lhs.stackOrder < rhs.stackOrder
                }
                // The left tab is drawn in front when the stack order ties.
                let leftX = lhs.convert(lhs.bounds, to: nil).minX
                let rightX = rhs.convert(rhs.bounds, to: nil).minX
                return leftX > rightX
            }) else { return event }
            if let clickGuard = winner.onceGuard {
                clickGuard.beginPress()
                if !event.modifierFlags.contains(.control) {
                    releaseClickView = winner
                    releaseClickStart = point
                }
                return event
            }
            winner.action?()
            if let tabID = winner.browserTabID, !event.modifierFlags.contains(.control) {
                pressedBrowserTabID = tabID
                mouseDownEvent = event
            }
            return event

        case .leftMouseDragged:
            if releaseClickView != nil {
                let point = event.locationInWindow
                if hypot(point.x - releaseClickStart.x, point.y - releaseClickStart.y) >= 5 {
                    releaseClickView = nil
                }
            }
            guard let tabID = pressedBrowserTabID, let start = mouseDownEvent, let window = start.window else {
                return event
            }
            let point = event.locationInWindow
            if !didDrag {
                let dx = point.x - start.locationInWindow.x
                let dy = point.y - start.locationInWindow.y
                guard hypot(dx, dy) >= 5 else { return event }
                didDrag = true
                BrowserPageTabDrag.shared.begin(tabID)
            }
            let tabViews = browserTabViews(in: window)
            let keepInStrip = BrowserPageTabDrag.shared.update(
                at: point,
                in: window,
                tabFrames: tabViews.mapValues(\.windowFrame)
            )
            if !keepInStrip, let view = tabViews[tabID] {
                BrowserPageTabDrag.shared.cancel()
                pressedBrowserTabID = nil
                mouseDownEvent = nil
                didDrag = false
                view.beginBrowserTabDrag(from: start)
            }
            return nil

        case .leftMouseUp:
            defer {
                releaseClickView = nil
                pressedBrowserTabID = nil
                mouseDownEvent = nil
                didDrag = false
            }
            if let view = releaseClickView,
               view.window === event.window,
               view.containsVisiblePress(event.locationInWindow),
               let clickGuard = view.onceGuard,
               clickGuard.claimImmediateClick() {
                view.action?()
            }
            guard didDrag, let window = mouseDownEvent?.window else { return event }
            BrowserPageTabDrag.shared.finish(
                at: event.locationInWindow,
                in: window,
                tabFrames: browserTabViews(in: window).mapValues(\.windowFrame)
            )
            // Release the pressed button away from it so the drag does not also click it.
            return NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: NSPoint(x: -10_000, y: -10_000),
                modifierFlags: event.modifierFlags,
                timestamp: event.timestamp,
                windowNumber: event.windowNumber,
                context: nil,
                eventNumber: event.eventNumber,
                clickCount: event.clickCount,
                pressure: 0
            )

        default:
            return event
        }
    }

    private func browserTabViews(in window: NSWindow) -> [UUID: ImmediateTabClickView] {
        var result: [UUID: ImmediateTabClickView] = [:]
        for view in views.allObjects {
            guard let id = view.browserTabID, view.window === window, view.isClickEnabled else { continue }
            result[id] = view
        }
        return result
    }
}

/// Pairs an `ImmediateTabClick` with the button under it so one click runs once.
@MainActor
final class SingleTabClickGuard {
    private enum Source {
        case immediate
        case button
    }

    private var lastSource: Source?
    private var lastTime: TimeInterval = 0
    /// Long enough for the second of the two handlers to arrive after mouse-up.
    private let pairingWindow: TimeInterval = 0.5

    func beginPress() {
        lastSource = nil
    }

    func claimImmediateClick() -> Bool {
        claim(.immediate)
    }

    func claimButtonClick() -> Bool {
        claim(.button)
    }

    private func claim(_ source: Source) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let lastSource, lastSource != source, now - lastTime < pairingWindow {
            self.lastSource = nil
            return false
        }
        lastSource = source
        lastTime = now
        return true
    }
}
