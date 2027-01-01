import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum RightRailTab: String, CaseIterable, Identifiable {
    case weather = "Weather"
    case games = "Games"
    case messages = "Messages"

    var id: String { rawValue }

    static let dragType = UTType(exportedAs: "com.whigumstyx.dagodesk.right-rail-tab")

    static func storedOrder(_ tabs: [RightRailTab]) -> String {
        tabs.map(\.rawValue).joined(separator: ",")
    }

    /// The saved order, followed by any tab it does not mention.
    static func order(from stored: String) -> [RightRailTab] {
        var tabs: [RightRailTab] = []
        for token in stored.split(separator: ",") {
            if let tab = RightRailTab(rawValue: String(token)), !tabs.contains(tab) {
                tabs.append(tab)
            }
        }
        return tabs + allCases.filter { !tabs.contains($0) }
    }

    var systemImage: String {
        switch self {
        case .weather: return "cloud.sun.fill"
        case .games: return "gamecontroller.fill"
        case .messages: return "message.fill"
        }
    }
}

/// Each page's selected tab and whether the trailing column is open.
enum RightRailPageStates {
    struct PageState: Codable, Equatable {
        var tab: String
        var isExpanded: Bool
    }

    static let storageKey = "dagomail.rightRailPageStates"
    static let pages = ["Email", "Address Book", "Calendar", "Browser"]

    /// The setting every page shared before each page had its own.
    private static var shared: PageState {
        let defaults = UserDefaults.standard
        return PageState(
            tab: defaults.string(forKey: "dagomail.rightRailTab") ?? "Weather",
            isExpanded: defaults.object(forKey: "dagomail.linksColumnExpanded") as? Bool ?? true
        )
    }

    private static func decode(_ stored: String) -> [String: PageState] {
        (try? JSONDecoder().decode([String: PageState].self, from: Data(stored.utf8))) ?? [:]
    }

    static func state(for page: String, in stored: String) -> PageState {
        decode(stored)[page] ?? shared
    }

    /// Stores the shared setting for every page that has none yet, then applies `change` to `page`.
    static func updating(_ stored: String, page: String, _ change: (inout PageState) -> Void = { _ in }) -> String {
        var states = decode(stored)
        let seed = shared
        for name in pages where states[name] == nil {
            states[name] = seed
        }
        var state = states[page] ?? seed
        change(&state)
        states[page] = state
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(states), let raw = String(data: data, encoding: .utf8) else { return stored }
        return raw
    }
}

