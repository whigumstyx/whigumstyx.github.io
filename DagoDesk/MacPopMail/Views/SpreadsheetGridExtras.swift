import AppKit
import SwiftUI

/// Spreadsheet toolbar buttons in the saved order, wrapping onto more rows when needed.
struct SheetToolbarItems<Content: View>: View {
    var bar: String
    var entries: [ButtonBarEntry]
    @ViewBuilder var content: (String) -> Content
    @ObservedObject private var layout = ButtonBarLayout.shared

    var body: some View {
        let ids = layout.visibleIDs(bar: bar, entries: entries)
        let groups = Dictionary(entries.map { ($0.id, $0.group) }, uniquingKeysWith: { a, _ in a })
        var items: [(key: String, id: String?)] = []
        for (index, id) in ids.enumerated() {
            if index > 0, groups[id] != groups[ids[index - 1]] { items.append(("divider-\(id)", nil)) }
            items.append((id, id))
        }
        return SheetWrapLayout(spacing: 2) {
            ForEach(items, id: \.key) { item in
                if let id = item.id {
                    content(id).buttonBarDragReorder(bar: bar, id: id, entries: entries)
                } else {
                    Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 20).padding(.horizontal, 2)
                }
            }
        }
    }
}

private struct SheetWrapLayout: Layout {
    var spacing: CGFloat

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: measure(subviews))
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = measure(subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = cachedSizes(cache, subviews)
        let natural = sizes.reduce(CGFloat(0)) { $0 + $1.width + spacing }
        var width = proposal.width ?? natural
        if !width.isFinite { width = natural }
        let placed = place(sizes, width: max(width, 120))
        return CGSize(width: width, height: placed.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let sizes = cachedSizes(cache, subviews)
        let placed = place(sizes, width: bounds.width)
        for (index, view) in subviews.enumerated() {
            let point = placed.points[index]
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(sizes[index]))
        }
    }

    private func place(_ sizes: [CGSize], width: CGFloat) -> (points: [CGPoint], height: CGFloat) {
        var points = Array(repeating: CGPoint.zero, count: sizes.count)
        var y: CGFloat = 0
        var start = 0
        while start < sizes.count {
            var end = start
            var used: CGFloat = 0
            var height: CGFloat = 0
            while end < sizes.count, end == start || used + sizes[end].width <= width + 0.5 {
                used += sizes[end].width + spacing
                height = max(height, sizes[end].height)
                end += 1
            }
            var x: CGFloat = 0
            for index in start..<end {
                points[index] = CGPoint(x: x, y: y + (height - sizes[index].height) / 2)
                x += sizes[index].width + spacing
            }
            y += height + spacing
            start = end
        }
        return (points, max(y - spacing, 0))
    }

    private func measure(_ subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    private func cachedSizes(_ cache: Cache, _ subviews: Subviews) -> [CGSize] {
        cache.sizes.count == subviews.count ? cache.sizes : measure(subviews)
    }
}

/// Toolbar icon that opens a menu of related commands.
struct SheetToolMenu<Items: View, Icon: View>: View {
    var help: String
    var active: Color? = nil
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 1) {
                icon().font(.system(size: 13, weight: .semibold)).accessibilityHidden(true)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).accessibilityHidden(true)
            }
            .frame(width: 38, height: 30)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(help)
        }
        .menuStyle(.button)
        .buttonStyle(OfficeToolbarButtonStyle(active: active != nil))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A small grid with one highlighted row or column and an add or remove mark.
struct SheetLineIcon: View {
    enum Mark { case before, after, remove, plain }
    var rows: Bool
    var mark: Mark

    private var shift: CGFloat {
        switch mark {
        case .before: return -4
        case .after: return 4
        default: return 0
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 1).opacity(0.7)
            Rectangle()
                .frame(width: rows ? 16 : 4, height: rows ? 4 : 16)
                .offset(x: rows ? 0 : shift, y: rows ? shift : 0)
        }
        .frame(width: 16, height: 16)
        .overlay(alignment: .bottomTrailing) {
            if mark != .plain {
                Image(systemName: mark == .remove ? "xmark.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(mark == .remove ? Color.red : Color.green, Color.white)
                    .offset(x: 4, y: 4)
            }
        }
    }
}

