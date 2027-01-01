import SwiftUI

/// Atari, Nintendo, and the other console emulators on the Altirra page, separated by Browser-style tabs.
struct EmulatorWorkspaceView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    /// Selected emulator tab. Kept out of `@AppStorage` so a click does not update every defaults observer first.
    @State private var selectedRaw = UserDefaults.standard.string(forKey: "dagomail.emulator.selectedSystem") ?? EmulatorSystem.atari.rawValue
    /// Custom game-tab names, keyed by emulator id rather than the default title.
    @AppStorage("dagomail.emulator.tabTitles") private var emulatorTabTitlesRaw = "{}"
    @State private var renameSystem: EmulatorSystem?
    @State private var renameSystemText = ""
    @State private var systemPersistScheduled = false
    @State private var emulatorTabWidthEaseReady = false
    @State private var openedSystems: Set<String> = [
        UserDefaults.standard.string(forKey: "dagomail.emulator.selectedSystem") ?? EmulatorSystem.atari.rawValue
    ]

    private var selected: EmulatorSystem {
        EmulatorSystem(rawValue: selectedRaw) ?? .atari
    }

    private func selectSystem(_ system: EmulatorSystem) {
        openedSystems.insert(system.rawValue)
        guard selectedRaw != system.rawValue else { return }
        selectedRaw = system.rawValue
        guard !systemPersistScheduled else { return }
        systemPersistScheduled = true
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                self.systemPersistScheduled = false
                let defaults = UserDefaults.standard
                guard defaults.string(forKey: "dagomail.emulator.selectedSystem") != self.selectedRaw else { return }
                defaults.set(self.selectedRaw, forKey: "dagomail.emulator.selectedSystem")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            emulatorTabBar
            ZStack {
                if openedSystems.contains(EmulatorSystem.atari.rawValue) {
                    AltirraView(isWorkspaceVisible: isWorkspaceVisible && selected == .atari)
                        .opacity(selected == .atari ? 1 : 0)
                        .allowsHitTesting(selected == .atari)
                        .accessibilityHidden(selected != .atari)
                }
                if openedSystems.contains(EmulatorSystem.nintendo.rawValue) {
                    NESView(isWorkspaceVisible: isWorkspaceVisible && selected == .nintendo)
                        .opacity(selected == .nintendo ? 1 : 0)
                        .allowsHitTesting(selected == .nintendo)
                        .accessibilityHidden(selected != .nintendo)
                }
                ForEach(EmulatorSystem.allCases.filter(\.usesSharedConsolePage)) { system in
                    if openedSystems.contains(system.rawValue) {
                        ConsoleEmulatorView(system: system, isWorkspaceVisible: isWorkspaceVisible && selected == system)
                            .opacity(selected == system ? 1 : 0)
                            .allowsHitTesting(selected == system)
                            .accessibilityHidden(selected != system)
                    }
                }
            }
        }
        .background(appearance.windowBackground)
        .sheet(item: $renameSystem) { system in
            emulatorTabRenameSheet(for: system)
        }
        .onAppear {
            openedSystems.insert(selected.rawValue)
        }
        .onDisappear {
            persistSystem()
        }
    }

    private func persistSystem() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "dagomail.emulator.selectedSystem") != selectedRaw else { return }
        defaults.set(selectedRaw, forKey: "dagomail.emulator.selectedSystem")
    }

    private var emulatorTabBar: some View {
        WrappingOverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2, lineSpacing: 6) {
            ForEach(Array(EmulatorSystem.allCases.enumerated()), id: \.element.id) { index, system in
                emulatorTab(system)
                    .tabWidthEase(animateFromZero: emulatorTabWidthEaseReady)
                    .zIndex(Double(EmulatorSystem.allCases.count - index))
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
                emulatorTabWidthEaseReady = true
            }
        }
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
        let title = emulatorTabTitle(system)
        return Button {
            selectSystem(system)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: system.systemImage)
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
        .overlay {
            TabBorderLights(paused: !isWorkspaceVisible)
        }
        .overlay {
            ImmediateTabClick(stackOrder: Double(EmulatorSystem.allCases.count - (EmulatorSystem.allCases.firstIndex(of: system) ?? 0))) {
                selectSystem(system)
            }
            .allowsHitTesting(false)
        }
        .help(title)
        .contextMenu {
            Button("Rename…") {
                beginRenameEmulatorTab(system)
            }
            if emulatorTabHasCustomTitle(system) {
                Button("Reset Name") {
                    resetEmulatorTabTitle(system)
                }
            }
        }
    }

    private var storedEmulatorTabTitles: [String: String] {
        get {
            guard let data = emulatorTabTitlesRaw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            return decoded
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue),
               let raw = String(data: data, encoding: .utf8) {
                emulatorTabTitlesRaw = raw
            }
        }
    }

    private func emulatorTabTitle(_ system: EmulatorSystem) -> String {
        let custom = storedEmulatorTabTitles[system.id]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? system.title : custom
    }

    private func emulatorTabHasCustomTitle(_ system: EmulatorSystem) -> Bool {
        let custom = storedEmulatorTabTitles[system.id]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !custom.isEmpty && custom != system.title
    }

    private func beginRenameEmulatorTab(_ system: EmulatorSystem) {
        renameSystemText = emulatorTabTitle(system)
        renameSystem = system
    }

    private func applyEmulatorTabRename() {
        guard let system = renameSystem else { return }
        let trimmed = renameSystemText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var titles = storedEmulatorTabTitles
        if trimmed == system.title {
            titles.removeValue(forKey: system.id)
        } else {
            titles[system.id] = trimmed
        }
        storedEmulatorTabTitles = titles
        renameSystem = nil
    }

    private func resetEmulatorTabTitle(_ system: EmulatorSystem) {
        var titles = storedEmulatorTabTitles
        titles.removeValue(forKey: system.id)
        storedEmulatorTabTitles = titles
    }

    private func emulatorTabRenameSheet(for system: EmulatorSystem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Tab")
                .font(.headline)
            TextField("Tab name", text: $renameSystemText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(applyEmulatorTabRename)
            HStack {
                Spacer()
                Button("Cancel") { renameSystem = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: applyEmulatorTabRename)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accentColor)
                    .disabled(renameSystemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear {
            if renameSystemText.isEmpty {
                renameSystemText = emulatorTabTitle(system)
            }
        }
    }
}
