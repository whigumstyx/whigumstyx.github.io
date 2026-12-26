import SwiftUI

/// Atari and Nintendo emulators on the Altirra page, separated by Browser-style tabs.
struct EmulatorWorkspaceView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @AppStorage("dagomail.emulator.selectedSystem") private var selectedRaw = EmulatorSystem.atari.rawValue

    private var selected: EmulatorSystem {
        EmulatorSystem(rawValue: selectedRaw) ?? .atari
    }

    var body: some View {
        VStack(spacing: 0) {
            emulatorTabBar
            ZStack {
                AltirraView(isWorkspaceVisible: isWorkspaceVisible && selected == .atari)
                    .opacity(selected == .atari ? 1 : 0)
                    .allowsHitTesting(selected == .atari)
                    .accessibilityHidden(selected != .atari)
                NESView(isWorkspaceVisible: isWorkspaceVisible && selected == .nintendo)
                    .opacity(selected == .nintendo ? 1 : 0)
                    .allowsHitTesting(selected == .nintendo)
                    .accessibilityHidden(selected != .nintendo)
            }
        }
        .background(appearance.windowBackground)
    }

    private var emulatorTabBar: some View {
        HStack(spacing: 0) {
            OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                ForEach(Array(EmulatorSystem.allCases.enumerated()), id: \.element.id) { index, system in
                    emulatorTab(system)
                        .zIndex(Double(EmulatorSystem.allCases.count - index))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.top, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private func emulatorTab(_ system: EmulatorSystem) -> some View {
        let active = selected == system
        let shape = FolderTabShape()
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        let outline = Color(red: 0, green: 122 / 255, blue: 1)
        let fill: Color = {
            if active {
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            return Color.primary.opacity(0.1 / 3)
        }()

        let tabFontSize = appearance.browserTabFontSize + 2
        return Button {
            selectedRaw = system.rawValue
        } label: {
            HStack(spacing: 6) {
                Image(systemName: system.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? appearance.mailboxIconColor : Color.secondary)
                Text(system.title)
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
        .overlay {
            TabBorderLights(paused: !isWorkspaceVisible)
        }
        .overlay {
            ImmediateTabClick(stackOrder: system == .atari ? 2 : 1) {
                selectedRaw = system.rawValue
            }
        }
        .help(system.title)
    }
}

private enum EmulatorSystem: String, CaseIterable, Identifiable {
    case atari
    case nintendo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .atari: return "Atari"
        case .nintendo: return "Nintendo"
        }
    }

    var systemImage: String {
        switch self {
        case .atari: return "desktopcomputer"
        case .nintendo: return "gamecontroller"
        }
    }
}
