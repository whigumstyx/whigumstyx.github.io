import AppKit
import SwiftUI

/// Observes horizontal mouse drags inside its bounds without becoming the hit target,
/// so SwiftUI `List` selection clicks still reach the row.
///
/// Once a left-swipe is recognized, subsequent drag/up events are **consumed** (`nil`)
/// so row `.draggable` / List drag-and-drop cannot steal the gesture.
///
/// Only one row may own an in-flight swipe (`active`), avoiding stacked per-row monitors fighting.
struct PassThroughSwipeMonitor: NSViewRepresentable {
    var revealWidth: CGFloat
    var isOpen: Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ translation: CGFloat, _ predicted: CGFloat) -> Void

    func makeNSView(context: Context) -> SwipeMonitorView {
        let view = SwipeMonitorView()
        view.revealWidth = revealWidth
        view.isOpen = isOpen
        view.onChanged = onChanged
        view.onEnded = onEnded
        return view
    }

    func updateNSView(_ nsView: SwipeMonitorView, context: Context) {
        nsView.revealWidth = revealWidth
        nsView.isOpen = isOpen
        nsView.onChanged = onChanged
        nsView.onEnded = onEnded
    }

    final class SwipeMonitorView: NSView {
        /// Ensures only one inbox row handles a swipe at a time.
        private static weak var active: SwipeMonitorView?

        var revealWidth: CGFloat = 200
        var isOpen = false
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat) -> Void)?

        private var monitor: Any?
        private var tracking = false
        private var swiping = false
        private var startX: CGFloat = 0
        private var lastX: CGFloat = 0
        private var lastEventTime: TimeInterval = 0
        private var velocityX: CGFloat = 0

        override var isOpaque: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            if bounds.width < 1 || bounds.height < 1, let superview {
                frame = superview.bounds
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installMonitor()
            } else {
                removeMonitor()
            }
        }

        deinit {
            removeMonitor()
        }

        private func installMonitor() {
            removeMonitor()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            if Self.active === self {
                Self.active = nil
            }
            tracking = false
            swiping = false
        }

        private func locationInView(_ event: NSEvent) -> NSPoint? {
            guard window != nil, bounds.width > 8, bounds.height > 8 else { return nil }
            let loc = convert(event.locationInWindow, from: nil)
            let pad: CGFloat = 2
            let area = bounds.insetBy(dx: -pad, dy: -pad)
            guard area.contains(loc) || (tracking && Self.active === self) else { return nil }
            return loc
        }

        private func isInActionStrip(_ loc: NSPoint) -> Bool {
            guard revealWidth > 0 else { return false }
            return loc.x >= bounds.maxX - revealWidth
        }

        /// Returns `true` when the event should be discarded (swipe owns the gesture).
        private func handle(_ event: NSEvent) -> Bool {
            switch event.type {
            case .leftMouseDown:
                guard let loc = locationInView(event) else { return false }
                // Action buttons must get unmodified clicks.
                if isOpen && isInActionStrip(loc) {
                    tracking = false
                    swiping = false
                    if Self.active === self { Self.active = nil }
                    return false
                }
                // Another row already owns a drag.
                if let active = Self.active, active !== self, active.tracking {
                    return false
                }
                Self.active = self
                tracking = true
                swiping = false
                startX = event.locationInWindow.x
                lastX = startX
                lastEventTime = event.timestamp
                velocityX = 0
                return false

            case .leftMouseDragged:
                guard Self.active === self, tracking else { return false }
                let x = event.locationInWindow.x
                let dx = x - startX
                let absDx = abs(dx)
                let horizontal = absDx > 8 && absDx > abs(event.deltaY) * 1.25
                let openCloseDrag = isOpen && absDx > 16

                let dt = max(0.001, event.timestamp - lastEventTime)
                velocityX = CGFloat((x - lastX) / dt)
                lastX = x
                lastEventTime = event.timestamp

                if !swiping {
                    if (!isOpen && horizontal && dx < 0) || openCloseDrag {
                        swiping = true
                    } else if !isOpen && absDx > 8 && dx > 0 {
                        tracking = false
                        Self.active = nil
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
                guard Self.active === self, tracking else { return false }
                let dx = event.locationInWindow.x - startX
                let wasSwiping = swiping
                tracking = false
                swiping = false
                Self.active = nil
                if wasSwiping {
                    // Pass absolute offset (same space as onChanged), not raw delta.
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
                    onEnded?(absolute, predicted)
                }
                return wasSwiping

            default:
                return false
            }
        }
    }
}
