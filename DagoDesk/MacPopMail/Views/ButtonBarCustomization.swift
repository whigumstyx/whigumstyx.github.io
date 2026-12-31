import AppKit
import SwiftUI

/// One button, menu, or picker that can be shown, hidden, or moved on a button bar.
struct ButtonBarEntry: Identifiable, Equatable {
    var id: String
    var title: String
    var group: Int = 0
}

/// Saved order and hidden buttons for each button bar.
@MainActor
final class ButtonBarLayout: ObservableObject {
    static let shared = ButtonBarLayout()

    @Published private var revision = 0

    func visibleIDs(bar: String, entries: [ButtonBarEntry]) -> [String] {
        _ = revision
        let hidden = hiddenIDs(bar: bar)
        return orderedIDs(bar: bar, entries: entries).filter { !hidden.contains($0) }
    }

    func orderedEntries(bar: String, entries: [ButtonBarEntry]) -> [ButtonBarEntry] {
        _ = revision
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return orderedIDs(bar: bar, entries: entries).compactMap { byID[$0] }
    }

    func isHidden(_ id: String, bar: String) -> Bool {
        _ = revision
        return hiddenIDs(bar: bar).contains(id)
    }

    func setHidden(_ hidden: Bool, id: String, bar: String) {
        var ids = hiddenIDs(bar: bar)
        if hidden {
            ids.insert(id)
        } else {
            ids.remove(id)
        }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: hiddenKey(bar))
        revision += 1
    }

    func move(id: String, by offset: Int, bar: String, entries: [ButtonBarEntry]) {
        var ids = orderedIDs(bar: bar, entries: entries)
        guard let index = ids.firstIndex(of: id) else { return }
        let next = index + offset
        guard ids.indices.contains(next) else { return }
        ids.swapAt(index, next)
        UserDefaults.standard.set(ids, forKey: orderKey(bar))
        revision += 1
    }

    /// Moves `id` to the place of `targetID`.
    func move(id: String, onto targetID: String, bar: String, entries: [ButtonBarEntry]) {
        guard id != targetID else { return }
        var ids = orderedIDs(bar: bar, entries: entries)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: targetID) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(to, ids.count))
        UserDefaults.standard.set(ids, forKey: orderKey(bar))
        revision += 1
    }

    static func dragPayload(bar: String, id: String) -> String {
        "dagodesk.buttonbar:\(bar):\(id)"
    }

    nonisolated static func draggedID(from payload: String, bar: String) -> String? {
        let prefix = "dagodesk.buttonbar:\(bar):"
        guard payload.hasPrefix(prefix) else { return nil }
        let id = String(payload.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    func reset(bar: String) {
        UserDefaults.standard.removeObject(forKey: orderKey(bar))
        UserDefaults.standard.removeObject(forKey: hiddenKey(bar))
        revision += 1
    }

    private func orderedIDs(bar: String, entries: [ButtonBarEntry]) -> [String] {
        let defaults = entries.map(\.id)
        let known = Set(defaults)
        var ids = (UserDefaults.standard.stringArray(forKey: orderKey(bar)) ?? []).filter { known.contains($0) }
        for id in defaults where !ids.contains(id) {
            if let catalogIndex = defaults.firstIndex(of: id), catalogIndex > 0,
               let previous = ids.firstIndex(of: defaults[catalogIndex - 1]) {
                ids.insert(id, at: previous + 1)
            } else {
                ids.append(id)
            }
        }
        return ids
    }

    private func hiddenIDs(bar: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenKey(bar)) ?? [])
    }

    private func orderKey(_ bar: String) -> String { "dagodesk.buttonBar.\(bar).order" }
    private func hiddenKey(_ bar: String) -> String { "dagodesk.buttonBar.\(bar).hidden" }
}