struct SheetActiveLineMenu: View {
    @ObservedObject var session: SpreadsheetSession
    var rows: Bool

    var body: some View {
        if rows {
            Button("Insert Rows Above") { session.insertRows(below: false) }
            Button("Insert Rows Below") { session.insertRows(below: true) }
            Button("Delete Rows") { session.deleteRow() }
        } else {
            Button("Insert Columns Before") { session.insertColumns(after: false) }
            Button("Insert Columns After") { session.insertColumns(after: true) }
            Button("Delete Columns") { session.deleteColumn() }
        }
        Divider()
        Button(rows ? "Height…" : "Width…") { session.begin(.lineSize(rows: rows)) }
        Button(rows ? "Optimal Height" : "Optimal Width") { session.fitLineSize(rows: rows) }
        Divider()
        Button(rows ? "Hide Rows" : "Hide Columns") { session.hideLines(rows: rows) }
        Button(rows ? "Show Rows" : "Show Columns") { session.showLines(rows: rows) }
            .disabled((rows ? session.extras.hiddenRows : session.extras.hiddenColumns).isEmpty)
    }
}

struct SheetPrintAreaMenu: View {
    @ObservedObject var session: SpreadsheetSession

    var body: some View {
        Button("Define Print Area") { session.definePrintArea() }
        Button("Edit Print Area…") { session.begin(.printArea) }
        Button("Clear Print Area") { session.setPrintArea(nil) }
            .disabled(session.extras.printArea == nil)
    }
}

/// The dropdown on an AutoFilter header cell.
struct SheetFilterButton: View {
    @ObservedObject var session: SpreadsheetSession
    var column: Int
    @State private var open = false

    var body: some View {
        let filtered = !session.hiddenFilterValues(column: column).isEmpty
        Button { open.toggle() } label: {
            Image(systemName: filtered ? "line.3.horizontal.decrease" : "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(filtered ? Color.white : Color.black)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 3).fill(filtered ? Color.blue : Color(white: 0.9)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.35), lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Filter \(SpreadsheetSession.columnName(column))")
        .accessibilityLabel("Filter column \(SpreadsheetSession.columnName(column))")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SheetFilterPanel(session: session, column: column) { open = false }
        }
    }
}

/// While a filter popover is open, typed keys belong to the popover.
enum SheetPopoverGuard {
    static var count = 0
    static var isOpen: Bool { count > 0 }
}

private struct SheetFilterPanel: View {
    let session: SpreadsheetSession
    var column: Int
    var close: () -> Void
    private let values: [String]
    @State private var hidden: Set<String>
    @State private var search = ""

    init(session: SpreadsheetSession, column: Int, close: @escaping () -> Void) {
        self.session = session
        self.column = column
        self.close = close
        values = session.filterValues(column: column)
        _hidden = State(initialValue: session.hiddenFilterValues(column: column))
    }

    private var shown: [String] {
        search.isEmpty ? values : values.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Sort Ascending") { sort(true) }
                Button("Sort Descending") { sort(false) }
            }
            TextField("Search values", text: $search).textFieldStyle(.roundedBorder)
            HStack {
                Button("Select All") { hidden.subtract(shown) }
                Button("Clear All") { hidden.formUnion(shown) }
            }
            .buttonStyle(.link)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(shown, id: \.self) { value in
                        Toggle(value.isEmpty ? "(empty)" : value, isOn: Binding(
                            get: { !hidden.contains(value) },
                            set: { on in if on { hidden.remove(value) } else { hidden.insert(value) } }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 200)
            buttons
        }
        .padding(12)
        .frame(width: 290)
        .onAppear { SheetPopoverGuard.count += 1 }
        .onDisappear { SheetPopoverGuard.count = max(0, SheetPopoverGuard.count - 1) }
    }

