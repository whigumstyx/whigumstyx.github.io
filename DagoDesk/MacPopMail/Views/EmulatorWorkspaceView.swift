import SwiftUI
import UniformTypeIdentifiers

/// Saved order of the console tabs on the Altirra page.
private enum EmulatorTabOrder {
    static let storageKey = "dagomail.emulator.tabOrder"
    static let dragType = UTType(exportedAs: "com.whigumstyx.dagodesk.emulator-tab")

    static func stored(_ systems: [EmulatorSystem]) -> String {
        systems.map(\.rawValue).joined(separator: ",")
    }

    /// The saved order, then any tab that order does not name, in the default order.
    static func systems(from stored: String) -> [EmulatorSystem] {
        var systems: [EmulatorSystem] = []
        for token in stored.split(separator: ",") {
            if let system = EmulatorSystem(rawValue: String(token)), !systems.contains(system) {
                systems.append(system)
            }
        }
        return systems + EmulatorSystem.allCases.filter { !systems.contains($0) }
    }
}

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
    /// Empty until the user drags a tab. A missing or partial value falls back to the default order.
    @AppStorage(EmulatorTabOrder.storageKey) private var tabOrderRaw = ""
    @State private var draggedSystem: EmulatorSystem?
    @State private var dropTargetSystem: EmulatorSystem?
    @State private var hoveredSystem: EmulatorSystem?

    private var selected: EmulatorSystem {
        EmulatorSystem(rawValue: selectedRaw) ?? .atari
    }

    private var orderedSystems: [EmulatorSystem] {
        EmulatorTabOrder.systems(from: tabOrderRaw)
    }

    private func selectSystem(_ system: EmulatorSystem) {
        openedSystems.insert(system.rawValue)
        guard selectedRaw != system.rawValue else { return }
        selectedRaw = system.rawValue
        FilesSpacePreview.shared.noteEmulatorSystem(system.rawValue)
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
            FilesSpacePreview.shared.noteEmulatorSystem(selected.rawValue)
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
        let systems = orderedSystems
        return WrappingOverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2, lineSpacing: 6) {
            ForEach(Array(systems.enumerated()), id: \.element.id) { index, system in
                reorderableTab(system, stack: tabStackZIndex(index: index, count: systems.count))
                    .tabWidthEase(animateFromZero: emulatorTabWidthEaseReady)
                    .zIndex(
                        tabStackZIndex(index: index, count: systems.count)
                            + (showsInsertionLine(system) ? 100 : 0)
                    )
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

    private func tabStackZIndex(index: Int, count: Int) -> Double {
        // Each tab draws above the tab on its right, including the selected tab.
        Double(count - index)
    }

    private func emulatorTab(_ system: EmulatorSystem) -> some View {
        let active = selected == system
        let shape = FolderTabShape()
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let hovering = hoveredSystem == system || dropTargetSystem == system
        let outline = Color(red: 0, green: 122 / 255, blue: 1)
        let fill: Color = {
            if active {
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            if hovering, draggedSystem != system {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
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
            if let edge = insertionEdge(for: system) {
                TabReorderWhiteLine(edge: edge)
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredSystem = system
            } else if hoveredSystem == system {
                hoveredSystem = nil
            }
        }
        .help("\(title). Drag to rearrange.")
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

    /// Selects on press and lets the tab be dragged onto another tab, including a tab on the next row.
    private func reorderableTab(_ system: EmulatorSystem, stack: Double) -> some View {
        emulatorTab(system)
            .overlay {
                ImmediateTabClick(stackOrder: stack) {
                    selectSystem(system)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
            .onDrag {
                draggedSystem = system
                let provider = NSItemProvider()
                let data = Data(system.rawValue.utf8)
                provider.registerDataRepresentation(forTypeIdentifier: EmulatorTabOrder.dragType.identifier, visibility: .ownProcess) { completion in
                    completion(data, nil)
                    return nil
                }
                return provider
            }
            .onDrop(
                of: [EmulatorTabOrder.dragType],
                isTargeted: Binding(
                    get: { dropTargetSystem == system },
                    set: { targeted in
                        if targeted {
                            dropTargetSystem = system
                        } else if dropTargetSystem == system {
                            dropTargetSystem = nil
                        }
                    }
                )
            ) { providers in
                dropTab(providers, onto: system)
            }
    }

    /// White line on the edge where the dragged game tab will land.
    private func insertionEdge(for system: EmulatorSystem) -> TabReorderWhiteLine.Edge? {
        guard dropTargetSystem == system, let dragged = draggedSystem, dragged != system else { return nil }
        let order = orderedSystems
        guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: system) else { return nil }
        return TabReorderChrome.insertionEdge(from: from, to: to, insertsBeforeTarget: false)
    }

    private func showsInsertionLine(_ system: EmulatorSystem) -> Bool {
        insertionEdge(for: system) != nil
    }

    private func dropTab(_ providers: [NSItemProvider], onto target: EmulatorSystem) -> Bool {
        dropTargetSystem = nil
        let type = EmulatorTabOrder.dragType.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else {
            draggedSystem = nil
            return false
        }
        if let dragged = draggedSystem {
            draggedSystem = nil
            moveTab(dragged, onto: target)
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            guard let data, let raw = String(data: data, encoding: .utf8), let dragged = EmulatorSystem(rawValue: raw) else { return }
            DispatchQueue.main.async { moveTab(dragged, onto: target) }
        }
        return true
    }

    /// Puts the dragged tab where the target tab was, on whichever row that tab sits.
    private func moveTab(_ system: EmulatorSystem, onto target: EmulatorSystem) {
        var order = orderedSystems
        guard system != target, let from = order.firstIndex(of: system), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(system, at: to)
        withAnimation(.easeInOut(duration: 0.15)) {
            tabOrderRaw = EmulatorTabOrder.stored(order)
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