/// Buttons on one bar, in the saved order, with hidden buttons left out.
struct ButtonBarItems<Content: View>: View {
    var bar: String
    var entries: [ButtonBarEntry]
    var spacing: CGFloat = 4
    var showsDividers = false
    var wraps = false
    /// When set, items overlap like folder tabs.
    var overlap: CGFloat = 0
    @ViewBuilder var content: (String) -> Content

    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        let ids = layout.visibleIDs(bar: bar, entries: entries)
        let row: AnyLayout = {
            if overlap > 0 {
                return wraps
                    ? AnyLayout(WrappingOverlappingTabLayout(overlap: overlap))
                    : AnyLayout(OverlappingTabLayout(overlap: overlap))
            }
            return wraps
                ? AnyLayout(WrappingBarLayout(spacing: spacing, fillsWidth: false))
                : AnyLayout(HStackLayout(spacing: spacing))
        }()
        row {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                if showsDividers, index > 0, group(of: id) != group(of: ids[index - 1]) {
                    Divider().frame(height: 22)
                }
                content(id)
                    .buttonBarDragReorder(bar: bar, id: id, entries: entries)
                    .zIndex(overlap > 0 ? Double(ids.count - index) : 0)
            }
        }
    }

    private func group(of id: String) -> Int {
        entries.first(where: { $0.id == id })?.group ?? 0
    }
}

private struct WrappingBarGapKey: LayoutValueKey {
    static let defaultValue = false
}

/// Takes the free space on a `WrappingBarLayout` row, like a `Spacer`, and disappears once the bar wraps.
struct WrappingBarGap: View {
    var body: some View {
        Color.clear.frame(width: 0, height: 0).layoutValue(key: WrappingBarGapKey.self, value: true)
    }
}

