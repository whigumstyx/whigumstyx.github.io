import AppKit
import SwiftUI

private enum RightRailTab: String, CaseIterable, Identifiable {
    case weather = "Weather"
    case games = "Games"
    case messages = "Messages"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .weather: return "cloud.sun.fill"
        case .games: return "gamecontroller.fill"
        case .messages: return "message.fill"
        }
    }
}

/// Collapsible trailing column with **Weather**, **Games**, and **Messages** tabs.
struct RightSideRail: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.windowContentWidth) private var windowContentWidth

    private let collapsedWidth: CGFloat = 48

    @AppStorage("dagomail.linksColumnExpanded") private var isExpanded = true
    @AppStorage("dagomail.rightRailTab") private var tabRaw = RightRailTab.weather.rawValue
    @AppStorage(ColumnLayoutStorage.rightRailWidthKey) private var expandedWidthStorage = ColumnLayoutStorage.rightRailDefault
    @AppStorage(RightSidebarTitles.railTabTitlesKey) private var tabTitlesRaw = "{}"

    @State private var renameTab: RightRailTab?
    @State private var renameText = ""

    private var expandedWidth: CGFloat {
        get { CGFloat(expandedWidthStorage) }
        nonmutating set { expandedWidthStorage = Double(newValue) }
    }

    private var selectedTab: RightRailTab {
        get { RightRailTab(rawValue: tabRaw) ?? .weather }
        nonmutating set { tabRaw = newValue.rawValue }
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

                RightSidebarFontControls(appearance: appearance)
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
            MessagesRailView()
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

    private var tabRow: some View {
        RightRailTabLayout(overlap: FolderTabShape.defaultFlare * 2, availableWidth: tabRowWidth) {
            ForEach(Array(RightRailTab.allCases.enumerated()), id: \.element.id) { index, tab in
                tabButton(tab)
                    .zIndex(Double(RightRailTab.allCases.count - index))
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
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        let fillColor: Color = {
            if active {
                // Two-thirds more transparent than the earlier frosted fill.
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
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
        .help(displayName(for: tab))
        .contextMenu {
            barMenu(for: tab)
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
