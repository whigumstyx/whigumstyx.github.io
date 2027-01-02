import AppKit
import SwiftUI

/// Thin vertical drag strip between columns. Widths are typically backed by `@AppStorage`.
struct ColumnResizeHandle: View {
    @Binding var width: CGFloat
    var minWidth: CGFloat
    var maxWidth: CGFloat
    /// When `true` (default), dragging right grows the column (handle on the column’s trailing edge).
    /// When `false`, dragging left grows the column (handle on the leading edge of a trailing rail).
    var growsWithPositiveTranslation: Bool = true
    var hairline: Color
    var helpText: String = "Drag to resize"
    /// Width of the drag strip. The drawn line stays one point wide.
    var hitWidth: CGFloat = 5
    var castsShadow: Bool = true

    @State private var dragOrigin: CGFloat?

    var body: some View {
        Rectangle()
            .fill(hairline)
            .frame(width: 1)
            .lineShadow(.right, enabled: castsShadow)
            .frame(width: max(hitWidth, 5))
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragOrigin == nil {
                            dragOrigin = width
                        }
                        let origin = dragOrigin ?? width
                        let delta = growsWithPositiveTranslation
                            ? value.translation.width
                            : -value.translation.width
                        width = min(maxWidth, max(minWidth, origin + delta))
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                    }
            )
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .help(helpText)
            .accessibilityLabel(helpText)
            .zIndex(castsShadow ? 1 : 0)
    }
}

private struct WindowContentWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct WorkspacePaneWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Width of the main window content, used to keep the right rail inside the window.
    var windowContentWidth: CGFloat {
        get { self[WindowContentWidthKey.self] }
        set { self[WindowContentWidthKey.self] = newValue }
    }

    /// Width of the current workspace pane, used to keep side columns inside that pane.
    var workspacePaneWidth: CGFloat {
        get { self[WorkspacePaneWidthKey.self] }
        set { self[WorkspacePaneWidthKey.self] = newValue }
    }
}

/// Measures the window content and passes that width to the layout.
struct WindowWidthReader<Content: View>: View {
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            content(geo.size.width)
                .environment(\.windowContentWidth, geo.size.width)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// Measures one workspace and passes that width to its columns.
struct WorkspacePaneReader<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            content()
                .environment(\.workspacePaneWidth, geo.size.width)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// Fits the mailbox and message list to the mail pane.
struct MailColumnSplit<Content: View>: View {
    var mailboxWidth: CGFloat
    var listWidth: CGFloat
    @ViewBuilder var content: (CGFloat, CGFloat) -> Content
    @Environment(\.workspacePaneWidth) private var paneWidth

    var body: some View {
        let widths = ColumnFit.fittedWidths(
            available: paneWidth,
            preferred: [mailboxWidth, listWidth],
            minimum: [ColumnLayoutStorage.mailboxMin, ColumnLayoutStorage.messageListMin],
            reserved: ColumnFit.handle * 2 + 200
        )
        content(widths[0], widths[1])
    }
}

/// Column widths that stay inside the window when it is resized.
enum ColumnFit {
    static let handle: CGFloat = 5
    static let floor: CGFloat = 56

    /// Caps one column so the rest of the pane keeps `reserved` points.
    static func cappedWidth(
        preferred: CGFloat,
        minimum: CGFloat,
        containerWidth: CGFloat,
        reserved: CGFloat
    ) -> CGFloat {
        guard containerWidth > 0 else { return preferred }
        let allowed = max(floor, containerWidth - reserved)
        let lower = min(minimum, allowed)
        return min(preferred, max(lower, allowed))
    }

    /// Shrinks fixed columns toward their minimums, then toward `floor`, so the flexible page stays visible.
    static func fittedWidths(
        available: CGFloat,
        preferred: [CGFloat],
        minimum: [CGFloat],
        reserved: CGFloat
    ) -> [CGFloat] {
        guard preferred.count == minimum.count else { return preferred }
        guard available > 0 else { return preferred }
        let preferredSum = preferred.reduce(0, +) + reserved
        if available + 0.5 >= preferredSum { return preferred }

        var widths = preferred
        var deficit = preferredSum - available
        let slacks = zip(preferred, minimum).map { max(0, $0 - $1) }
        let slackSum = slacks.reduce(0, +)
        if slackSum > 0 {
            let used = min(deficit, slackSum)
            for index in widths.indices {
                widths[index] -= used * slacks[index] / slackSum
            }
            deficit -= used
        }
        if deficit > 0 {
            let shrinkable = widths.map { max(0, $0 - floor) }
            let shrinkSum = shrinkable.reduce(0, +)
            if shrinkSum > 0 {
                let used = min(deficit, shrinkSum)
                for index in widths.indices {
                    widths[index] -= used * shrinkable[index] / shrinkSum
                }
            }
        }
        return widths.map { max(floor, $0) }
    }
}

/// Keeps the window on screen and lets it narrow. Columns fit the new width.
struct WindowMinimumWidth: NSViewRepresentable {
    var width: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            let screenWidth = visible?.width ?? width
            let screenHeight = visible?.height ?? 600
            let minimumWidth = min(max(width, 640), screenWidth)
            let minimumHeight = min(600, screenHeight)
            let minimum = NSSize(width: minimumWidth, height: minimumHeight)
            window.minSize = minimum
            window.contentMinSize = minimum

