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

    @State private var dragOrigin: CGFloat?

    var body: some View {
        Rectangle()
            .fill(hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 2)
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
    }
}

/// Stops the window from becoming narrower than the fixed columns.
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
            let minimum = NSSize(width: width, height: max(window.minSize.height, 600))
            window.minSize = minimum
            if window.frame.width + 0.5 < width {
                var frame = window.frame
                frame.size.width = width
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

    static let mailboxDefault: Double = 220
    static let messageListDefault: Double = 360
    static let rightRailDefault: Double = 200
    static let addressListsDefault: Double = 200
    static let addressRosterDefault: Double = 280
    static let calendarSidebarDefault: Double = 232
    static let calendarTasksDefault: Double = 200
    static let composeBodyHeightDefault: Double = 200
    static let savedWebsitesDefault: Double = 240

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
