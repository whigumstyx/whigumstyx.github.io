import SwiftUI

/// One operating-system emulator on the Systems page.
enum OSEmulatorTab: String, CaseIterable, Identifiable {
    case windows31
    case windows98
    case windowsXP
    case linux

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windows31: return "Windows 3.1"
        case .windows98: return "Windows 98"
        case .windowsXP: return "Windows XP"
        case .linux: return "Linux"
        }
    }

    var systemImage: String {
        switch self {
        case .windows31, .windows98, .windowsXP: return "pc"
        case .linux: return "terminal"
        }
    }
}

/// Windows 3.1, Windows 98, Windows XP, and Linux on the Systems page, separated by folder tabs.
struct OSEmulatorWorkspaceView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    /// Selected Systems tab. Kept out of `@AppStorage` so a click does not update every defaults observer first.
    @State private var selectedRaw = UserDefaults.standard.string(forKey: "dagomail.systems.selectedTab") ?? OSEmulatorTab.windows31.rawValue
    @State private var selectedPersistScheduled = false
    @State private var systemsTabWidthEaseReady = false
    @State private var openedTabs: Set<String> = [
        UserDefaults.standard.string(forKey: "dagomail.systems.selectedTab") ?? OSEmulatorTab.windows31.rawValue
    ]
    @State private var hoveredTab: OSEmulatorTab?

    private var selected: OSEmulatorTab {
        OSEmulatorTab(rawValue: selectedRaw) ?? .windows31
    }

    private func selectTab(_ tab: OSEmulatorTab) {
        openedTabs.insert(tab.rawValue)
        guard selectedRaw != tab.rawValue else { return }
        selectedRaw = tab.rawValue
        guard !selectedPersistScheduled else { return }
        selectedPersistScheduled = true
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                self.selectedPersistScheduled = false
                let defaults = UserDefaults.standard
                guard defaults.string(forKey: "dagomail.systems.selectedTab") != self.selectedRaw else { return }
                defaults.set(self.selectedRaw, forKey: "dagomail.systems.selectedTab")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            systemsTabBar
            ZStack {
                if openedTabs.contains(OSEmulatorTab.windows31.rawValue) {
                    Windows31EmulatorView(isWorkspaceVisible: isWorkspaceVisible && selected == .windows31)
                        .opacity(selected == .windows31 ? 1 : 0)
                        .allowsHitTesting(selected == .windows31)
                        .accessibilityHidden(selected != .windows31)
                }
                if openedTabs.contains(OSEmulatorTab.windows98.rawValue) {
                    Windows98EmulatorView(isWorkspaceVisible: isWorkspaceVisible && selected == .windows98)
                        .opacity(selected == .windows98 ? 1 : 0)
                        .allowsHitTesting(selected == .windows98)
                        .accessibilityHidden(selected != .windows98)
                }
                if openedTabs.contains(OSEmulatorTab.windowsXP.rawValue) {
                    WindowsXPEmulatorView(isWorkspaceVisible: isWorkspaceVisible && selected == .windowsXP)
                        .opacity(selected == .windowsXP ? 1 : 0)
                        .allowsHitTesting(selected == .windowsXP)
                        .accessibilityHidden(selected != .windowsXP)
                }
                if openedTabs.contains(OSEmulatorTab.linux.rawValue) {
                    UbuntuEmulatorView(isWorkspaceVisible: isWorkspaceVisible && selected == .linux)
                        .opacity(selected == .linux ? 1 : 0)
                        .allowsHitTesting(selected == .linux)
                        .accessibilityHidden(selected != .linux)
                }
            }
        }
        .background(appearance.windowBackground)
        .onAppear {
            openedTabs.insert(selected.rawValue)
        }
        .onDisappear {
            persistSelectedTab()
        }
    }

    private func persistSelectedTab() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "dagomail.systems.selectedTab") != selectedRaw else { return }
        defaults.set(selectedRaw, forKey: "dagomail.systems.selectedTab")
    }

    private var systemsTabBar: some View {
        let tabs = OSEmulatorTab.allCases
        return WrappingOverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2, lineSpacing: 6) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                systemsTab(tab, stack: tabStackZIndex(index: index, count: tabs.count))
                    .tabWidthEase(animateFromZero: systemsTabWidthEaseReady)
                    .zIndex(tabStackZIndex(index: index, count: tabs.count))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appearance.themeTemplate.chromeBackground)
        .onAppear {
            DispatchQueue.main.async {
                systemsTabWidthEaseReady = true
            }
        }
    }

    private func tabStackZIndex(index: Int, count: Int) -> Double {
        // Each tab draws above the tab on its right, including the selected tab.
        Double(count - index)
    }

    private func systemsTab(_ tab: OSEmulatorTab, stack: Double) -> some View {
        let active = selected == tab
        let shape = FolderTabShape()
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let hovering = hoveredTab == tab
        let outline = Color(red: 0, green: 122 / 255, blue: 1)
        let fill: Color = {
            if active {
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            if hovering {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
            }
            return Color.primary.opacity(0.1 / 3)
        }()

        let tabFontSize = appearance.browserTabFontSize + 2
        let title = tab.title
        return Button {
            selectTab(tab)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? appearance.mailboxIconColor : Color.secondary)
                Text(title)
                    .font(appearance.font(named: appearance.browserTabFontName, size: tabFontSize, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .padding(.vertical, 8)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(fill)
                FolderTabOutline()
                    .stroke(
                        active ? outline : outline.opacity(0.82),
                        style: StrokeStyle(lineWidth: active ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .onHover { hovering in
            if hovering {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help(title)
        .overlay {
            ImmediateTabClick(stackOrder: stack) {
                selectTab(tab)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }
}