            guard let visible, !window.inLiveResize, !window.styleMask.contains(.fullScreen) else { return }
            var frame = window.frame
            var changed = false
            if frame.width > visible.width + 0.5 {
                frame.size.width = visible.width
                changed = true
            }
            if frame.height > visible.height + 0.5 {
                frame.size.height = visible.height
                changed = true
            }
            if frame.maxX > visible.maxX + 0.5 {
                frame.origin.x = visible.maxX - frame.width
                changed = true
            }
            if frame.minX < visible.minX - 0.5 {
                frame.origin.x = visible.minX
                changed = true
            }
            if frame.maxY > visible.maxY + 0.5 {
                frame.origin.y = visible.maxY - frame.height
                changed = true
            }
            if frame.minY < visible.minY - 0.5 {
                frame.origin.y = visible.minY
                changed = true
            }
            if changed {
                window.setFrame(frame, display: true)
            }
        }
    }
}

/// Persisted column widths for the main Email layout (and Address Book panes).
enum ColumnLayoutStorage {
    static let mailboxWidthKey = "dagomail.layout.mailboxColumnWidth"
    static let messageListWidthKey = "dagomail.layout.messageListColumnWidth"
    static let rightRailWidthKey = "dagomail.layout.rightRailColumnWidth"
    static let addressListsWidthKey = "dagomail.layout.addressListsColumnWidth"
    static let addressRosterWidthKey = "dagomail.layout.addressRosterColumnWidth"
    static let calendarSidebarWidthKey = "dagomail.layout.calendarSidebarColumnWidth"
    static let calendarTasksWidthKey = "dagomail.layout.calendarTasksColumnWidth"
    static let composeBodyHeightKey = "dagomail.layout.composeBodyHeight"
    static let savedWebsitesWidthKey = "dagomail.layout.savedWebsitesColumnWidth"
    static let pdfPagesWidthKey = "dagomail.layout.pdfPagesColumnWidth"

    static let mailboxDefault: Double = 220
    static let messageListDefault: Double = 360
    static let rightRailDefault: Double = 200
    static let addressListsDefault: Double = 200
    static let addressRosterDefault: Double = 280
    static let calendarSidebarDefault: Double = 232
    static let calendarTasksDefault: Double = 200
    static let composeBodyHeightDefault: Double = 200
    static let savedWebsitesDefault: Double = 240
    static let pdfPagesDefault: Double = 132

    static let mailboxMin: CGFloat = 180
    static let mailboxMax: CGFloat = 320
    static let messageListMin: CGFloat = 260
    static let messageListMax: CGFloat = 520
    static let rightRailMin: CGFloat = 160
    static let rightRailMax: CGFloat = 360
    static let addressListsMin: CGFloat = 140
    static let addressListsMax: CGFloat = 280
    static let addressRosterMin: CGFloat = 220
    static let addressRosterMax: CGFloat = 420
    static let calendarSidebarMin: CGFloat = 180
    static let calendarSidebarMax: CGFloat = 320
    static let calendarTasksMin: CGFloat = 160
    static let calendarTasksMax: CGFloat = 320
    static let savedWebsitesMin: CGFloat = 180
    static let savedWebsitesMax: CGFloat = 360
    static let pdfPagesMin: CGFloat = 112
    static let pdfPagesMax: CGFloat = 420

    /// Coerce a persisted width back into range. Zero / NaN / junk resets to the default
    /// so a bad AppStorage value cannot collapse a whole column (blank Calendar, etc.).
    static func sanitizedWidth(
        _ stored: Double,
        min: CGFloat,
        max: CGFloat,
        default defaultWidth: Double
    ) -> CGFloat {
        let value = CGFloat(stored)
        guard value.isFinite, value > 0 else { return CGFloat(defaultWidth) }
        return Swift.min(max, Swift.max(min, value))
    }
}