/// Lays a button bar out on one row, and wraps its items onto more rows when the row is too narrow.
struct WrappingBarLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat = 6
    var fillsWidth = true

    struct Cache {
        var idealSizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(idealSizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.idealSizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        // Split views probe with a zero width; answer with the one-row height so the bar stays short.
        let limit = (proposal.width ?? 0) > 0 ? proposal.width! : .infinity
        let result = arrange(subviews, idealSizes: cachedIdealSizes(cache, subviews), width: limit)
        let width = fillsWidth && limit.isFinite ? limit : result.size.width
        return CGSize(width: width, height: result.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let result = arrange(subviews, idealSizes: cachedIdealSizes(cache, subviews), width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let frame = result.frames[index]
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func cachedIdealSizes(_ cache: Cache, _ subviews: Subviews) -> [CGSize] {
        cache.idealSizes.count == subviews.count ? cache.idealSizes : subviews.map { $0.sizeThatFits(.unspecified) }
    }

    private func arrange(_ subviews: Subviews, idealSizes: [CGSize], width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        let sizes = zip(subviews, idealSizes).map { subview, ideal -> CGSize in
            guard ideal.width > width else { return ideal }
            return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
        let gaps = subviews.filter { $0[WrappingBarGapKey.self] }.count
        let oneRow = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - gaps - 1))
        let gapWidth = oneRow <= width && width.isFinite && gaps > 0 ? (width - oneRow) / CGFloat(gaps) : 0
        let wrapped = oneRow > width

        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            let isGap = subviews[index][WrappingBarGapKey.self]
            if isGap && wrapped {
                frames.append(CGRect(x: x, y: y, width: 0, height: 0))
                continue
            }
            if x > 0, x + size.width > width + 0.5 {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            let itemWidth = isGap ? gapWidth : size.width
            frames.append(CGRect(x: x, y: y, width: itemWidth, height: size.height))
            x += isGap ? itemWidth : itemWidth + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        var start = 0
        while start < frames.count {
            var end = start
            var height: CGFloat = 0
            while end < frames.count, frames[end].minY == frames[start].minY {
                height = max(height, frames[end].height)
                end += 1
            }
            for i in start..<end { frames[i].origin.y += (height - frames[i].height) / 2 }
            start = end
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}

/// Folder-tab row that wraps onto more lines when the row is too narrow.
struct WrappingOverlappingTabLayout: Layout {
    var overlap: CGFloat
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = (proposal.width ?? 0) > 0 ? proposal.width! : .infinity
        return arrange(subviews, width: limit).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let frame = result.frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width + 0.5 {
                widest = max(widest, x + overlap)
                x = 0
                y += line + lineSpacing
                line = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += max(0, size.width - overlap)
            line = max(line, size.height)
        }
        if !sizes.isEmpty {
            widest = max(widest, max(0, x + overlap))
        }
        var start = 0
        while start < frames.count {
            var end = start
            var height: CGFloat = 0
            while end < frames.count, frames[end].minY == frames[start].minY {
                height = max(height, frames[end].height)
                end += 1
            }
            for i in start..<end {
                frames[i].origin.y += (height - frames[i].height) / 2
            }
            start = end
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
}

/// Right-click a button bar to choose which buttons it shows and the order they appear in.
struct CustomizableButtonBarModifier: ViewModifier {
    var bar: String
    var title: String
    var entries: [ButtonBarEntry]

    @State private var showingCustomize = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Customize Buttons…") { showingCustomize = true }
                Button("Reset Buttons") { ButtonBarLayout.shared.reset(bar: bar) }
            }
            .sheet(isPresented: $showingCustomize) {
                ButtonBarCustomizeSheet(bar: bar, title: title, entries: entries)
            }
    }
}

extension View {
    func customizableButtonBar(_ bar: String, title: String, entries: [ButtonBarEntry]) -> some View {
        modifier(CustomizableButtonBarModifier(bar: bar, title: title, entries: entries))
    }
}

struct ButtonBarCustomizeSheet: View {
    var bar: String
    var title: String
    var entries: [ButtonBarEntry]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Customize \(title)")
                .font(.headline)
            Text("Turn a button off to hide it. Drag a button, or use the arrows, to change the order.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(layout.orderedEntries(bar: bar, entries: entries)) { entry in
                        HStack(spacing: 8) {
                            Toggle(entry.title, isOn: Binding(
                                get: { !layout.isHidden(entry.id, bar: bar) },
                                set: { layout.setHidden(!$0, id: entry.id, bar: bar) }
                            ))
                            Spacer(minLength: 8)
                            Button {
                                layout.move(id: entry.id, by: -1, bar: bar, entries: entries)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .help("Move up")
                            Button {
                                layout.move(id: entry.id, by: 1, bar: bar, entries: entries)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .help("Move down")
                        }
                        .buttonBarDragReorder(bar: bar, id: entry.id, entries: entries)
                    }
                }
            }
            .frame(minHeight: 220)
            HStack {
                Button("Reset Buttons") { layout.reset(bar: bar) }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 360, minHeight: 420)
    }
}

/// Drag a button on its bar, or in the customize list, to change the order.
private struct ButtonBarDragReorderModifier: ViewModifier {
    var bar: String
    var id: String
    var entries: [ButtonBarEntry]

    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .background {
                // Behind the button so the pointer can highlight the button.
                ButtonBarDragSource(
                    bar: bar,
                    id: id,
                    entries: entries,
                    payload: ButtonBarLayout.dragPayload(bar: bar, id: id)
                )
                .allowsHitTesting(false)
            }
            .onDrop(of: [.text, .plainText], isTargeted: $targeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let payload = object as? String,
                          let dragged = ButtonBarLayout.draggedID(from: payload, bar: bar) else { return }
                    DispatchQueue.main.async {
                        ButtonBarLayout.shared.move(id: dragged, onto: id, bar: bar, entries: entries)
                    }
                }
                return true
            }
    }
}

extension View {
    func buttonBarDragReorder(bar: String, id: String, entries: [ButtonBarEntry]) -> some View {
        modifier(ButtonBarDragReorderModifier(bar: bar, id: id, entries: entries))
    }
}

/// Watches a button so a drag can reorder it. The press itself goes to the button.
private struct ButtonBarDragSource: NSViewRepresentable {
    var bar: String
    var id: String
    var entries: [ButtonBarEntry]
    var payload: String

    func makeNSView(context: Context) -> ButtonBarDragSourceView {
        let view = ButtonBarDragSourceView()
        view.bar = bar
        view.buttonID = id
        view.entries = entries
        view.payload = payload
        view.registerForDraggedTypes([.string])
        return view
    }

    func updateNSView(_ view: ButtonBarDragSourceView, context: Context) {
        view.bar = bar
        view.buttonID = id
        view.entries = entries
        view.payload = payload
    }

    static func dismantleNSView(_ view: ButtonBarDragSourceView, coordinator: ()) {
        view.unregister()
    }
}

private final class ButtonBarDragSourceView: NSView, NSDraggingSource {
    var bar = ""
    var buttonID = ""
    var entries: [ButtonBarEntry] = []
    var payload = ""

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The button underneath receives the click.
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            unregister()
        } else {
            ButtonBarDragHub.shared.register(self)
        }
    }

    func unregister() {
        ButtonBarDragHub.shared.unregister(self)
    }

    /// True when this button is on screen and the press landed on it.
    func containsVisiblePress(_ windowPoint: NSPoint) -> Bool {
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return false }
        guard isVisuallyVisible else { return false }
        let local = convert(windowPoint, from: nil)
        guard visibleRect.contains(local) else { return false }
        return bounds.contains(local)
    }

    func beginDrag(from event: NSEvent) {
        let item = NSPasteboardItem()
        item.setString(payload, forType: .string)
        let dragging = NSDraggingItem(pasteboardWriter: item)
        dragging.setDraggingFrame(bounds, contents: dragImage())
        beginDraggingSession(with: [dragging], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .move
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedID(from: sender) == nil ? [] : .move
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let dragged = draggedID(from: sender) else { return false }
        MainActor.assumeIsolated {
            ButtonBarLayout.shared.move(id: dragged, onto: buttonID, bar: bar, entries: entries)
        }
        return true
    }

    private func draggedID(from sender: NSDraggingInfo) -> String? {
        guard let payload = sender.draggingPasteboard.string(forType: .string) else { return nil }
        return ButtonBarLayout.draggedID(from: payload, bar: bar)
    }

    private var isVisuallyVisible: Bool {
        var node: NSView? = self
        while let current = node {
            if current.isHidden { return false }
            if current.alphaValue < 0.05 { return false }
            if let layer = current.layer, layer.isHidden || layer.opacity < 0.05 { return false }
            node = current.superview
        }
        return true
    }

    private func dragImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        bounds.fill()
        image.unlockFocus()
        return image
    }
}

