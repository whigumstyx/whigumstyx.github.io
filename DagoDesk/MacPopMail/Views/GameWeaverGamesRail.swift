import AppKit
import SwiftUI

/// Atari games from GameWeaver / Grok Build — standalone Links column or embedded in `RightSideRail`.
struct GameWeaverGamesRail: View {
    /// When true, only the scrollable game list (parent supplies chrome / tabs).
    var embedded: Bool = false

    private let iconSize: CGFloat = 74
    private let collapsedWidth: CGFloat = 48
    private let expandedWidth: CGFloat = 196
    private let games = GameWeaverGame.atariCatalog
    private let groveBlocks = GameWeaverGame.groveBlocks

    @EnvironmentObject private var appearance: AppearanceSettings
    @AppStorage(RightRailPageStates.storageKey) private var pageStatesRaw = "{}"
    @AppStorage("dagomail.workspace") private var page = "Email"
    @State private var selectedID: String?

    private var isExpanded: Bool {
        get { RightRailPageStates.state(for: page, in: pageStatesRaw).isExpanded }
        nonmutating set {
            pageStatesRaw = RightRailPageStates.updating(pageStatesRaw, page: page) { $0.isExpanded = newValue }
        }
    }

    private var isTron: Bool {
        appearance.themeTemplate == .tron
    }

    var body: some View {
        Group {
            if embedded {
                gamesScroll
            } else {
                RightSidebarSlide(
                    isExpanded: isExpanded,
                    collapsedWidth: collapsedWidth,
                    expandedWidth: expandedWidth
                ) {
                    expandedColumn
                } collapsed: {
                    collapsedStrip
                }
            }
        }
    }

    private var collapsedStrip: some View {
        Button {
            withAnimation(RightSidebarMotion.animation) {
                isExpanded = true
            }
        } label: {
            VStack(spacing: 10) {
                ColumnChevron(
                    pointsLeft: true,
                    color: isTron ? ForecastPalette.cyanSoft : Color.secondary
                )
                    .padding(.top, 14)

                Text("Links")
                    .font(.system(size: 11, weight: .semibold, design: isTron ? .monospaced : .default))
                    .foregroundStyle(isTron ? ForecastPalette.cyan : .primary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 14, height: 48)

                Spacer(minLength: 0)
            }
            .frame(width: collapsedWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Links")
        .background(railBackground)
        .overlay(alignment: .leading) { leadingRule }
    }

    private var expandedColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Links")
                    .font(isTron ? .system(.headline, design: .monospaced) : .headline)
                    .foregroundStyle(isTron ? ForecastPalette.ink : .primary)
                Spacer(minLength: 0)
                Button {
                    withAnimation(RightSidebarMotion.animation) {
                        isExpanded = false
                    }
                } label: {
                    ColumnChevron(
                        pointsLeft: false,
                        color: isTron ? ForecastPalette.cyanSoft : Color.secondary
                    )
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Links")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)

            Text("Atari · GameWeaver")
                .font(.system(size: 11, design: isTron ? .monospaced : .default))
                .foregroundStyle(isTron ? ForecastPalette.muted : .secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider()
                .overlay(isTron ? ForecastPalette.line : Color(nsColor: .separatorColor))
                .lineShadow()

            gamesScroll
        }
        .frame(minWidth: expandedWidth, idealWidth: expandedWidth, maxWidth: 220)
        .background(railBackground)
        .overlay(alignment: .leading) { leadingRule }
    }

    private var gamesScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if embedded {
                    Text("Atari · GameWeaver")
                        .font(embedded
                            ? appearance.sidebarTitleFont(.rightRailGames, weight: .semibold)
                            : .system(size: 10, weight: .semibold, design: isTron ? .monospaced : .default))
                        .foregroundStyle(isTron ? ForecastPalette.muted : .secondary)
                        .padding(.horizontal, 2)
                }
                ForEach(games) { game in
                    gameRow(game)
                }
                Text("DigginDago")
                    .font(embedded
                        ? appearance.rightSidebarFont(delta: -1, weight: .semibold)
                        : .system(size: 10, weight: .semibold, design: isTron ? .monospaced : .default))
                    .foregroundStyle(isTron ? ForecastPalette.muted : .secondary)
                    .padding(.horizontal, 2)
                    .padding(.top, 4)
                gameRow(groveBlocks)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func gameRow(_ game: GameWeaverGame) -> some View {
        let isSelected = selectedID == game.id

        Button {
            selectedID = game.id
            if game.opensJavaGrove {
                GroveBlocksLaunch.openFromGamesRail()
            } else if let url = game.siteURL {
                DagoDeskLinkOpening.open(url)
            }
        } label: {
            VStack(alignment: .center, spacing: 6) {
                Image(game.iconName)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: isTron ? 2 : 8, style: .continuous))
                    .shadow(color: .black.opacity(isTron ? 0.35 : 0.12), radius: isTron ? 0 : 2, y: isTron ? 0 : 1)
                    .overlay {
                        if isTron {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(
                                    isSelected ? ForecastPalette.cyan : ForecastPalette.line,
                                    lineWidth: 1
                                )
                        }
                    }

                Text(game.title)
                    .font(embedded
                        ? appearance.sidebarListFont(.rightRailGames, weight: .semibold)
                        : .system(size: 12, weight: .semibold, design: isTron ? .monospaced : .default))
                    .foregroundStyle(isTron ? ForecastPalette.ink : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(game.workSummary)
                    .font(embedded
                        ? appearance.sidebarListFont(.rightRailGames, delta: -1)
                        : .system(size: 10, design: isTron ? .monospaced : .default))
                    .foregroundStyle(isTron ? ForecastPalette.muted : .secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: isTron ? 2 : 10, style: .continuous)
                    .fill(selectionFill(isSelected: isSelected))
            )
            .overlay(
                RoundedRectangle(cornerRadius: isTron ? 2 : 10, style: .continuous)
                    .strokeBorder(selectionStroke(isSelected: isSelected), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: isTron ? 2 : 10, style: .continuous))
            .sidebarRowHover(cornerRadius: isTron ? 2 : 10)
        }
        .buttonStyle(.plain)
        .help(game.workSummary)
    }

    private func selectionFill(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        if isTron {
            return ForecastPalette.cyan.opacity(0.14)
        }
        return Color.accentColor.opacity(0.14)
    }

    private func selectionStroke(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        if isTron {
            return ForecastPalette.cyan.opacity(0.55)
        }
        return Color.accentColor.opacity(0.45)
    }

    private var railBackground: Color {
        isTron ? ForecastPalette.panel : Color(nsColor: .controlBackgroundColor)
    }

    private var leadingRule: some View {
        Rectangle()
            .fill(isTron ? ForecastPalette.line : Color(nsColor: .separatorColor))
            .frame(width: 1)
    }
}