    private var buttons: some View {
        HStack {
            Button("Reset All Filters") {
                session.clearFilters()
                close()
            }
            Spacer()
            Button("Apply") {
                var next = hidden
                if !search.isEmpty { next = Set(values).subtracting(shown.filter { !hidden.contains($0) }) }
                session.setFilter(column: column, hidden: next.intersection(values))
                close()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func sort(_ ascending: Bool) {
        if let range = session.extras.filter?.range {
            session.sort(range, keys: [SheetSortKey(column: column, ascending: ascending)], hasHeader: true)
        }
        close()
    }
}

/// Hyperlink opener and print area lines on a cell.
struct SheetCellExtras: View {
    @ObservedObject var session: SpreadsheetSession
    var row: Int
    var column: Int

    var body: some View {
        ZStack {
            if let area = session.extras.printArea, area.contains(row: row, column: column) {
                SheetPrintAreaEdge(area: area, row: row, column: column).allowsHitTesting(false)
            }
            if session.hasFilterButton(row: row, column: column) {
                SheetFilterButton(session: session, column: column)
                    .padding(.trailing, 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            } else if let link = session.hyperlink(row: row, column: column) {
                Button { session.openHyperlink(row: row, column: column) } label: {
                    Image(systemName: "arrow.up.right.square.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.blue)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(link)")
                .accessibilityLabel("Open hyperlink")
                .padding(.trailing, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
    }
}

private struct SheetPrintAreaEdge: View {
    var area: SheetRange
    var row: Int
    var column: Int

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                func edge(_ a: CGPoint, _ b: CGPoint) { path.move(to: a); path.addLine(to: b) }
                if row == area.minRow { edge(CGPoint(x: 0, y: 1), CGPoint(x: w, y: 1)) }
                if row == area.maxRow { edge(CGPoint(x: 0, y: h - 1), CGPoint(x: w, y: h - 1)) }
                if column == area.minColumn { edge(CGPoint(x: 1, y: 0), CGPoint(x: 1, y: h)) }
                if column == area.maxColumn { edge(CGPoint(x: w - 1, y: 0), CGPoint(x: w - 1, y: h)) }
            }
            .stroke(Color.blue.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }
}

/// Charts floating over the grid.
struct SheetChartLayer: View {
    @ObservedObject var session: SpreadsheetSession
    var origin: CGPoint

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(session.extras.charts) { chart in
                SheetChartBox(session: session, chart: chart, origin: origin)
            }
        }
    }
}

private struct SheetChartBox: View {
    @ObservedObject var session: SpreadsheetSession
    var chart: SheetChart
    var origin: CGPoint
    @State private var move = CGSize.zero
    @State private var grow = CGSize.zero

    var body: some View {
        let z = session.zoom
        let width = max(180, CGFloat(chart.width) * z + grow.width)
        let height = max(120, CGFloat(chart.height) * z + grow.height)
        let selected = session.selectedChartID == chart.id
        SheetChartCanvas(chart: chart, data: session.chartData(chart))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .overlay { if selected { Rectangle().strokeBorder(Color.blue, lineWidth: 2) } }
            .overlay(alignment: .bottomTrailing) { if selected { resizeHandle } }
            .onTapGesture(count: 2) { session.dialog = .chart(chart, isNew: false) }
            .onTapGesture { pick() }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { value in
                        pick()
                        move = value.translation
                    }
                    .onEnded { value in
                        var next = chart
                        next.x = max(0, chart.x + Double(value.translation.width / z))
                        next.y = max(0, chart.y + Double(value.translation.height / z))
                        move = .zero
                        session.saveChart(next)
                    }
            )
            .contextMenu {
                Button("Edit Chart…") { session.dialog = .chart(chart, isNew: false) }
                Button("Delete Chart", role: .destructive) { session.deleteChart(chart.id) }
            }
            .accessibilityElement()
            .accessibilityLabel(chart.title.isEmpty ? "Chart" : "Chart \(chart.title)")
            .help("Drag to move, double-click to edit")
            .offset(x: CGFloat(chart.x) * z - origin.x + move.width, y: CGFloat(chart.y) * z - origin.y + move.height)
    }

    private var resizeHandle: some View {
        Rectangle()
            .fill(Color.blue)
            .frame(width: 10, height: 10)
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { grow = $0.translation }
                    .onEnded { value in
                        let z = session.zoom
                        var next = chart
                        next.width = Double(max(180, CGFloat(chart.width) * z + value.translation.width) / z)
                        next.height = Double(max(120, CGFloat(chart.height) * z + value.translation.height) / z)
                        grow = .zero
                        session.saveChart(next)
                    }
            )
    }

    private func pick() {
        session.commitFormula()
        session.selectedImageID = nil
        if session.selectedChartID != chart.id { session.selectedChartID = chart.id }
    }
}

/// One rectangular view onto part of the sheet.
struct SheetPane: Identifiable {
    var id: Int
    var rows: [Int]
    var columns: [Int]
    var showsRowHeaders = true
    var showsColumnHeaders = true
    var axes: Axis.Set = [.horizontal, .vertical]
    var xGroup: Int? = nil
    var yGroup: Int? = nil
    var startOffset = CGPoint.zero
    /// Scroll bar axes on view. Nil follows the pane's own scrolling axes.
    var scrollers: Axis.Set? = nil
    var rowOffsets: [CGFloat] = []
    var columnOffsets: [CGFloat] = []

    var space: String { "sheetGrid\(id)" }
    var left: CGFloat { showsRowHeaders ? 42 : 0 }
    var top: CGFloat { showsColumnHeaders ? 24 : 0 }
    var width: CGFloat { left + (columnOffsets.last ?? 0) }
    var height: CGFloat { top + (rowOffsets.last ?? 0) }
    var isPlain: Bool { id == 0 && xGroup == nil && yGroup == nil }

    @MainActor
    mutating func measure(_ session: SpreadsheetSession) {
        var cursor: CGFloat = 0
        rowOffsets = [0]
        for row in rows { cursor += session.rowHeight(row); rowOffsets.append(cursor) }
        cursor = 0
        columnOffsets = [0]
        for column in columns { cursor += session.columnWidth(column); columnOffsets.append(cursor) }
    }

    private func slot(_ value: CGFloat, _ offsets: [CGFloat]) -> Int {
        var low = 0
        var high = offsets.count - 2
        while low < high {
            let mid = (low + high + 1) / 2
            if offsets[mid] <= value { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func row(atY y: CGFloat) -> Int? {
        rows.isEmpty ? nil : rows[slot(max(y - top, 0), rowOffsets)]
    }

    func cell(at point: CGPoint, clamped: Bool = false) -> (row: Int, column: Int)? {
        guard !rows.isEmpty, !columns.isEmpty else { return nil }
        if !clamped, point.y < top || point.x < left { return nil }
        return (rows[slot(max(point.y - top, 0), rowOffsets)], columns[slot(max(point.x - left, 0), columnOffsets)])
    }

    func corner(row: Int, column: Int) -> CGPoint? {
        guard let r = rows.lastIndex(where: { $0 <= row }), let c = columns.lastIndex(where: { $0 <= column }),
              row <= (rows.last ?? -1) || rows.last == row, column <= (columns.last ?? -1),
              row >= (rows.first ?? 0), column >= (columns.first ?? 0) else { return nil }
        return CGPoint(x: left + columnOffsets[c + 1], y: top + rowOffsets[r + 1])
    }
}

struct SheetPaneLayout {
    var panes: [SheetPane]
    var across: Int
    var fixedWidth: CGFloat?
    var fixedHeight: CGFloat?
    var isSplit = false

    /// Content size that keeps this pane's scroll range even with the pane holding charts.
    func sharedExtent(for pane: SheetPane, chart: CGSize) -> CGSize {
        guard let last = panes.last, chart != .zero else { return .zero }
        var size = CGSize.zero
        if let x = pane.xGroup, x == last.xGroup, chart.width > last.width { size.width = chart.width - last.left + pane.left }
        if let y = pane.yGroup, y == last.yGroup, chart.height > last.height { size.height = chart.height - last.top + pane.top }
        return size
    }
}

extension SpreadsheetSession {
    func paneLayout() -> SheetPaneLayout {
        let rows = (0..<rowCount).filter { !isRowHidden($0) }
        let columns = (0..<columnCount).filter { !isColumnHidden($0) }
        func pane(_ id: Int, _ r: [Int], _ c: [Int]) -> SheetPane {
            var made = SheetPane(id: id, rows: r, columns: c)
            made.measure(self)
            return made
        }
        if let freeze = extras.freeze {
            let topRows = rows.filter { $0 < freeze.row }
            let restRows = rows.filter { $0 >= freeze.row }
            let leftColumns = columns.filter { $0 < freeze.column }
            let restColumns = columns.filter { $0 >= freeze.column }
            let hasTop = !topRows.isEmpty && !restRows.isEmpty
            let hasLeft = !leftColumns.isEmpty && !restColumns.isEmpty
            if hasTop || hasLeft {
                let rBands = hasTop ? [topRows, restRows] : [rows]
                let cBands = hasLeft ? [leftColumns, restColumns] : [columns]
                var panes: [SheetPane] = []
                for (ri, r) in rBands.enumerated() {
                    for (ci, c) in cBands.enumerated() {
                        var p = SheetPane(id: panes.count, rows: r, columns: c)
                        p.showsColumnHeaders = ri == 0
                        p.showsRowHeaders = ci == 0
                        p.measure(self)
                        p.axes = []
                        if ci == cBands.count - 1 { p.axes.insert(.horizontal); p.xGroup = 0 }
                        if ri == rBands.count - 1 { p.axes.insert(.vertical); p.yGroup = 0 }
                        let last = ci == cBands.count - 1 && ri == rBands.count - 1
                        p.scrollers = last ? p.axes : []
                        panes.append(p)
                    }
                }
                return SheetPaneLayout(panes: panes, across: cBands.count,
                                       fixedWidth: hasLeft ? panes[0].width : nil,
                                       fixedHeight: hasTop ? panes[0].height : nil)
            }
        }
        if let split = extras.split {
            let whole = pane(0, rows, columns)
            let yIndex = rows.firstIndex { $0 >= split.row } ?? 0
            let xIndex = columns.firstIndex { $0 >= split.column } ?? 0
            let hasTop = split.row > 0 && yIndex > 0
            let hasLeft = split.column > 0 && xIndex > 0
            if hasTop || hasLeft {
                let down = hasTop ? 2 : 1
                let across = hasLeft ? 2 : 1
                let startY = whole.rowOffsets[yIndex]
                let startX = whole.columnOffsets[xIndex]
                var panes: [SheetPane] = []
                for ri in 0..<down {
                    for ci in 0..<across {
                        var p = whole
                        p.id = panes.count
                        p.xGroup = ci
                        p.yGroup = ri
                        p.showsColumnHeaders = ri == 0
                        p.showsRowHeaders = ci == 0
                        p.startOffset = CGPoint(x: ci == 1 ? startX : 0, y: ri == 1 ? startY : 0)
                        p.scrollers = []
                        if ri == down - 1 { p.scrollers?.insert(.horizontal) }
                        if ci == across - 1 { p.scrollers?.insert(.vertical) }
                        panes.append(p)
                    }
                }
                return SheetPaneLayout(panes: panes, across: across,
                                       fixedWidth: hasLeft ? startX + 42 : nil,
                                       fixedHeight: hasTop ? startY + 24 : nil,
                                       isSplit: true)
            }
        }
        return SheetPaneLayout(panes: [pane(0, rows, columns)], across: 1)
    }
}

/// Keeps panes that share an axis scrolling together.
@MainActor
final class SheetScrollLinker {
    private struct Link {
        weak var view: NSScrollView?
        var x: Int?
        var y: Int?
        var token: NSObjectProtocol
    }
    private var links: [Int: Link] = [:]
    private var syncing = false

    func attach(_ scroll: NSScrollView, pane: SheetPane) {
        // Overlay scroll bars take no room, so linked panes keep the same scroll range.
        if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
        if let current = links[pane.id], current.view === scroll {
            if current.x == pane.xGroup, current.y == pane.yGroup { return }
        }
        detach(pane.id)
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        let id = pane.id
        let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(from: id) }
        }
        links[id] = Link(view: scroll, x: pane.xGroup, y: pane.yGroup, token: token)
        if pane.startOffset != .zero {
            let start = pane.startOffset
            for delay in [0.05, 0.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak scroll] in
                    guard let self, let scroll else { return }
                    self.set(scroll, origin: start)
                    self.sync(from: id)
                }
            }
        }
    }

    func detach(_ id: Int, from scroll: NSScrollView?) {
        guard let link = links[id], link.view == nil || link.view === scroll else { return }
        detach(id)
    }

    private func detach(_ id: Int) {
        if let link = links.removeValue(forKey: id) { NotificationCenter.default.removeObserver(link.token) }
    }

    private func sync(from id: Int) {
        guard !syncing, let source = links[id], let view = source.view else { return }
        syncing = true
        defer { syncing = false }
        let origin = view.contentView.bounds.origin
        for (other, link) in links where other != id {
            guard let target = link.view else { continue }
            var next = target.contentView.bounds.origin
            if let x = source.x, link.x == x { next.x = origin.x }
            if let y = source.y, link.y == y { next.y = origin.y }
            if next != target.contentView.bounds.origin { set(target, origin: next) }
        }
    }

    private func set(_ scroll: NSScrollView, origin: CGPoint) {
        let clip = scroll.contentView
        let bounds = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size))
        clip.scroll(to: bounds.origin)
        scroll.reflectScrolledClipView(clip)
    }
}

