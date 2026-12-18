import AppKit
import SwiftUI

/// Observes horizontal mouse drags inside its bounds without becoming the hit target,
/// so SwiftUI `List` selection clicks still reach the row.
///
/// Once a left-swipe is recognized, subsequent drag/up events are **consumed** (`nil`)
/// so row `.draggable` / List drag-and-drop cannot steal the gesture.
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

        /// Never claim hits — clicks fall through to the SwiftUI List row.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            // Keep a real layout size even though we never accept hits.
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
            tracking = false
            swiping = false
        }

        private func locationInView(_ event: NSEvent) -> NSPoint? {
            guard window != nil else { return nil }
            let loc = convert(event.locationInWindow, from: nil)
            let pad: CGFloat = 4
            let area = bounds.insetBy(dx: -pad, dy: -pad)
            guard area.contains(loc) || tracking else { return nil }
            return loc
        }

        /// Trailing strip that holds Reply / Forward / Delete when the row is open.
        private func isInActionStrip(_ loc: NSPoint) -> Bool {
            guard revealWidth > 0, bounds.width > 0 else { return false }
            return loc.x >= bounds.maxX - revealWidth - 2
        }

        /// Returns `true` when the event should be discarded (swipe owns the gesture).
        private func handle(_ event: NSEvent) -> Bool {
            switch event.type {
            case .leftMouseDown:
                guard let loc = locationInView(event), bounds.insetBy(dx: -4, dy: -4).contains(loc) else {
                    return false
                }
                // Let action buttons receive clean clicks — don't start a swipe session on them.
                if isOpen && isInActionStrip(loc) {
                    tracking = false
                    swiping = false
                    return false
                }
                tracking = true
                swiping = false
                startX = event.locationInWindow.x
                lastX = startX
                lastEventTime = event.timestamp
                velocityX = 0
                return false

            case .leftMouseDragged:
                guard tracking else { return false }
                let x = event.locationInWindow.x
                let dx = x - startX
                let absDx = abs(dx)
                // Beat `.draggable`’s threshold: recognize left-swipe early.
                let horizontal = absDx > 6 && absDx > abs(event.deltaY) * 1.15
                // Closing an open row needs a clearer drag so button taps aren't eaten.
                let openDrag = isOpen && absDx > 18

                let dt = max(0.001, event.timestamp - lastEventTime)
                velocityX = CGFloat((x - lastX) / dt)
                lastX = x
                lastEventTime = event.timestamp

                if !swiping {
                    if (horizontal && dx < 0 && !isOpen) || openDrag {
                        swiping = true
                    } else if absDx > 6 && dx > 0 && !isOpen {
                        // Rightward drag — let `.draggable` / scroll own it.
                        tracking = false
                        return false
                    } else {
                        return false
                    }
                }

                if dx < 0 || isOpen {
                    let translation: CGFloat
                    if isOpen {
                        translation = min(0, -revealWidth + max(dx, -revealWidth))
                    } else {
                        translation = max(-revealWidth, min(0, dx))
                    }
                    onChanged?(translation)
                }
                return true

            case .leftMouseUp:
                guard tracking else { return false }
                let x = event.locationInWindow.x
                let dx = x - startX
                let wasSwiping = swiping
                tracking = false
                swiping = false
                if wasSwiping {
                    let predicted = dx + velocityX * 0.12
                    onEnded?(dx, predicted)
                }
                return wasSwiping

            default:
                return false
            }
        }
    }
}
