import AppKit
import SwiftUI

/// Observes horizontal mouse drags inside its bounds without becoming the hit target,
/// so SwiftUI `List` selection clicks still reach the row.
///
/// Once a left-swipe is recognized, subsequent drag/up events are **consumed** (`nil`)
/// so row `.draggable` / List drag-and-drop cannot steal the gesture.
///
/// Only one row may own an in-flight swipe (`active`). Active is claimed only after the
/// swipe is recognized (not on every mouse-down), and stale owners are cleared aggressively
/// so a missed mouse-up cannot permanently disable sliding.
struct PassThroughSwipeMonitor: NSViewRepresentable {
    var revealWidth: CGFloat
    var isOpen: Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ translation: CGFloat, _ predicted: CGFloat) -> Void
    /// Click outside this row (or a tap on the slid message, not the action buttons) while open.
    var onDismiss: (() -> Void)?

    func makeNSView(context: Context) -> SwipeMonitorView {
        let view = SwipeMonitorView()
        view.revealWidth = revealWidth
        view.isOpen = isOpen
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.onDismiss = onDismiss
        return view
    }

    func updateNSView(_ nsView: SwipeMonitorView, context: Context) {
        nsView.revealWidth = revealWidth
        nsView.isOpen = isOpen
        nsView.onChanged = onChanged
        nsView.onEnded = onEnded
        nsView.onDismiss = onDismiss
        nsView.expandToSuperviewIfNeeded()
        // SwiftUI may keep the representable alive without re-entering the window;
        // ensure the local monitor is present whenever we have a window.
        if nsView.window != nil {
            nsView.ensureMonitorInstalled()
        }
    }

    /// Accept the full row proposal — an empty NSView’s fitting size is a thin strip,
    /// which made swipes only work along the top of each message box.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: SwipeMonitorView,
        context: Context
    ) -> CGSize? {
        let width = proposal.width ?? nsView.superview?.bounds.width ?? 1
        let height = proposal.height ?? nsView.superview?.bounds.height ?? 1
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    final class SwipeMonitorView: NSView {
        /// Ensures only one inbox row handles a swipe at a time.
        private static weak var active: SwipeMonitorView?

        var revealWidth: CGFloat = 200
        var isOpen = false
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat) -> Void)?
        var onDismiss: (() -> Void)?

        private var monitor: Any?
        private var tracking = false
        private var swiping = false
        /// Open-row body click that should dismiss if it never becomes a drag.
        private var pendingTapDismiss = false
        private var startX: CGFloat = 0
        private var lastX: CGFloat = 0
        private var lastEventTime: TimeInterval = 0
        private var velocityX: CGFloat = 0

        override var isOpaque: Bool { false }
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            expandToSuperviewIfNeeded()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            expandToSuperviewIfNeeded()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                expandToSuperviewIfNeeded()
                ensureMonitorInstalled()
            } else {
                removeMonitor()
            }
        }

        func expandToSuperviewIfNeeded() {
            guard let superview else { return }
            if frame != superview.bounds {
                frame = superview.bounds
            }
        }

        deinit {
            removeMonitor()
        }

        func ensureMonitorInstalled() {
            if monitor == nil {
                installMonitor()
            }
        }

        private func installMonitor() {
            removeMonitor(clearActiveIfOwned: false)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        private func removeMonitor(clearActiveIfOwned: Bool = true) {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            if clearActiveIfOwned, Self.active === self {
                Self.active = nil
            }
            tracking = false
            swiping = false
            pendingTapDismiss = false
        }

        private func requestDismiss() {
            let dismiss = onDismiss
            DispatchQueue.main.async {
                dismiss?()
            }
        }

        /// Drop a global lock that isn’t mid button-press. A stuck `swiping` flag alone
        /// used to block every other row after the first reveal.
        private func clearStaleActiveIfNeeded() {
            guard let active = Self.active else { return }
            if active.window == nil || !active.tracking {
                active.swiping = false
                active.pendingTapDismiss = false
                Self.active = nil
            }
        }

        private func releaseOwnership() {
            tracking = false
            swiping = false
            pendingTapDismiss = false
            if Self.active === self {
                Self.active = nil
            }
        }

        private func locationInView(_ event: NSEvent) -> NSPoint? {
            guard window != nil else { return nil }
            if bounds.width < 2 || bounds.height < 2, let superview {
                frame = superview.bounds
            }
            guard bounds.width > 4, bounds.height > 4 else { return nil }
            let loc = convert(event.locationInWindow, from: nil)
            let pad: CGFloat = 4
            let area = bounds.insetBy(dx: -pad, dy: -pad)
            guard area.contains(loc) || (tracking && (Self.active === self || swiping)) else { return nil }
            return loc
        }

        private func isInActionStrip(_ loc: NSPoint) -> Bool {
            guard revealWidth > 0 else { return false }
            return loc.x >= bounds.maxX - revealWidth
        }

        private func endTracking(wasSwiping: Bool, event: NSEvent) {
            let dx = event.locationInWindow.x - startX
            let shouldTapDismiss = pendingTapDismiss && !wasSwiping && abs(dx) < 8
            releaseOwnership()
            if shouldTapDismiss {
                requestDismiss()
                return
            }
            guard wasSwiping else { return }
            let absolute: CGFloat
            if isOpen {
                absolute = min(0, max(-revealWidth, -revealWidth + dx))
            } else {
                absolute = min(0, max(-revealWidth, dx))
            }
            let predictedDelta = dx + velocityX * 0.12
            let predicted: CGFloat
            if isOpen {
                predicted = min(0, max(-revealWidth, -revealWidth + predictedDelta))
            } else {
                predicted = min(0, max(-revealWidth, predictedDelta))
            }
            let ended = onEnded
            // Bounce to the next run-loop turn so SwiftUI can apply isDragging=false
            // before the next gesture arms `.draggable` again.
            DispatchQueue.main.async {
                ended?(absolute, predicted)
            }
        }

        /// Returns `true` when the event should be discarded (swipe owns the gesture).
        private func handle(_ event: NSEvent) -> Bool {
            switch event.type {
            case .leftMouseDown:
                clearStaleActiveIfNeeded()
                guard let loc = locationInView(event) else {
                    // Click outside an open row — ease it closed.
                    if isOpen {
                        requestDismiss()
                    }
                    // Any mouse-down outside this row ends a stale owner on this view.
                    if Self.active === self {
                        releaseOwnership()
                    }
                    return false
                }
                // Action buttons must get unmodified clicks.
                if isOpen && isInActionStrip(loc) {
                    releaseOwnership()
                    return false
                }
                // Another row already owns a recognized in-progress swipe.
                if let active = Self.active, active !== self, active.tracking, active.swiping {
                    return false
                }
                // Candidate only — do not claim `active` until a horizontal swipe is confirmed.
                tracking = true
                swiping = false
                // Open row, click on the message (not actions): tap closes; drag still closes.
                pendingTapDismiss = isOpen
                startX = event.locationInWindow.x
                lastX = startX
                lastEventTime = event.timestamp
                velocityX = 0
                return false

            case .leftMouseDragged:
                guard tracking else { return false }
                if let active = Self.active, active !== self, active.tracking, active.swiping {
                    tracking = false
                    pendingTapDismiss = false
                    return false
                }

                let x = event.locationInWindow.x
                let dx = x - startX
                let absDx = abs(dx)
                // Recognize early so `.draggable` can’t arm first (it often wins at ~5–8pt).
                let horizontal = absDx > 4 && absDx > abs(event.deltaY) * 1.1
                let openCloseDrag = isOpen && absDx > 10

                let dt = max(0.001, event.timestamp - lastEventTime)
                velocityX = CGFloat((x - lastX) / dt)
                lastX = x
                lastEventTime = event.timestamp

                if !swiping {
                    if (!isOpen && horizontal && dx < 0) || openCloseDrag {
                        swiping = true
                        pendingTapDismiss = false
                        Self.active = self
                    } else if !isOpen && absDx > 4 && dx > 0 {
                        tracking = false
                        pendingTapDismiss = false
                        return false
                    } else {
                        return false
                    }
                }

                let translation: CGFloat
                if isOpen {
                    // Drag from fully open (−reveal) toward closed (0).
                    translation = min(0, max(-revealWidth, -revealWidth + dx))
                } else {
                    translation = min(0, max(-revealWidth, dx))
                }
                onChanged?(translation)
                return true

            case .leftMouseUp:
                // Always release if we were tracking / the active swiper (missed-up recovery).
                if Self.active === self || tracking || swiping {
                    let swiped = swiping
                    endTracking(wasSwiping: swiped, event: event)
                    return swiped
                }
                clearStaleActiveIfNeeded()
                return false

            default:
                return false
            }
        }
    }
}
