import AppKit
import SwiftUI

/// Timeline clip tools for the Video and Audio editors. Letters match the tool menu.
enum VideoClipTool: String, CaseIterable, Identifiable {
    case select
    case trim
    case position
    case range
    case blade
    case zoom
    case hand

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .trim: return "Trim"
        case .position: return "Position"
        case .range: return "Range Selection"
        case .blade: return "Blade"
        case .zoom: return "Zoom"
        case .hand: return "Hand"
        }
    }

    var shortcut: String {
        switch self {
        case .select: return "A"
        case .trim: return "T"
        case .position: return "P"
        case .range: return "R"
        case .blade: return "B"
        case .zoom: return "Z"
        case .hand: return "H"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .trim: return "arrow.left.and.right"
        case .position: return "arrowtriangle.right.fill"
        case .range: return "rectangle.dashed"
        case .blade: return "scissors"
        case .zoom: return "magnifyingglass"
        case .hand: return "hand.raised"
        }
    }

    var allowsClipMove: Bool { self == .select || self == .position }
    var allowsClipTrim: Bool { self == .select || self == .trim }
    var allowsClipSelectTap: Bool { self == .select || self == .trim || self == .position }
    var allowsFadeAndOverlap: Bool { self == .select }
    var clipsAcceptHits: Bool {
        switch self {
        case .select, .trim, .position, .blade: return true
        case .range, .zoom, .hand: return false
        }
    }
    var usesPlayheadScrub: Bool {
        switch self {
        case .select, .trim, .position, .blade: return true
        case .range, .zoom, .hand: return false
        }
    }

    static func matching(shortcut key: String) -> VideoClipTool? {
        allCases.first { $0.shortcut.lowercased() == key }
    }
}

/// Sets the pointer over a Video or Audio timeline to match the current clip tool.
enum VideoClipToolCursor {
    static func apply(_ tool: VideoClipTool, optionZoomOut: Bool = false, dragging: Bool = false) {
        cursor(for: tool, optionZoomOut: optionZoomOut, dragging: dragging).set()
    }

    static func cursor(for tool: VideoClipTool, optionZoomOut: Bool = false, dragging: Bool = false) -> NSCursor {
        switch tool {
        case .select, .position:
            return .arrow
        case .trim:
            return .resizeLeftRight
        case .range:
            return .iBeam
        case .blade:
            return symbolCursor("scissors", hotSpot: NSPoint(x: 4, y: 14))
        case .zoom:
            return symbolCursor(optionZoomOut ? "minus.magnifyingglass" : "plus.magnifyingglass", hotSpot: NSPoint(x: 6, y: 6))
        case .hand:
            return dragging ? .closedHand : .openHand
        }
    }

    private static func symbolCursor(_ name: String, hotSpot: NSPoint) -> NSCursor {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: name)?
            .withSymbolConfiguration(config) else {
            return .arrow
        }
        image.size = NSSize(width: 18, height: 18)
        return NSCursor(image: image, hotSpot: hotSpot)
    }
}

/// Dark tool menu matching the Video timeline clip-tools reference.
struct VideoClipToolMenu: View {
    let current: VideoClipTool
    let accent: Color
    let onPick: (VideoClipTool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(VideoClipTool.allCases) { tool in
                Button {
                    onPick(tool)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18, alignment: .center)
                        Text(tool.title)
                            .font(.system(size: 13))
                        Spacer(minLength: 16)
                        Text(tool.shortcut)
                            .font(.system(size: 13, weight: .medium).monospaced())
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .foregroundStyle(Color.white.opacity(0.94))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(tool == current ? accent.opacity(0.28) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(tool.title) (\(tool.shortcut))")
            }
        }
        .padding(.vertical, 6)
        .frame(width: 228)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(white: 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 6)
    }
}

/// Letter shortcuts for Video and Audio clip tools. They act only while that editor is showing and no text field is focused.
@MainActor
enum VideoClipToolShortcuts {
    private static var monitor: Any?
    private static var visible = false
    static var menuOpen = false
    static var closeMenu: (() -> Void)?

