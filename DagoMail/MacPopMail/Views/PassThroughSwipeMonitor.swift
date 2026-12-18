import AppKit
import SwiftUI

/// Observes horizontal mouse drags inside its bounds without becoming the hit target,
/// so SwiftUI `List` selection clicks still reach the row.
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
                self?.handle(event)
                return event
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
            guard let window else { return nil }
            let loc = convert(event.locationInWindow, from: nil)
            // Expand slightly so fast drags near the edge still count.
            let pad: CGFloat = 2
            let area = bounds.insetBy(dx: -pad, dy: -pad)
            guard area.contains(loc) || tracking else { return nil }
            _ = window
            return loc
        }

        private func handle(_ event: NSEvent) {
            switch event.type {
            case .leftMouseDown:
                guard let loc = locationInView(event), bounds.insetBy(dx: -2, dy: -2).contains(loc) else { return }
                tracking = true
                swiping = false
                startX = event.locationInWindow.x
                lastX = startX
                lastEventTime = event.timestamp
                velocityX = 0

            case .leftMouseDragged:
                guard tracking else { return }
                let x = event.locationInWindow.x
                let dx = x - startX
                let absDx = abs(dx)
                let horizontal = absDx > 14 && absDx > abs(event.deltaY) * 1.35

                let dt = max(0.001, event.timestamp - lastEventTime)
                velocityX = CGFloat((x - lastX) / dt)
                lastX = x
                lastEventTime = event.timestamp

                if !swiping {
                    if horizontal || (isOpen && absDx > 8) {
                        swiping = true
                    } else {
                        return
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

            case .leftMouseUp:
                guard tracking else { return }
                let x = event.locationInWindow.x
                let dx = x - startX
                let wasSwiping = swiping
                tracking = false
                swiping = false
                if wasSwiping {
                    let predicted = dx + velocityX * 0.12
                    onEnded?(dx, predicted)
                }

            default:
                break
            }
        }
    }
}
