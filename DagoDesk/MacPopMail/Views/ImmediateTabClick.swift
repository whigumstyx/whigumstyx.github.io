import AppKit
import SwiftUI

/// Selects a tab on mouse-down. A SwiftUI button waits for mouse-up, and `.onDrag`
/// can wait longer while macOS decides whether the press is a drag.
/// The click is not consumed, so tab dragging still starts from the same press.
struct ImmediateTabClick: NSViewRepresentable {
    var stackOrder: Double
    var isEnabled: Bool = true
    var action: () -> Void

    func makeNSView(context: Context) -> ImmediateTabClickView {
        let view = ImmediateTabClickView()
        view.stackOrder = stackOrder
        view.isClickEnabled = isEnabled
        view.action = action
        return view
    }

    func updateNSView(_ nsView: ImmediateTabClickView, context: Context) {
        nsView.stackOrder = stackOrder
        nsView.isClickEnabled = isEnabled
        nsView.action = action
    }

    static func dismantleNSView(_ nsView: ImmediateTabClickView, coordinator: ()) {
        nsView.unregister()
    }
}

final class ImmediateTabClickView: NSView {
    var stackOrder: Double = 0
    var isClickEnabled = true
    var action: (() -> Void)?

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
        return bounds.contains(local)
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        guard let window = event.window else { return }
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
        }) else { return }
        winner.action?()
    }
}