/// Starts a button-bar drag after the press moves, and leaves a still click for the button.
@MainActor
private final class ButtonBarDragHub {
    static let shared = ButtonBarDragHub()

    private let views = NSHashTable<ButtonBarDragSourceView>.weakObjects()
    private var monitor: Any?
    private weak var pressed: ButtonBarDragSourceView?
    private var mouseDownEvent: NSEvent?
    private var didDrag = false

    func register(_ view: ButtonBarDragSourceView) {
        views.add(view)
        installMonitorIfNeeded()
    }

    func unregister(_ view: ButtonBarDragSourceView) {
        views.remove(view)
        if pressed === view {
            pressed = nil
            mouseDownEvent = nil
            didDrag = false
        }
        if views.allObjects.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            pressed = button(at: event.locationInWindow, in: event.window)
            if pressed != nil, Self.isTextInput(at: event.locationInWindow, in: event.window) { pressed = nil }
            mouseDownEvent = pressed == nil ? nil : event
            didDrag = false
            return event
        case .leftMouseDragged:
            guard let pressed, let start = mouseDownEvent else { return event }
            if didDrag { return nil }
            let dx = event.locationInWindow.x - start.locationInWindow.x
            let dy = event.locationInWindow.y - start.locationInWindow.y
            guard hypot(dx, dy) >= 4 else { return event }
            didDrag = true
            pressed.beginDrag(from: start)
            return nil
        case .leftMouseUp:
            let swallow = didDrag
            pressed = nil
            mouseDownEvent = nil
            didDrag = false
            return swallow ? nil : event
        default:
            return event
        }
    }

    /// Leaves drags that start in a text field to select that field's text.
    private static func isTextInput(at windowPoint: NSPoint, in window: NSWindow?) -> Bool {
        guard let content = window?.contentView else { return false }
        let local = content.superview?.convert(windowPoint, from: nil) ?? windowPoint
        guard let hit = content.hitTest(local) else { return false }
        if let field = hit as? NSTextField { return field.isEditable }
        return hit is NSTextView
    }

    private func button(at windowPoint: NSPoint, in window: NSWindow?) -> ButtonBarDragSourceView? {
        guard let window else { return nil }
        let matches = views.allObjects.filter { view in
            view.window === window && view.containsVisiblePress(windowPoint)
        }
        return matches.min { lhs, rhs in
            lhs.bounds.width * lhs.bounds.height < rhs.bounds.width * rhs.bounds.height
        }
    }
}
