import AppKit
import SwiftUI

/// Observes horizontal mouse drags inside its bounds without becoming the hit target,
/// so SwiftUI `List` selection clicks still reach the row.
///
/// All inbox rows share **one** local event monitor (`SwipeMonitorHub`). On mouse-down the
/// hub picks the single smallest row that contains the cursor — so a swipe never animates
/// a neighbor, and a stuck row can’t permanently block later swipes.
///
/// Mouse-down on the leading avatar strip is ignored so message `.draggable` can start.
/// Everywhere else, leftward horizontal motion is recognized early and drag/up events are
/// **consumed** (`nil`) so text selection / Transferable drag cannot steal the swipe.
struct PassThroughSwipeMonitor: NSViewRepresentable {
    var revealWidth: CGFloat
    /// Leading width reserved for avatar drag-and-drop (no swipe arming).
    var dragHandleWidth: CGFloat = 56
    var isOpen: Bool
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ translation: CGFloat, _ predicted: CGFloat) -> Void
    /// Fired when a horizontal left-swipe is first recognized (select this row).
    var onSwipeBegan: (() -> Void)?
    /// Click outside this row (or a tap on the slid message, not the action buttons) while open.
    var onDismiss: (() -> Void)?

    func makeNSView(context: Context) -> SwipeMonitorView {
        let view = SwipeMonitorView()
        view.revealWidth = revealWidth
        view.dragHandleWidth = dragHandleWidth
        view.isOpen = isOpen
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.onSwipeBegan = onSwipeBegan
        view.onDismiss = onDismiss
        return view
    }

    func updateNSView(_ nsView: SwipeMonitorView, context: Context) {
        nsView.revealWidth = revealWidth
        nsView.dragHandleWidth = dragHandleWidth
        nsView.isOpen = isOpen
        nsView.onChanged = onChanged
        nsView.onEnded = onEnded
        nsView.onSwipeBegan = onSwipeBegan
        nsView.onDismiss = onDismiss
        nsView.fitToSuperviewIfNeeded()
        if nsView.window != nil {
            SwipeMonitorHub.shared.register(nsView)
        }
        SwipeMonitorHub.shared.clearIfMouseButtonReleased()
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

    /// One shared AppKit monitor for every inbox swipe row.
    @MainActor
    final class SwipeMonitorHub {
        static let shared = SwipeMonitorHub()

        private let views = NSHashTable<SwipeMonitorView>.weakObjects()
        private var monitor: Any?
        /// Row under the mouse that may become a swipe (not yet recognized).
        private weak var candidate: SwipeMonitorView?
        /// Row that owns a recognized in-flight swipe.
        private weak var active: SwipeMonitorView?

        private init() {}

        func register(_ view: SwipeMonitorView) {
            views.add(view)
            ensureMonitor()
        }

        func unregister(_ view: SwipeMonitorView) {
            views.remove(view)
            if candidate === view { candidate = nil }
            if active === view { active = nil }
            if views.allObjects.isEmpty {
                removeMonitor()
            }
        }

        func clearIfMouseButtonReleased() {
            guard NSEvent.pressedMouseButtons & (1 << 0) == 0 else { return }
            if let active {
                active.resetGestureState()
                self.active = nil
            }
            if let candidate {
                candidate.resetGestureState()
                self.candidate = nil
            }
        }

        private func ensureMonitor() {
            guard monitor == nil else { return }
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
            candidate = nil
            active = nil
        }

        /// Prefer the smallest row that contains the point (most specific / frontmost-ish).
        private func rowContaining(_ event: NSEvent) -> SwipeMonitorView? {
            var best: SwipeMonitorView?
            var bestArea = CGFloat.greatestFiniteMagnitude
            for view in views.allObjects {
                guard view.window != nil, view.containsEvent(event) else { continue }
                let area = max(1, view.bounds.width * view.bounds.height)
                if area < bestArea {
                    bestArea = area
                    best = view
                }
            }
            return best
        }

        private func dismissOpenRows(except keep: SwipeMonitorView?) {
            for view in views.allObjects where view !== keep && view.isOpen {
                view.requestDismiss()
            }
        }

        /// Returns `true` when the event should be discarded (swipe owns the gesture).
        private func handle(_ event: NSEvent) -> Bool {
            let buttonDown = NSEvent.pressedMouseButtons & (1 << 0) != 0

            switch event.type {
            case .leftMouseDown:
                // Drop any stale ownership before arming a new candidate.
                if let active, !buttonDown || active.window == nil {
                    active.resetGestureState()
                    self.active = nil
                }
                if let candidate, candidate.window == nil {
                    candidate.resetGestureState()
                    self.candidate = nil
                }

                guard let hit = rowContaining(event) else {
                    dismissOpenRows(except: nil)
                    candidate?.resetGestureState()
                    candidate = nil
                    active?.resetGestureState()
                    active = nil
                    return false
                }

                // Action strip on an open row — let buttons receive the click.
                if hit.isOpen, hit.isInActionStrip(event) {
                    candidate?.resetGestureState()
                    candidate = nil
                    active?.resetGestureState()
                    active = nil
                    return false
                }

                // Avatar / drag handle — leave the event alone so `.draggable` can start.
                if !hit.isOpen, hit.isInDragHandle(event) {
                    dismissOpenRows(except: hit)
                    candidate?.resetGestureState()
                    candidate = nil
                    active?.resetGestureState()
                    active = nil
                    return false
                }

                dismissOpenRows(except: hit)
                if let previous = candidate, previous !== hit {
                    previous.resetGestureState()
                }
                if let previous = active, previous !== hit {
                    previous.resetGestureState()
                    active = nil
                }

                candidate = hit
                hit.beginTracking(event)
                return false

            case .leftMouseDragged:
                if !buttonDown {
                    clearIfMouseButtonReleased()
                    return false
                }
                let owner = active ?? candidate
                guard let owner else { return false }

                let result = owner.continueTracking(event)
                if result.recognized, active !== owner {
                    active = owner
                    // Candidate is now the active swiper.
                    if candidate !== owner {
                        candidate?.resetGestureState()
                    }
                    candidate = owner
                }
                if result.abandoned {
                    if candidate === owner { candidate = nil }
                    if active === owner { active = nil }
                }
                return result.consume

            case .leftMouseUp:
                let owner = active ?? candidate
                guard let owner else { return false }
                let consume = owner.endTracking(event)
                candidate = nil
                active = nil
                return consume

            default:
                return false
            }
        }
    }

    final class SwipeMonitorView: NSView {
        var revealWidth: CGFloat = 200
        var dragHandleWidth: CGFloat = 56
        var isOpen = false
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat) -> Void)?
        var onSwipeBegan: (() -> Void)?
        var onDismiss: (() -> Void)?

        private var tracking = false
        private var swiping = false
        private var pendingTapDismiss = false
        private var startX: CGFloat = 0
        private var startY: CGFloat = 0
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
            fitToSuperviewIfNeeded()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            fitToSuperviewIfNeeded()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                fitToSuperviewIfNeeded()
                SwipeMonitorHub.shared.register(self)
            } else {
                SwipeMonitorHub.shared.unregister(self)
                resetGestureState()
            }
        }

        /// Match the SwiftUI-assigned host size — do **not** expand past the row.
        func fitToSuperviewIfNeeded() {
            guard let superview else { return }
            let target = superview.bounds
            // Only grow to fill a same-sized host (GeometryReader). Never climb to List content.
            guard target.width > 4, target.height > 4 else { return }
            if abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5 {
                frame = target
            }
        }

        func resetGestureState() {
            tracking = false
            swiping = false
            pendingTapDismiss = false
            velocityX = 0
        }

        func requestDismiss() {
            let dismiss = onDismiss
            DispatchQueue.main.async {
                dismiss?()
            }
        }

        func containsEvent(_ event: NSEvent) -> Bool {
            guard window != nil else { return false }
            fitToSuperviewIfNeeded()
            guard bounds.width > 4, bounds.height > 4 else { return false }
            let loc = convert(event.locationInWindow, from: nil)
            // Tight hit box — no padding — so adjacent rows don’t both claim the cursor.
            return bounds.contains(loc)
        }

        func isInActionStrip(_ event: NSEvent) -> Bool {
            guard revealWidth > 0 else { return false }
            let loc = convert(event.locationInWindow, from: nil)
            return loc.x >= bounds.maxX - revealWidth
        }

        /// Leading avatar column — used for message drag-and-drop, not swipe.
        func isInDragHandle(_ event: NSEvent) -> Bool {
            guard dragHandleWidth > 0 else { return false }
            let loc = convert(event.locationInWindow, from: nil)
            return loc.x <= bounds.minX + dragHandleWidth
        }

        func beginTracking(_ event: NSEvent) {
            tracking = true
            swiping = false
            pendingTapDismiss = isOpen
            startX = event.locationInWindow.x
            startY = event.locationInWindow.y
            lastX = startX
            lastEventTime = event.timestamp
            velocityX = 0
        }

        struct DragResult {
            var consume: Bool
            var recognized: Bool
            var abandoned: Bool
        }

        func continueTracking(_ event: NSEvent) -> DragResult {
            guard tracking else {
                return DragResult(consume: false, recognized: false, abandoned: false)
            }

            let x = event.locationInWindow.x
            let y = event.locationInWindow.y
            let dx = x - startX
            let dy = y - startY
            let absDx = abs(dx)
            let absDy = abs(dy)
            // Recognize early so Transferable / text-drag never reaches its threshold first.
            let leftSwipeIntent = !isOpen && dx < -2 && absDx >= absDy
            let horizontal = absDx > 2 && absDx > absDy * 0.85
            let openCloseDrag = isOpen && absDx > 6 && absDx >= absDy

            let dt = max(0.001, event.timestamp - lastEventTime)
            velocityX = CGFloat((x - lastX) / dt)
            lastX = x
            lastEventTime = event.timestamp

            if !swiping {
                if leftSwipeIntent || (!isOpen && horizontal && dx < 0) || openCloseDrag {
                    swiping = true
                    pendingTapDismiss = false
                    let began = onSwipeBegan
                    DispatchQueue.main.async {
                        began?()
                    }
                } else if !isOpen && absDy > 6 && absDy > absDx * 1.25 {
                    // Clear vertical scroll / drag intent — stop watching this gesture.
                    resetGestureState()
                    return DragResult(consume: false, recognized: false, abandoned: true)
                } else if !isOpen && absDx > 4 && dx > 0 {
                    resetGestureState()
                    return DragResult(consume: false, recognized: false, abandoned: true)
                } else {
                    return DragResult(consume: false, recognized: false, abandoned: false)
                }
            }

            let translation: CGFloat
            if isOpen {
                translation = min(0, max(-revealWidth, -revealWidth + dx))
            } else {
                translation = min(0, max(-revealWidth, dx))
            }
            onChanged?(translation)
            return DragResult(consume: true, recognized: true, abandoned: false)
        }

        /// Returns whether the mouse-up should be consumed.
        func endTracking(_ event: NSEvent) -> Bool {
            let wasSwiping = swiping
            let dx = event.locationInWindow.x - startX
            let shouldTapDismiss = pendingTapDismiss && !wasSwiping && abs(dx) < 8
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
            resetGestureState()

            if shouldTapDismiss {
                requestDismiss()
                return false
            }
            guard wasSwiping else { return false }
            // Next run-loop turn so SwiftUI can clear isDragging before settle animation.
            DispatchQueue.main.async {
                ended?(absolute, predicted)
            }
            return true
        }
    }
}