struct SheetScrollLink: NSViewRepresentable {
    var linker: SheetScrollLinker
    var pane: SheetPane

    func makeNSView(context: Context) -> SheetScrollLinkView { SheetScrollLinkView() }

    func updateNSView(_ view: SheetScrollLinkView, context: Context) {
        view.linker = linker
        view.pane = pane
        view.connect()
    }

    static func dismantleNSView(_ view: SheetScrollLinkView, coordinator: ()) {
        if let pane = view.pane { view.linker?.detach(pane.id, from: view.enclosingScrollView ?? view.scroll) }
    }
}

final class SheetScrollLinkView: NSView {
    var linker: SheetScrollLinker?
    var pane: SheetPane?
    weak var scroll: NSScrollView?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.connect() }
    }
    func connect() {
        guard let pane, let scroll = enclosingScrollView else { return }
        self.scroll = scroll
        linker?.attach(scroll, pane: pane)
    }
}

/// Find and Replace bar under the toolbar.
struct SheetFindBar: View {
    let session: SpreadsheetSession
    @Binding var findText: String
    var focus: FocusState<Bool>.Binding
    var close: () -> Void
    @State private var replacement = ""
    @State private var matchCase = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Find", text: $findText)
                    .textFieldStyle(.roundedBorder)
                    .focused(focus)
                    .onSubmit(find)
                    .searchClearButton($findText)
                    .frame(maxWidth: 280)
                    .background(SheetFieldFocuser())
                Button("Find Next", action: find)
                Toggle("Match case", isOn: $matchCase).toggleStyle(.checkbox)
                Spacer(minLength: 0)
                Button("Done", action: close)
            }
            HStack(spacing: 8) {
                TextField("Replace with", text: $replacement)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(replace)
                    .frame(maxWidth: 280)
                Button("Replace", action: replace).disabled(findText.isEmpty)
                Button("Replace All") { session.replaceAll(findText, with: replacement, matchCase: matchCase) }
                    .disabled(findText.isEmpty)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func find() { session.find(findText, matchCase: matchCase) }
    private func replace() { session.replaceCurrent(findText, with: replacement, matchCase: matchCase) }
}

/// Focuses the text field inside its bounds once the toolbar click that opened it has settled.
struct SheetFieldFocuser: NSViewRepresentable {
    func makeNSView(context: Context) -> SheetFieldFocuserView { SheetFieldFocuserView() }
    func updateNSView(_ view: SheetFieldFocuserView, context: Context) {}
}

final class SheetFieldFocuserView: NSView {
    private var scheduled = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !scheduled else { return }
        scheduled = true
        for delay in [0.05, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.focus() }
        }
    }

    private func focus() {
        guard let window, let content = window.contentView else { return }
        let area = convert(bounds, to: nil)
        guard let field = Self.field(in: content, area: area), field.currentEditor() == nil else { return }
        window.makeFirstResponder(field)
    }

    private static func field(in view: NSView, area: CGRect) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !field.isHiddenOrHasHiddenAncestor {
            let frame = field.convert(field.bounds, to: nil)
            if area.contains(CGPoint(x: frame.midX, y: frame.midY)) { return field }
        }
        for child in view.subviews {
            if let found = field(in: child, area: area) { return found }
        }
        return nil
    }
}