/// Collapsible trailing column with **Weather**, **Games**, and **Messages** tabs.
struct RightSideRail: View {
    /// The workspace showing this column. Each one keeps its own tab and open state.
    var page: String

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.windowContentWidth) private var windowContentWidth

    private let collapsedWidth: CGFloat = 48

    @AppStorage(RightRailPageStates.storageKey) private var pageStatesRaw = "{}"
    @AppStorage(ColumnLayoutStorage.rightRailWidthKey) private var expandedWidthStorage = ColumnLayoutStorage.rightRailDefault
    @AppStorage(RightSidebarTitles.railTabTitlesKey) private var tabTitlesRaw = "{}"
    /// Saved left-to-right order of the tabs.
    @AppStorage("dagomail.rightRailTabOrder") private var tabOrderRaw =
        RightRailTab.storedOrder(RightRailTab.allCases)
    @State private var draggedTab: RightRailTab?
    @State private var dropTargetTab: RightRailTab?
    /// Tab under the pointer, for the light hover fill.
    @State private var hoveredTab: RightRailTab?

    @State private var renameTab: RightRailTab?
    @State private var renameText = ""

    private var expandedWidth: CGFloat {
        get { CGFloat(expandedWidthStorage) }
        nonmutating set { expandedWidthStorage = Double(newValue) }
    }

    private var isExpanded: Bool {
        get { RightRailPageStates.state(for: page, in: pageStatesRaw).isExpanded }
        nonmutating set {
            pageStatesRaw = RightRailPageStates.updating(pageStatesRaw, page: page) { $0.isExpanded = newValue }
        }
    }

    private var tabRaw: String {
        get { RightRailPageStates.state(for: page, in: pageStatesRaw).tab }
        nonmutating set {
            pageStatesRaw = RightRailPageStates.updating(pageStatesRaw, page: page) { $0.tab = newValue }
        }
    }

    private var selectedTab: RightRailTab {
        get { RightRailTab(rawValue: tabRaw) ?? .weather }
        nonmutating set { tabRaw = newValue.rawValue }
    }

    private var railFontColumn: SidebarFontColumn {
        switch selectedTab {
        case .weather: return .rightRailWeather
        case .games: return .rightRailGames
        case .messages: return .rightRailMessages
        }
    }

    private var isTron: Bool {
        appearance.themeTemplate == .tron
    }

    private var leadingHairline: Color {
        isTron ? ForecastPalette.line : Color(nsColor: .separatorColor)
    }

    private var collapsedStripWidth: CGFloat {
        max(collapsedWidth, appearance.sidebarBarFontSize(.rightRail) + 34)
    }

    /// Width shown in the window. The stored width returns when the window is wide enough.
    private var displayedExpandedWidth: CGFloat {
        ColumnFit.cappedWidth(
            preferred: expandedWidth,
            minimum: ColumnLayoutStorage.rightRailMin,
            containerWidth: windowContentWidth,
            reserved: 360
        )
    }

    /// Resize handle is 1pt plus 2pt of padding on each side.
    private var expandedColumnWidth: CGFloat {
        displayedExpandedWidth + 5
    }

    var body: some View {
        RightSidebarSlide(
            isExpanded: isExpanded,
            collapsedWidth: collapsedStripWidth,
            expandedWidth: expandedColumnWidth
        ) {
            expandedColumn
        } collapsed: {
            collapsedStrip
        }
        .animation(.easeInOut(duration: 0.15), value: tabRaw)
        .onAppear {
            let seeded = RightRailPageStates.updating(pageStatesRaw, page: page)
            if seeded != pageStatesRaw { pageStatesRaw = seeded }
        }
        .overlay {
            SidebarBorderLights()
        }
        .overlappingRightSidebar(stackOrder: 2)
        .sheet(item: $renameTab) { tab in
            RightSidebarRenameSheet(
                title: "Rename Bar",
                text: $renameText,
                onCancel: { renameTab = nil },
                onSave: { saveRename(tab) }
            )
            .onAppear {
                if renameText.isEmpty {
                    renameText = displayName(for: tab)
                }
            }
        }
    }

    private var collapsedStrip: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(RightSidebarMotion.animation) {
                    isExpanded = true
                }
            } label: {
                VStack(spacing: 12) {
                    ColumnChevron(
                        pointsLeft: true,
                        color: isTron ? ForecastPalette.cyanSoft : Color.secondary
                    )
                        .frame(width: 32, height: 32)
                        .padding(.top, 10)

                    EmbeddedSidebarName(
                        text: displayName(for: selectedTab),
                        font: appearance.sidebarBarFont(.rightRail, weight: .semibold),
                        vertical: true
                    )
                    .frame(height: 140, alignment: .top)

                    Spacer(minLength: 0)
                }
                .frame(width: collapsedStripWidth)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(displayName(for: selectedTab))")
            .contextMenu {
                barMenu(for: selectedTab)
            }
        }
        .background(railBackground)
    }

    private var expandedColumn: some View {
        HStack(spacing: 0) {
            ColumnResizeHandle(
                width: Binding(
                    get: { expandedWidth },
                    set: { expandedWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.rightRailMin,
                maxWidth: ColumnLayoutStorage.rightRailMax,
                growsWithPositiveTranslation: false,
                hairline: leadingHairline,
                helpText: "Drag to resize Weather, Games, and Messages",
                castsShadow: false
            )

            VStack(alignment: .leading, spacing: 0) {
                header

                Divider()
                    .overlay(isTron ? ForecastPalette.line : Color(nsColor: .separatorColor))
                    .lineShadow()

                tabContent

                SidebarColumnFontControls(appearance: appearance, column: railFontColumn)
                    .padding(.trailing, windowEdgeInset)
            }
            .frame(width: displayedExpandedWidth)
            .frame(maxHeight: .infinity)
        }
        .background(railBackground)
        .dagoLayoutOutline(
            appearance.themeTemplate.linksOutline,
            enabled: appearance.showsLayoutOutlines
        )
    }

    /// Extra room between the column’s content and the right edge of the window,
    /// about the same as the Mailboxes sidebar’s left inset.
    private let windowEdgeInset: CGFloat = 16

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .weather:
            RenoForecastView(layout: .vertical, trailingInset: windowEdgeInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .games:
            GameWeaverGamesRail(embedded: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, windowEdgeInset)
        case .messages:
            MessagesRailView(isRailOpen: isExpanded)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.trailing, windowEdgeInset)
        }
    }

    /// Tabs on the left, and a fixed slot for the close arrow on their right.
    private var header: some View {
        HStack(spacing: RightRailHeaderMetrics.spacing) {
            tabStrip
            closeButton
        }
        .padding(.leading, RightRailHeaderMetrics.leadingInset)
        .padding(.trailing, RightRailHeaderMetrics.inset + windowEdgeInset)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
        .contextMenu {
            barMenu(for: selectedTab)
        }
    }

    private var tabRowWidth: CGFloat {
        RightRailHeaderMetrics.tabRowWidth(in: displayedExpandedWidth - windowEdgeInset)
    }

    private var tabStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                tabRow
            }
            .onAppear {
                revealSelectedTab(proxy)
            }
            .onChange(of: tabRaw) { _, _ in
                withAnimation(.easeInOut(duration: 0.15)) {
                    proxy.scrollTo(tabRaw)
                }
            }
            .onChange(of: isExpanded) { _, expanded in
                if expanded { revealSelectedTab(proxy) }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private func revealSelectedTab(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            proxy.scrollTo(tabRaw)
        }
    }

    private var orderedTabs: [RightRailTab] {
        RightRailTab.order(from: tabOrderRaw)
    }

    private var tabRow: some View {
        let tabs = orderedTabs
        return RightRailTabLayout(overlap: FolderTabShape.defaultFlare * 2, availableWidth: tabRowWidth) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                let stack = Double(tabs.count - index)
                reorderableTab(tab, stack: stack)
                    .tabWidthEase(animateFromZero: false)
                    .zIndex(stack + (railTabInsertionEdge(for: tab) != nil ? 100 : 0))
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, RightRailHeaderMetrics.outlineRoom)
    }

    private var closeButton: some View {
        Button {
            withAnimation(RightSidebarMotion.animation) {
                isExpanded = false
            }
        } label: {
            ColumnChevron(
                pointsLeft: false,
                color: isTron ? ForecastPalette.cyanSoft : Color.secondary
            )
                .frame(width: RightRailHeaderMetrics.closeSize, height: RightRailHeaderMetrics.closeSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .layoutPriority(1)
        .zIndex(1)
        .help("Close column")
    }

    private func tabButton(_ tab: RightRailTab) -> some View {
        let active = selectedTab == tab
        let shape = FolderTabShape()
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let hovering = hoveredTab == tab
        let fillColor: Color = {
            if active {
                // Two-thirds more transparent than the earlier frosted fill.
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            if hovering {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
            }
            return Color.primary.opacity(0.1)
        }()
        return Button {
            tabRaw = tab.rawValue
        } label: {
            HStack(spacing: 4) {
                tabIcon(tab)
                Text(displayName(for: tab))
                    .font(appearance.sidebarBarFont(.rightRail, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(railBackground)
                shape.fill(fillColor)
                if active {
                    shape.fill(Color.white.opacity(darkChrome ? 0.14 / 3 : 0.1 / 3))
                }
                FolderTabOutline()
                    .stroke(
                        active ? Color.white : Color.white.opacity(0.82),
                        style: StrokeStyle(lineWidth: active ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .overlay {
            if let edge = railTabInsertionEdge(for: tab) {
                TabReorderWhiteLine(edge: edge)
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help("\(displayName(for: tab)). Drag to rearrange.")
        .contextMenu {
            barMenu(for: tab)
        }
    }

    /// White line on the edge where the dragged Weather, Games, or Messages tab will land.
    private func railTabInsertionEdge(for tab: RightRailTab) -> TabReorderWhiteLine.Edge? {
        guard dropTargetTab == tab, let dragged = draggedTab, dragged != tab else { return nil }
        let order = orderedTabs
        guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: tab) else { return nil }
        return TabReorderChrome.insertionEdge(from: from, to: to, insertsBeforeTarget: false)
    }

    /// Selects on press and lets the tab be dragged onto another tab, like the top workspace tabs.
    private func reorderableTab(_ tab: RightRailTab, stack: Double) -> some View {
        tabButton(tab)
            .overlay {
                ImmediateTabClick(stackOrder: stack, isEnabled: isExpanded) {
                    if tabRaw != tab.rawValue { tabRaw = tab.rawValue }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
            .onDrag {
                draggedTab = tab
                let provider = NSItemProvider()
                let data = Data(tab.rawValue.utf8)
                provider.registerDataRepresentation(forTypeIdentifier: RightRailTab.dragType.identifier, visibility: .ownProcess) { completion in
                    completion(data, nil)
                    return nil
                }
                return provider
            }
            .onDrop(
                of: [RightRailTab.dragType],
                isTargeted: Binding(
                    get: { dropTargetTab == tab },
                    set: { targeted in
                        if targeted {
                            dropTargetTab = tab
                        } else if dropTargetTab == tab {
                            dropTargetTab = nil
                        }
                    }
                )
            ) { providers in
                dropTab(providers, onto: tab)
            }
    }

    private func dropTab(_ providers: [NSItemProvider], onto target: RightRailTab) -> Bool {
        dropTargetTab = nil
        let type = RightRailTab.dragType.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else {
            draggedTab = nil
            return false
        }
        if let dragged = draggedTab {
            draggedTab = nil
            moveTab(dragged, onto: target)
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            guard let data, let raw = String(data: data, encoding: .utf8), let dragged = RightRailTab(rawValue: raw) else { return }
            DispatchQueue.main.async { moveTab(dragged, onto: target) }
        }
        return true
    }

    /// Puts the dragged tab where the target tab was. The row has no spare end slot beside the close arrow.
    private func moveTab(_ tab: RightRailTab, onto target: RightRailTab) {
        var order = orderedTabs
        guard tab != target, let from = order.firstIndex(of: tab), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(tab, at: to)
        withAnimation(.easeInOut(duration: 0.15)) {
            tabOrderRaw = RightRailTab.storedOrder(order)
        }
    }

    @ViewBuilder
    private func tabIcon(_ tab: RightRailTab) -> some View {
        let size = max(10, appearance.sidebarBarFontSize(.rightRail) - 1)
        switch tab {
        case .weather:
            // cloud.sun.fill paints the cloud with the first color and the sun with the second.
            Image(systemName: tab.systemImage)
                .font(.system(size: size, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(
                    Color(red: 0.78, green: 0.79, blue: 0.81),
                    Color(red: 1.0, green: 0.62, blue: 0.12)
                )
        case .games:
            Image(systemName: tab.systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.08))
        case .messages:
            Image(systemName: tab.systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color(red: 0.16, green: 0.48, blue: 0.96))
        }
    }

    @ViewBuilder
    private func barMenu(for tab: RightRailTab) -> some View {
        Button("Rename…") {
            beginRename(tab)
        }
        if hasCustomName(tab) {
            Button("Reset Name") {
                resetName(tab)
            }
        }
        RightSidebarFontMenu(appearance: appearance, column: .rightRail)
    }

    private func displayName(for tab: RightRailTab) -> String {
        RightSidebarTitles.railName(for: tab.rawValue, stored: tabTitlesRaw)
    }

    private func hasCustomName(_ tab: RightRailTab) -> Bool {
        let custom = RightSidebarTitles.railTitles(from: tabTitlesRaw)[tab.rawValue]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !custom.isEmpty
    }

    private func beginRename(_ tab: RightRailTab) {
        renameText = displayName(for: tab)
        renameTab = tab
    }

    private func saveRename(_ tab: RightRailTab) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var titles = RightSidebarTitles.railTitles(from: tabTitlesRaw)
        if trimmed == tab.rawValue {
            titles.removeValue(forKey: tab.rawValue)
        } else {
            titles[tab.rawValue] = trimmed
        }
        tabTitlesRaw = RightSidebarTitles.encodeRailTitles(titles)
        renameTab = nil
    }

    private func resetName(_ tab: RightRailTab) {
        var titles = RightSidebarTitles.railTitles(from: tabTitlesRaw)
        titles.removeValue(forKey: tab.rawValue)
        tabTitlesRaw = RightSidebarTitles.encodeRailTitles(titles)
    }

    private var railBackground: Color {
        if isTron {
            return ForecastPalette.panel
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    private var leadingRule: some View {
        Rectangle()
            .fill(leadingHairline)
            .frame(width: 1)
    }
}

private enum RightRailHeaderMetrics {
    static let inset: CGFloat = 8
    static let spacing: CGFloat = 6
    static let closeSize: CGFloat = 32
    /// Room for a tab’s outline along the ends of the clipped tab strip.
    static let outlineRoom: CGFloat = 2
    static let leadingInset: CGFloat = inset - outlineRoom

    static func tabRowWidth(in columnWidth: CGFloat) -> CGFloat {
        let reserved = leadingInset + inset + spacing + closeSize + outlineRoom * 2
        return max(0, columnWidth - reserved)
    }
}

/// Overlapping tabs that narrow a little to fit beside the close arrow.
/// Past that limit the row stays wider than the strip, so it scrolls.
private struct RightRailTabLayout: Layout {
    var overlap: CGFloat
    var availableWidth: CGFloat
    private let minimumShare: CGFloat = 0.8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        let widths = fittedWidths(sizes.map(\.width))
        return CGSize(width: rowWidth(widths), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = fittedWidths(subviews.map { $0.sizeThatFits(.unspecified).width })
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: x, y: bounds.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: widths[index], height: bounds.height)
            )
            x += widths[index] - overlap
        }
    }

    private func rowWidth(_ widths: [CGFloat]) -> CGFloat {
        let gaps = overlap * CGFloat(max(widths.count - 1, 0))
        return max(0, widths.reduce(0, +) - gaps)
    }

    private func fittedWidths(_ ideal: [CGFloat]) -> [CGFloat] {
        let total = ideal.reduce(0, +)
        guard total > 0, rowWidth(ideal) > availableWidth else { return ideal }
        let gaps = overlap * CGFloat(max(ideal.count - 1, 0))
        let share = max(minimumShare, (availableWidth + gaps) / total)
        return ideal.map { $0 * share }
    }
}
