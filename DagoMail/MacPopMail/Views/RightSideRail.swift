import AppKit
import SwiftUI

private enum RightRailTab: String, CaseIterable, Identifiable {
    case weather = "Weather"
    case games = "Games"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .weather: return "cloud.sun.fill"
        case .games: return "gamecontroller.fill"
        }
    }
}

/// Collapsible trailing column with **Weather** and **Games** tabs.
struct RightSideRail: View {
    @EnvironmentObject private var appearance: AppearanceSettings

    private let collapsedWidth: CGFloat = 36
    private let expandedWidth: CGFloat = 200

    @AppStorage("dagomail.linksColumnExpanded") private var isExpanded = true
    @AppStorage("dagomail.rightRailTab") private var tabRaw = RightRailTab.weather.rawValue

    private var selectedTab: RightRailTab {
        get { RightRailTab(rawValue: tabRaw) ?? .weather }
        nonmutating set { tabRaw = newValue.rawValue }
    }

    private var isTron: Bool {
        appearance.themeTemplate == .tron
    }

    var body: some View {
        Group {
            if isExpanded {
                expandedColumn
            } else {
                collapsedStrip
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isExpanded)
        .animation(.easeInOut(duration: 0.15), value: tabRaw)
    }

    private var collapsedStrip: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                isExpanded = true
            }
        } label: {
            VStack(spacing: 12) {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isTron ? ForecastPalette.cyanSoft : .secondary)
                    .padding(.top, 14)

                Text(selectedTab.rawValue)
                    .font(.system(size: 11, weight: .semibold, design: isTron ? .monospaced : .default))
                    .foregroundStyle(isTron ? ForecastPalette.cyan : .primary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 14, height: 64)

                Spacer(minLength: 0)
            }
            .frame(width: collapsedWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(selectedTab.rawValue)")
        .background(railBackground)
        .overlay(alignment: .leading) { leadingRule }
    }

    private var expandedColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(RightRailTab.allCases) { tab in
                    tabButton(tab)
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isTron ? ForecastPalette.cyanSoft : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close column")
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider()
                .overlay(isTron ? ForecastPalette.line : Color(nsColor: .separatorColor))

            Group {
                switch selectedTab {
                case .weather:
                    RenoForecastView(layout: .vertical)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .games:
                    GameWeaverGamesRail(embedded: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: expandedWidth, idealWidth: expandedWidth, maxWidth: 220)
        .frame(maxHeight: .infinity)
        .background(railBackground)
        .overlay(alignment: .leading) { leadingRule }
        .dagoLayoutOutline(
            appearance.themeTemplate.linksOutline,
            enabled: appearance.showsLayoutOutlines
        )
    }

    private func tabButton(_ tab: RightRailTab) -> some View {
        let active = selectedTab == tab
        return Button {
            tabRaw = tab.rawValue
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 10, weight: .semibold))
                Text(tab.rawValue)
                    .font(.system(size: 11, weight: .semibold, design: isTron ? .monospaced : .default))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .foregroundStyle(tabForeground(active: active))
            .background(tabBackground(active: active))
            .overlay {
                if isTron {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(
                            active ? ForecastPalette.cyan : ForecastPalette.line.opacity(0.6),
                            lineWidth: 1
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: isTron ? 2 : 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tab.rawValue)
    }

    private func tabForeground(active: Bool) -> Color {
        if isTron {
            return active ? ForecastPalette.panel : ForecastPalette.cyanSoft
        }
        return active ? Color.primary : Color.secondary
    }

    private func tabBackground(active: Bool) -> Color {
        if isTron {
            return active ? ForecastPalette.cyan : ForecastPalette.cyan.opacity(0.08)
        }
        return active ? Color.primary.opacity(0.1) : Color.clear
    }

    private var railBackground: Color {
        if isTron {
            return ForecastPalette.panel
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    private var leadingRule: some View {
        Rectangle()
            .fill(isTron ? ForecastPalette.line : Color(nsColor: .separatorColor))
            .frame(width: 1)
    }
}
