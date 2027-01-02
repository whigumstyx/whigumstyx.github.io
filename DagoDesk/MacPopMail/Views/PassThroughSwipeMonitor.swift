import AppKit
import SwiftUI

/// Observes horizontal mouse drags and trackpad swipes inside its bounds without becoming
/// the hit target, so SwiftUI `List` selection clicks still reach the row.
///
/// All inbox rows share **one** local event monitor (`SwipeMonitorHub`). On mouse-down or
/// a horizontal trackpad gesture the hub picks the single row under the cursor — so a swipe
/// never animates a neighbor, and a stuck row can’t permanently block later swipes.
///
/// Mouse-down on the leading avatar strip is ignored so message `.draggable` can start.
/// Everywhere else, leftward horizontal motion is recognized early and drag/up events are
/// **consumed** (`nil`) so text selection / Transferable drag cannot steal the swipe.
/// Trackpad two-finger swipes use `scrollWheel` (not mouse-drag), which is how Mail-style
/// inbox sliding actually starts on a Mac.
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
    /// Gesture cancelled without a normal mouse-up/scroll-end — parent must snap this row shut.
    var onCancelled: (() -> Void)?
    /// Starts a message drag from a closed row. Returns whether it started.
    var onDragOut: ((NSView, NSEvent) -> Bool)?
    /// Double-click on the row. Must not start a swipe or a drag.
    var onDoubleClick: (() -> Void)?

    func makeNSView(context: Context) -> SwipeMonitorView {
        let view = SwipeMonitorView()
        view.revealWidth = revealWidth
        view.dragHandleWidth = dragHandleWidth
        view.isOpen = isOpen
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.onSwipeBegan = onSwipeBegan
        view.onDismiss = onDismiss
        view.onCancelled = onCancelled
        view.onDragOut = onDragOut
        view.onDoubleClick = onDoubleClick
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
        nsView.onCancelled = onCancelled
        nsView.onDragOut = onDragOut
        nsView.onDoubleClick = onDoubleClick
        nsView.fitToSuperviewIfNeeded()
        if nsView.window != nil {
            SwipeMonitorHub.shared.register(nsView)
        }
        // Never reset an in-flight swipe from a SwiftUI refresh — that froze rows
        // half-open and let a second email keep its actions visible.
        SwipeMonitorHub.shared.settleIfGestureOrphaned()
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
        /// True after we consumed a horizontal trackpad gesture, so momentum stays swallowed.
        private var swallowScrollMomentum = false
        /// Mouse events held back until it is clear whether the press is a click or a swipe.
        private var heldMouseEvents: [NSEvent] = []
        /// True while this hub owns the whole mouse press.
        private var ownsMousePress = false
        private var mousePressID = 0
        /// The drag handler from when the press began, so a swipe's selection change can't drop a multi-selection.
        private var pressDragOut: ((NSView, NSEvent) -> Bool)?
        private var orphanCheckPending = false
        /// Trackpad events held back until the gesture's direction is clear.
        private var heldScrollEvents: [NSEvent] = []
        private var holdsScrollGesture = false
        /// The rest of the current trackpad gesture belongs to the list.
        private var scrollGestureReleased = false
        private var lastScrollTime: TimeInterval = 0
        /// Events this hub posted back to the app, which the monitor passes through.
        private var replayedEvents: Set<ReplayKey> = []

        private struct ReplayKey: Hashable {
            let type: UInt
            let timestamp: TimeInterval
            let number: Int

            init(_ event: NSEvent) {
                type = event.type.rawValue
                timestamp = event.timestamp
                number = event.type == .scrollWheel ? Int(event.phase.rawValue) : event.eventNumber
            }
        }

        private init() {}

        /// Put held events back at the front of the app's event queue, in order.
        private func replay(_ events: [NSEvent]) {
            guard !events.isEmpty else { return }
            if replayedEvents.count > 64 { replayedEvents.removeAll() }
            for event in events {
                replayedEvents.insert(ReplayKey(event))
            }
            for event in events.reversed() {
                NSApp.postEvent(event, atStart: true)
            }
        }

        private func releaseHeldMouse(including current: NSEvent?) {
            var events = heldMouseEvents
            if let current { events.append(current) }
            heldMouseEvents.removeAll()
            ownsMousePress = false
            replay(events)
        }

        private func releaseHeldScroll(including current: NSEvent?) {
            var events = heldScrollEvents
            if let current { events.append(current) }
            heldScrollEvents.removeAll()
            holdsScrollGesture = false
            replay(events)
        }

        private func clearScrollHold() {
            heldScrollEvents.removeAll()
            holdsScrollGesture = false
        }

        func register(_ view: SwipeMonitorView) {
            views.add(view)
            ensureMonitor()
        }

        func unregister(_ view: SwipeMonitorView) {
            views.remove(view)
            if candidate === view { candidate = nil }
            if active === view {
                view.settleFromHub()
                active = nil
            }
            if candidate == nil, ownsMousePress {
                heldMouseEvents.removeAll()
                ownsMousePress = false
            }
            if candidate == nil, active == nil, holdsScrollGesture {
                clearScrollHold()
            }
            if views.allObjects.isEmpty {
                removeMonitor()
            }
        }

        /// If the button is up and a mouse swipe never got mouse-up, settle that row.
        func settleIfGestureOrphaned() {
            guard NSEvent.pressedMouseButtons & (1 << 0) == 0 else { return }
            guard active != nil || candidate != nil else { return }
            // Trackpad scroll swipes have no mouse button; don’t cancel those here.
            if active?.isScrollTracking == true || candidate?.isScrollTracking == true {
                return
            }
            if ownsMousePress {
                // The button can read as up while its mouse-up is still queued.
                // Only give up on a held press if no mouse-up arrives shortly.
                guard !orphanCheckPending else { return }
                orphanCheckPending = true
                let press = mousePressID
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self else { return }
                    self.orphanCheckPending = false
                    guard self.ownsMousePress, self.mousePressID == press,
                          NSEvent.pressedMouseButtons & (1 << 0) == 0 else { return }
                    self.settleOwnedRows()
                    self.heldMouseEvents.removeAll()
                    self.ownsMousePress = false
                }
                return
            }
            settleOwnedRows()
        }

        private func ensureMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]
            ) { [weak self] event in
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
            swallowScrollMomentum = false
            heldMouseEvents.removeAll()
            ownsMousePress = false
            clearScrollHold()
            scrollGestureReleased = false
            replayedEvents.removeAll()
        }

        /// Prefer the smallest row that contains the point (most specific / frontmost-ish).
        /// Ties break toward the row whose vertical center is closest to the cursor.
        private func rowContaining(_ event: NSEvent) -> SwipeMonitorView? {
            var best: SwipeMonitorView?
            var bestArea = CGFloat.greatestFiniteMagnitude
            var bestCenterDistance = CGFloat.greatestFiniteMagnitude
            let windowY = event.locationInWindow.y
            for view in views.allObjects {
                guard view.window != nil, view.containsEvent(event) else { continue }
                let area = max(1, view.bounds.width * view.bounds.height)
                let centerY = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil).y
                let distance = abs(centerY - windowY)
                if area < bestArea - 0.5 || (abs(area - bestArea) <= 0.5 && distance < bestCenterDistance) {
                    bestArea = area
                    bestCenterDistance = distance
                    best = view
                }
            }
            return best
        }

        private func dismissOpenRows(except keep: SwipeMonitorView?) {
            for view in views.allObjects where view !== keep && (view.isOpen || view.isVisuallyRevealed) {
                view.requestDismiss()
            }
        }

        /// Returns `true` when the event should be discarded (swipe owns the gesture).
        private func handle(_ event: NSEvent) -> Bool {
            if !replayedEvents.isEmpty, replayedEvents.remove(ReplayKey(event)) != nil {
                return false
            }
            switch event.type {
            case .scrollWheel:
                return handleScroll(event)
            case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
                return handleMouse(event)
            default:
                return false
            }
        }

        private func handleMouse(_ event: NSEvent) -> Bool {
            let buttonDown = NSEvent.pressedMouseButtons & (1 << 0) != 0

            switch event.type {
            case .leftMouseDown:
                if let active, !buttonDown || active.window == nil || active.isScrollTracking {
                    active.settleFromHub()
                    self.active = nil
                }
                if let candidate, candidate.window == nil || candidate.isScrollTracking {
                    candidate.settleFromHub()
                    self.candidate = nil
                }
                heldMouseEvents.removeAll()
                ownsMousePress = false
                clearScrollHold()

                guard let hit = rowContaining(event) else {
                    dismissOpenRows(except: nil)
                    candidate?.settleFromHub()
                    candidate = nil
                    active?.settleFromHub()
                    active = nil
                    return false
                }

                // Action strip on an open row — let buttons receive the click.
                if hit.isOpen, hit.isInActionStrip(event) {
                    candidate?.settleFromHub()
                    candidate = nil
                    active?.settleFromHub()
                    active = nil
                    return false
                }

                // Double-click opens the message. Do not arm swipe or drag on the second click.
                if event.clickCount >= 2 {
                    dismissOpenRows(except: hit)
                    candidate?.settleFromHub()
                    candidate = nil
                    active?.settleFromHub()
                    active = nil
                    hit.onDoubleClick?()
                    return false
                }

                // Avatar / drag handle — moving from here picks the message up in any direction.
                if !hit.isOpen, hit.isInDragHandle(event) {
                    dismissOpenRows(except: hit)
                    candidate?.settleFromHub()
                    candidate = nil
                    active?.settleFromHub()
                    active = nil
                    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
                    guard hit.onDragOut != nil, modifiers.isEmpty, event.clickCount <= 1 else { return false }
                    candidate = hit
                    pressDragOut = hit.onDragOut
                    hit.beginTracking(event, onHandle: true)
                    ownsMousePress = true
                    mousePressID += 1
                    heldMouseEvents = [event]
                    return true
                }

                dismissOpenRows(except: hit)
                if let previous = candidate, previous !== hit {
                    previous.settleFromHub()
                }
                if let previous = active, previous !== hit {
                    previous.settleFromHub()
                    active = nil
                }

                // Modifier clicks and double-clicks keep the list's own behavior.
                let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
                guard modifiers.isEmpty, event.clickCount <= 1 else {
                    candidate?.settleFromHub()
                    candidate = nil
                    return false
                }

                candidate = hit
                pressDragOut = hit.onDragOut
                hit.beginTracking(event)
                // The list's table would take the following drag events in its own
                // tracking loop, so hold the press and replay it if it turns out to be a click.
                ownsMousePress = true
                mousePressID += 1
                heldMouseEvents = [event]
                return true

            case .leftMouseDragged:
                guard ownsMousePress else { return false }
                let owner = active ?? candidate
                guard let owner else {
                    releaseHeldMouse(including: event)
                    return true
                }

                let result = owner.continueTracking(event)
                if result.recognized {
                    heldMouseEvents.removeAll()
                    if active !== owner {
                        active = owner
                        if candidate !== owner {
                            candidate?.settleFromHub()
                        }
                        candidate = owner
                    }
                    return true
                }
                if result.dragOut, let dragOut = pressDragOut ?? owner.onDragOut {
                    if candidate === owner { candidate = nil }
                    if active === owner { active = nil }
                    let held = heldMouseEvents
                    heldMouseEvents.removeAll()
                    ownsMousePress = false
                    // Start the drag outside this monitor so AppKit can run its own loop.
                    nextSwipeTurn { [weak self, weak owner] in
                        guard let owner, NSEvent.pressedMouseButtons & (1 << 0) != 0 else { return }
                        if !dragOut(owner, event) {
                            self?.replay(held + [event])
                        }
                    }
                    return true
                }
                if result.abandoned {
                    if candidate === owner { candidate = nil }
                    if active === owner { active = nil }
                    releaseHeldMouse(including: event)
                    return true
                }
                heldMouseEvents.append(event)
                return true

            case .leftMouseUp:
                guard ownsMousePress else { return false }
                let owner = active ?? candidate
                guard let owner else {
                    releaseHeldMouse(including: event)
                    return true
                }
                let consume = owner.endTracking(event)
                candidate = nil
                active = nil
                if consume {
                    heldMouseEvents.removeAll()
                    ownsMousePress = false
                } else {
                    releaseHeldMouse(including: event)
                }
                return true

            default:
                return false
            }
        }

        private func settleOwnedRows() {
            candidate?.settleFromHub()
            if active !== candidate { active?.settleFromHub() }
            candidate = nil
            active = nil
        }

        /// Start watching the row under the cursor. Returns false when the gesture is ignored.
        private func armScroll(for event: NSEvent) -> Bool {
            guard let hit = rowContaining(event) else { return false }
            if hit.isOpen, hit.isInActionStrip(event) { return false }
            if !hit.isOpen, hit.isInDragHandle(event) { return false }
            dismissOpenRows(except: hit)
            settleOwnedRows()
            candidate = hit
            hit.beginScrollTracking()
            return true
        }

        private func handleScroll(_ event: NSEvent) -> Bool {
            // Momentum after a consumed horizontal swipe should not yank the list.
            if event.momentumPhase != [] {
                // Momentum means the fingers have lifted, even if `.ended` never arrived.
                if let owner = active ?? candidate, owner.isScrollTracking {
                    let consume = owner.endScrollTracking()
                    candidate = nil
                    active = nil
                    clearScrollHold()
                    swallowScrollMomentum = consume
                }
                scrollGestureReleased = false
                if swallowScrollMomentum {
                    if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
                        swallowScrollMomentum = false
                    }
                    return true
                }
                return false
            }

            // Mouse wheels are imprecise line deltas — leave those for list scrolling.
            guard event.hasPreciseScrollingDeltas else { return false }
            guard !ownsMousePress else { return false }

            let phase = event.phase
            if phase.contains(.cancelled) || phase.contains(.ended) {
                let released = scrollGestureReleased
                scrollGestureReleased = false
                if released { return false }
                guard let owner = active ?? candidate, owner.isScrollTracking else {
                    swallowScrollMomentum = false
                    clearScrollHold()
                    return false
                }
                let holding = holdsScrollGesture
                let consume: Bool
                if phase.contains(.cancelled) {
                    consume = !holding
                    if consume { owner.cancelScrollTracking() } else { owner.resetGestureState() }
                    swallowScrollMomentum = false
                } else {
                    consume = owner.endScrollTracking()
                    swallowScrollMomentum = consume
                }
                candidate = nil
                active = nil
                if holding {
                    releaseHeldScroll(including: event)
                    return true
                }
                return consume
            }

            // Ignore stationary / empty-phase noise.
            if phase.isEmpty { return false }

            if phase.contains(.began) || phase.contains(.mayBegin) {
                swallowScrollMomentum = false
                lastScrollTime = event.timestamp
                // `.mayBegin` is often followed by `.began` in the same touch.
                if phase.contains(.began), holdsScrollGesture, let owner = candidate, owner.isScrollTracking {
                    heldScrollEvents.append(event)
                    owner.recordInitialScroll(event)
                    return true
                }
                scrollGestureReleased = false
                clearScrollHold()
                if let owner = active ?? candidate, owner.isScrollTracking {
                    settleOwnedRows()
                }
                guard armScroll(for: event) else {
                    scrollGestureReleased = true
                    return false
                }
                // Keep `.began` away from the list's scroll view, which would otherwise
                // take the rest of the gesture, until the direction is known.
                holdsScrollGesture = true
                heldScrollEvents = [event]
                candidate?.recordInitialScroll(event)
                return true
            }

            if phase.contains(.stationary) {
                guard holdsScrollGesture else { return false }
                if heldScrollEvents.count < 32 { heldScrollEvents.append(event) }
                return true
            }

            guard phase.contains(.changed) else { return holdsScrollGesture }
            let gap = event.timestamp - lastScrollTime
            lastScrollTime = event.timestamp
            if scrollGestureReleased {
                if gap < 1 { return false }
                scrollGestureReleased = false
            }

            if candidate == nil && active == nil {
                guard armScroll(for: event) else {
                    scrollGestureReleased = true
                    return false
                }
                holdsScrollGesture = true
                heldScrollEvents = []
            }

            let owner = active ?? candidate
            guard let owner, owner.isScrollTracking else { return false }

            if holdsScrollGesture {
                heldScrollEvents.append(event)
            }
            let result = owner.continueScrollTracking(event)
            if result.recognized {
                clearScrollHold()
                active = owner
                swallowScrollMomentum = true
                return true
            }
            if result.abandoned {
                if candidate === owner { candidate = nil }
                if active === owner { active = nil }
                scrollGestureReleased = true
                if holdsScrollGesture {
                    releaseHeldScroll(including: nil)
                    return true
                }
                return false
            }
            return holdsScrollGesture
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
        var onCancelled: (() -> Void)?
        var onDragOut: ((NSView, NSEvent) -> Bool)?
        var onDoubleClick: (() -> Void)?
        private var handlePress = false
        private var startTime: TimeInterval = 0
        private var heldToDrag = false
        private var movedEarly = false

        private var tracking = false
        private var swiping = false
        private var pendingTapDismiss = false
        private var startX: CGFloat = 0
        private var startY: CGFloat = 0
        private var lastX: CGFloat = 0
        private var lastEventTime: TimeInterval = 0
        private var velocityX: CGFloat = 0
        private var lastTranslation: CGFloat = 0

        private(set) var isScrollTracking = false
        private var scrollAccumX: CGFloat = 0
        private var scrollAccumY: CGFloat = 0
        private var scrollLockedHorizontal = false
        private var scrollStartTranslation: CGFloat = 0

        /// Used by the hub so a visually stuck row still dismisses when another swipe starts.
        var isVisuallyRevealed: Bool { lastTranslation < -1 || swiping || scrollLockedHorizontal }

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
            // A host taller than a mail row is the whole list — refuse to claim every email.
            guard target.height <= 560 else { return }
            if abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5 {
                frame = target
            }
        }

        func resetGestureState() {
            tracking = false
            swiping = false
            handlePress = false
            heldToDrag = false
            pendingTapDismiss = false
            velocityX = 0
            isScrollTracking = false
            scrollAccumX = 0
            scrollAccumY = 0
            scrollLockedHorizontal = false
        }

        /// Settle SwiftUI offset if a gesture was interrupted, then clear AppKit tracking.
        func settleFromHub() {
            let wasLive = swiping || scrollLockedHorizontal || lastTranslation < -1
            let ended = onEnded
            let cancelled = onCancelled
            let translation = lastTranslation
            let predicted = lastTranslation + velocityX * 0.12
            resetGestureState()
            guard wasLive else { return }
            nextSwipeTurn {
                if let ended {
                    ended(translation, predicted)
                } else {
                    cancelled?()
                }
            }
        }

        func requestDismiss() {
            let dismiss = onDismiss
            nextSwipeTurn {
                dismiss?()
            }
        }

        func containsEvent(_ event: NSEvent) -> Bool {
            guard let window else { return false }
            fitToSuperviewIfNeeded()
            guard bounds.width > 4, bounds.height > 4, bounds.height <= 560 else { return false }
            let rectInWindow = convert(bounds, to: nil)
            // Tight hit box — no padding — so adjacent rows don’t both claim the cursor.
            if let eventWindow = event.window, eventWindow !== window { return false }
            guard !isHiddenOrHasHiddenAncestor, rectInWindow.contains(event.locationInWindow) else { return false }
            // A row scrolled partly out of the list keeps its full frame behind the
            // inbox header and toolbar. Only the part inside the list counts.
            if let clip = enclosingScrollView?.contentView {
                return clip.bounds.contains(clip.convert(event.locationInWindow, from: nil))
            }
            return true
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

        func beginTracking(_ event: NSEvent, onHandle: Bool = false) {
            handlePress = onHandle
            tracking = true
            swiping = false
            isScrollTracking = false
            pendingTapDismiss = isOpen
            startX = event.locationInWindow.x
            startY = event.locationInWindow.y
            lastX = startX
            lastEventTime = event.timestamp
            startTime = event.timestamp
            heldToDrag = false
            movedEarly = false
            velocityX = 0
            lastTranslation = isOpen ? -revealWidth : 0
        }

        struct DragResult {
            var consume: Bool
            var recognized: Bool
            var abandoned: Bool
            var dragOut = false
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

            let canDragOut = !isOpen && onDragOut != nil
            if handlePress {
                guard canDragOut else {
                    resetGestureState()
                    return DragResult(consume: false, recognized: false, abandoned: true)
                }
                guard hypot(dx, dy) >= 5 else {
                    return DragResult(consume: false, recognized: false, abandoned: false)
                }
                resetGestureState()
                return DragResult(consume: true, recognized: false, abandoned: true, dragOut: true)
            }
            if canDragOut, !swiping, !movedEarly {
                // Holding still before moving picks the message up in any direction.
                if event.timestamp - startTime >= 0.5 {
                    heldToDrag = true
                } else if absDx > 3 || absDy > 3 {
                    movedEarly = true
                }
            }
            if canDragOut, heldToDrag {
                guard hypot(dx, dy) >= 6 else {
                    return DragResult(consume: false, recognized: false, abandoned: false)
                }
                resetGestureState()
                return DragResult(consume: true, recognized: false, abandoned: true, dragOut: true)
            }
            if canDragOut, swiping, isPastListEdge(event) {
                // Carrying a leftward drag out of the list and over the mailboxes picks the message up.
                let cancelled = onCancelled
                lastTranslation = 0
                resetGestureState()
                nextSwipeTurn { cancelled?() }
                return DragResult(consume: true, recognized: false, abandoned: true, dragOut: true)
            }

            if !swiping {
                if leftSwipeIntent || (!isOpen && horizontal && dx < 0) || openCloseDrag {
                    swiping = true
                    pendingTapDismiss = false
                    let began = onSwipeBegan
                    nextSwipeTurn {
                        began?()
                    }
                } else if canDragOut && absDy > 6 && absDy > absDx * 1.25 {
                    guard absDy >= 10 else {
                        return DragResult(consume: false, recognized: false, abandoned: false)
                    }
                    resetGestureState()
                    return DragResult(consume: true, recognized: false, abandoned: true, dragOut: true)
                } else if !isOpen && absDy > 6 && absDy > absDx * 1.25 {
                    // Clear vertical scroll / drag intent — stop watching this gesture.
                    resetGestureState()
                    return DragResult(consume: false, recognized: false, abandoned: true)
                } else if !isOpen && onDragOut != nil && dx > 4 {
                    // Rightward travel picks the message up. Wait a little so a shaky click stays a click.
                    guard dx >= 10, absDx >= absDy else {
                        return DragResult(consume: false, recognized: false, abandoned: false)
                    }
                    resetGestureState()
                    return DragResult(consume: true, recognized: false, abandoned: true, dragOut: true)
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
            lastTranslation = translation
            onChanged?(translation)
            return DragResult(consume: true, recognized: true, abandoned: false)
        }

        /// True once the pointer has left the message list on its leading side.
        private func isPastListEdge(_ event: NSEvent) -> Bool {
            let list = enclosingScrollView ?? self
            let rect = list.convert(list.bounds, to: nil)
            return event.locationInWindow.x < rect.minX - 8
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
            lastTranslation = wasSwiping ? absolute : (isOpen ? -revealWidth : 0)
            resetGestureState()

            if shouldTapDismiss {
                requestDismiss()
                // The press began on an open row, so closing it is the whole click.
                return true
            }
            guard wasSwiping else { return false }
            // Next run-loop turn so SwiftUI can clear isDragging before settle animation.
            nextSwipeTurn {
                ended?(absolute, predicted)
            }
            return true
        }

        func beginScrollTracking() {
            isScrollTracking = true
            tracking = false
            swiping = false
            scrollLockedHorizontal = false
            scrollAccumX = 0
            scrollAccumY = 0
            scrollStartTranslation = isOpen ? -revealWidth : 0
            lastTranslation = scrollStartTranslation
            pendingTapDismiss = false
            velocityX = 0
        }

        func recordInitialScroll(_ event: NSEvent) {
            scrollAccumX += Self.fingerTranslationDelta(from: event)
            scrollAccumY += event.scrollingDeltaY
        }

        func continueScrollTracking(_ event: NSEvent) -> DragResult {
            guard isScrollTracking else {
                return DragResult(consume: false, recognized: false, abandoned: false)
            }

            let fingerDX = Self.fingerTranslationDelta(from: event)
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
            scrollAccumX += fingerDX
            scrollAccumY += dy
            velocityX = fingerDX * 60

            var step = fingerDX
            if !scrollLockedHorizontal {
                let absX = abs(scrollAccumX)
                let absY = abs(scrollAccumY)
                let vertical = absY >= 3 && absY > absX
                let away = !isOpen && scrollAccumX >= 6 && absX > absY
                let undecided = absX + absY > 24
                let wantsOpen = !isOpen && scrollAccumX <= -6 && absX > absY
                let wantsCloseOrOpen = isOpen && absX >= 6 && absX >= absY
                if wantsOpen || wantsCloseOrOpen {
                    scrollLockedHorizontal = true
                    swiping = true
                    step = scrollAccumX
                    let began = onSwipeBegan
                    nextSwipeTurn {
                        began?()
                    }
                } else if vertical || away || undecided {
                    resetGestureState()
                    return DragResult(consume: false, recognized: false, abandoned: true)
                } else {
                    return DragResult(consume: false, recognized: false, abandoned: false)
                }
            }

            let next = min(0, max(-revealWidth, lastTranslation + step))
            lastTranslation = next
            onChanged?(next)
            return DragResult(consume: true, recognized: true, abandoned: false)
        }

        func endScrollTracking() -> Bool {
            let wasSwiping = scrollLockedHorizontal
            let absolute = lastTranslation
            let predicted = min(0, max(-revealWidth, absolute + velocityX * 0.08))
            let ended = onEnded
            lastTranslation = wasSwiping ? absolute : (isOpen ? -revealWidth : 0)
            resetGestureState()
            guard wasSwiping else { return false }
            nextSwipeTurn {
                ended?(absolute, predicted)
            }
            return true
        }

        func cancelScrollTracking() {
            settleFromHub()
        }

        /// Convert a trackpad scroll event into row translation (negative = slide left / open).
        /// With natural scrolling on, `scrollingDeltaX` already matches the fingers' motion
        /// (left is negative). With it off, AppKit reports the opposite, so invert then.
        /// Either way the message follows the fingers the same way a mouse drag does.
        static func fingerTranslationDelta(from event: NSEvent) -> CGFloat {
            let raw = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.deltaX * 12
            return event.isDirectionInvertedFromDevice ? raw : -raw
        }
    }
}

/// Runs `work` on the next main run-loop turn. `DispatchQueue.main` can be starved
/// while swipe input is streaming in, which held the slide back until the gesture ended.
func nextSwipeTurn(_ work: @escaping () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, work)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}