    static func setVisible(_ shown: Bool) {
        let workspace = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? ""
        if shown {
            visible = true
        } else if workspace != "Video" && workspace != "Audio" {
            visible = false
            menuOpen = false
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                MainActor.assumeIsolated {
                    if visible {
                        NotificationCenter.default.post(name: .videoClipToolFlagsChanged, object: nil)
                    }
                }
                return event
            }
            let handled = MainActor.assumeIsolated { handle(event) }
            return handled ? nil : event
        }
    }

    private static func textHasFocus(_ window: NSWindow) -> Bool {
        var responder = window.firstResponder
        while let current = responder {
            if current is NSText || current is NSTextField || current is NSComboBox { return true }
            responder = current.nextResponder
        }
        return false
    }

    private static func handle(_ event: NSEvent) -> Bool {
        guard visible, NSApp.modalWindow == nil, let window = event.window, window.isKeyWindow,
              window.sheetParent == nil, window.attachedSheet == nil else { return false }
        let workspace = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? ""
        guard workspace == "Video" || workspace == "Audio" else { return false }
        if textHasFocus(window) { return false }
        if event.isARepeat { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        guard flags.isEmpty else { return false }
        if event.keyCode == 53, menuIsOpen(for: workspace) {
            closeMenus()
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        guard let tool = VideoClipTool.matching(shortcut: key) else { return false }
        if workspace == "Video" {
            VideoEditorSession.shared.clipTool = tool
            VideoEditorSession.shared.clipToolMenuOpen = false
        } else {
            AudioEditorSession.shared.clipTool = tool
            AudioEditorSession.shared.clipToolMenuOpen = false
        }
        return true
    }

    private static func menuIsOpen(for workspace: String) -> Bool {
        if workspace == "Video" { return VideoEditorSession.shared.clipToolMenuOpen }
        if workspace == "Audio" { return AudioEditorSession.shared.clipToolMenuOpen }
        return menuOpen
    }

    private static func closeMenus() {
        VideoEditorSession.shared.clipToolMenuOpen = false
        AudioEditorSession.shared.clipToolMenuOpen = false
        closeMenu?()
    }
}

extension Notification.Name {
    static let videoClipToolFlagsChanged = Notification.Name("com.whigumstyx.DagoDesk.videoClipToolFlagsChanged")
}

/// Brief magnetic hold when a moving clip end lines up with a clip end on another layer.
struct ClipEdgeSnapHold: Equatable {
    var target: TimeInterval
    var movingStart: Bool
    /// After a hold releases, ignore that same alignment until the raw edge leaves the snap zone.
    var releasedTarget: TimeInterval? = nil
}

enum ClipEdgeSnap {
    static func snappedStart(
        rawStart: TimeInterval,
        duration: TimeInterval,
        movingID: UUID,
        movingLayer: UUID,
        others: [(id: UUID, layer: UUID, start: TimeInterval, duration: TimeInterval)],
        threshold: TimeInterval,
        release: TimeInterval,
        hold: inout ClipEdgeSnapHold?
    ) -> TimeInterval {
        let rawEnd = rawStart + duration
        var ignoredTarget = hold?.releasedTarget
        if let current = hold, current.releasedTarget == nil {
            let rawEdge = current.movingStart ? rawStart : rawEnd
            if abs(rawEdge - current.target) <= release {
                let snapped = current.movingStart ? current.target : current.target - duration
                return max(0, snapped)
            }
            ignoredTarget = current.target
            hold = ClipEdgeSnapHold(target: current.target, movingStart: current.movingStart, releasedTarget: current.target)
        }

        if let released = ignoredTarget {
            let stillNear = abs(rawStart - released) <= threshold || abs(rawEnd - released) <= threshold
            if !stillNear {
                hold = nil
                ignoredTarget = nil
            }
        }

        var bestStart = max(0, rawStart)
        var bestHold: ClipEdgeSnapHold?
        var bestDistance = threshold + 1
        for other in others where other.id != movingID && other.layer != movingLayer {
            for edge in [other.start, other.start + other.duration] {
                if let ignoredTarget, abs(edge - ignoredTarget) < 0.0001 { continue }
                let startDistance = abs(rawStart - edge)
                if startDistance <= threshold, startDistance < bestDistance {
                    bestDistance = startDistance
                    bestStart = max(0, edge)
                    bestHold = ClipEdgeSnapHold(target: edge, movingStart: true)
                }
                let endDistance = abs(rawEnd - edge)
                if endDistance <= threshold, endDistance < bestDistance {
                    bestDistance = endDistance
                    bestStart = max(0, edge - duration)
                    bestHold = ClipEdgeSnapHold(target: edge, movingStart: false)
                }
            }
        }
        if let bestHold {
            hold = bestHold
            return bestStart
        }
        if ignoredTarget != nil {
            return max(0, rawStart)
        }
        hold = nil
        return bestStart
    }

    static func threshold(pixelsPerSecond: CGFloat) -> TimeInterval {
        TimeInterval(10 / max(pixelsPerSecond, 0.001))
    }

    static func release(pixelsPerSecond: CGFloat) -> TimeInterval {
        TimeInterval(18 / max(pixelsPerSecond, 0.001))
    }
}

/// Keeps a clip drag's origin and snap hold across SwiftUI gesture restarts.
final class ClipMoveDragMemory {
    static let video = ClipMoveDragMemory()
    static let audio = ClipMoveDragMemory()

    var videoEdit: TimelineClipEdit?
    var clipID: UUID?
    var originStart: TimeInterval = 0
    var mouseOriginX: CGFloat?
    var lastTranslationY: CGFloat = 0
    var hold: ClipEdgeSnapHold?

    func clear() {
        videoEdit = nil
        clipID = nil
        originStart = 0
        mouseOriginX = nil
        lastTranslationY = 0
        hold = nil
    }
}

struct VideoClipToolButtonAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}
