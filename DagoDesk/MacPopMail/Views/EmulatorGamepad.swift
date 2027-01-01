import AppKit
import GameController
import SwiftUI
import WebKit

enum EmulatorGamepadSystem: String, CaseIterable {
    case atari
    case nintendo
    case atari2600
    case atari5200
    case atari7800
    case atariLynx
    case colecoVision
    case gameBoy
    case gameBoyAdvance
    case intellivision
    case nintendo64
    case nintendoDS
    case segaGenesis
    case playStation
    case superNintendo

    var title: String {
        EmulatorSystem(rawValue: rawValue)?.title ?? rawValue
    }

    var actions: [EmulatorGamepadAction] {
        let directions = [
            EmulatorGamepadAction(id: "up", title: "Up", defaultInput: .dpadUp),
            EmulatorGamepadAction(id: "down", title: "Down", defaultInput: .dpadDown),
            EmulatorGamepadAction(id: "left", title: "Left", defaultInput: .dpadLeft),
            EmulatorGamepadAction(id: "right", title: "Right", defaultInput: .dpadRight)
        ]
        switch self {
        case .atari:
            return directions + [
                EmulatorGamepadAction(id: "fire", title: "Fire", defaultInput: .a),
                EmulatorGamepadAction(id: "start", title: "Start", defaultInput: .menu),
                EmulatorGamepadAction(id: "select", title: "Select", defaultInput: .options),
                EmulatorGamepadAction(id: "option", title: "Option", defaultInput: .y),
                EmulatorGamepadAction(id: "pause", title: "Pause", defaultInput: .rightShoulder)
            ]
        case .nintendo, .gameBoy, .gameBoyAdvance, .nintendo64, .nintendoDS, .superNintendo,
             .segaGenesis, .playStation, .atari2600, .atari5200, .atari7800, .atariLynx,
             .colecoVision, .intellivision:
            return directions + [
                EmulatorGamepadAction(id: "a", title: "A", defaultInput: .a),
                EmulatorGamepadAction(id: "b", title: "B", defaultInput: .x),
                EmulatorGamepadAction(id: "start", title: "Start", defaultInput: .menu),
                EmulatorGamepadAction(id: "select", title: "Select", defaultInput: .options),
                EmulatorGamepadAction(id: "pause", title: "Pause", defaultInput: .rightShoulder)
            ]
        }
    }
}

struct EmulatorGamepadAction: Identifiable {
    let id: String
    let title: String
    let defaultInput: GamepadInput
}

enum GamepadInput: String, CaseIterable, Identifiable {
    case none
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case a, b, x, y
    case leftShoulder, rightShoulder, leftTrigger, rightTrigger
    case menu, options
    case leftStickUp, leftStickDown, leftStickLeft, leftStickRight, leftStickPress
    case rightStickUp, rightStickDown, rightStickLeft, rightStickRight, rightStickPress

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .dpadUp: return "D-pad Up"
        case .dpadDown: return "D-pad Down"
        case .dpadLeft: return "D-pad Left"
        case .dpadRight: return "D-pad Right"
        case .a: return "A / Cross"
        case .b: return "B / Circle"
        case .x: return "X / Square"
        case .y: return "Y / Triangle"
        case .leftShoulder: return "Left Shoulder"
        case .rightShoulder: return "Right Shoulder"
        case .leftTrigger: return "Left Trigger"
        case .rightTrigger: return "Right Trigger"
        case .menu: return "Menu / Start"
        case .options: return "Options / Back"
        case .leftStickUp: return "Left Stick Up"
        case .leftStickDown: return "Left Stick Down"
        case .leftStickLeft: return "Left Stick Left"
        case .leftStickRight: return "Left Stick Right"
        case .leftStickPress: return "Left Stick Press"
        case .rightStickUp: return "Right Stick Up"
        case .rightStickDown: return "Right Stick Down"
        case .rightStickLeft: return "Right Stick Left"
        case .rightStickRight: return "Right Stick Right"
        case .rightStickPress: return "Right Stick Press"
        }
    }
}

struct ConnectedGamepad: Identifiable, Equatable {
    let id: ObjectIdentifier
    let name: String
}

/// Reads a connected game controller and sends the mapped game buttons to the visible emulator.
@MainActor
final class EmulatorGamepad: ObservableObject {
    static let shared = EmulatorGamepad()

    @Published private(set) var controllers: [ConnectedGamepad] = []
    @Published private(set) var selectedID: ObjectIdentifier?
    @Published private(set) var pressed: Set<GamepadInput> = []
    @Published private(set) var isSearching = false
    @Published private(set) var revision = 0
    @Published var listeningAction: String?

    private var devices: [GCController] = []
    private var mappings: [EmulatorGamepadSystem: [String: GamepadInput]] = [:]
    private var stickMoves: [EmulatorGamepadSystem: Bool] = [:]
    private var activeSystem: EmulatorGamepadSystem?
    private var send: ((String, Bool) -> Void)?
    private var heldActions: Set<String> = []
    private var mappingSystem: EmulatorGamepadSystem?
    private var observers: [NSObjectProtocol] = []

    private init() {
        for system in EmulatorGamepadSystem.allCases {
            load(system)
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            let device = note.object as? GCController
            Task { @MainActor in self?.refresh(preferring: device) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh(preferring: nil) }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.apply([]) }
        })
        refresh(preferring: nil)
    }

    var selectedName: String? {
        controllers.first { $0.id == selectedID }?.name
    }

    // MARK: - Connection

    func refresh(preferring preferred: GCController? = nil) {
        for device in devices {
            device.extendedGamepad?.valueChangedHandler = nil
            device.microGamepad?.valueChangedHandler = nil
        }
        devices = GCController.controllers().filter { $0.extendedGamepad != nil || $0.microGamepad != nil }
        controllers = devices.map {
            ConnectedGamepad(id: ObjectIdentifier($0), name: $0.vendorName ?? "Game Controller")
        }
        let current = devices.first { ObjectIdentifier($0) == selectedID }
        let next = current ?? preferred.flatMap { p in devices.first { $0 === p } } ?? devices.first
        select(next.map { ObjectIdentifier($0) })
        if next != nil, isSearching {
            stopSearching()
        }
    }

    func select(_ id: ObjectIdentifier?) {
        if let old = devices.first(where: { ObjectIdentifier($0) == selectedID }) {
            old.extendedGamepad?.valueChangedHandler = nil
            old.microGamepad?.valueChangedHandler = nil
        }
        apply([])
        selectedID = id
        guard let device = devices.first(where: { ObjectIdentifier($0) == id }) else {
            selectedID = nil
            return
        }
        if let pad = device.extendedGamepad {
            pad.buttonMenu.preferredSystemGestureState = .disabled
            pad.buttonOptions?.preferredSystemGestureState = .disabled
            pad.valueChangedHandler = { [weak self] pad, _ in
                let inputs = EmulatorGamepad.inputs(of: pad)
                DispatchQueue.main.async { self?.receive(inputs, from: id) }
            }
        } else if let pad = device.microGamepad {
            pad.buttonMenu.preferredSystemGestureState = .disabled
            pad.valueChangedHandler = { [weak self] pad, _ in
                let inputs = EmulatorGamepad.inputs(of: pad)
                DispatchQueue.main.async { self?.receive(inputs, from: id) }
            }
        }
    }

    private func receive(_ inputs: Set<GamepadInput>, from id: ObjectIdentifier?) {
        guard id == selectedID else { return }
        apply(inputs)
    }

    func findController() {
        refresh()
        guard selectedID == nil, !isSearching else { return }
        isSearching = true
        GCController.startWirelessControllerDiscovery { [weak self] in
            Task { @MainActor in
                self?.isSearching = false
                self?.refresh()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.stopSearching()
        }
    }

    func stopSearching() {
        guard isSearching else { return }
        isSearching = false
        GCController.stopWirelessControllerDiscovery()
    }

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Mapping

    func input(for action: String, on system: EmulatorGamepadSystem) -> GamepadInput {
        mappings[system]?[action] ?? .none
    }

    func setInput(_ input: GamepadInput, for action: String, on system: EmulatorGamepadSystem) {
        releaseHeld()
        mappings[system, default: [:]][action] = input
        save(system)
    }

    func leftStickMoves(on system: EmulatorGamepadSystem) -> Bool {
        stickMoves[system] ?? true
    }

    func setLeftStickMoves(_ on: Bool, for system: EmulatorGamepadSystem) {
        releaseHeld()
        stickMoves[system] = on
        save(system)
    }

    func reset(_ system: EmulatorGamepadSystem) {
        releaseHeld()
        UserDefaults.standard.removeObject(forKey: mapKey(system))
        UserDefaults.standard.removeObject(forKey: stickKey(system))
        load(system)
        revision += 1
    }

    func beginMapping(_ system: EmulatorGamepadSystem) {
        releaseHeld()
        mappingSystem = system
        listeningAction = nil
        refresh()
    }

    func endMapping() {
        mappingSystem = nil
        listeningAction = nil
        stopSearching()
    }

    func isHeld(_ action: String, on system: EmulatorGamepadSystem) -> Bool {
        actions(for: pressed, on: system).contains(action)
    }

    // MARK: - Emulator

    func attach(_ system: EmulatorGamepadSystem, send: @escaping (String, Bool) -> Void) {
        releaseHeld()
        activeSystem = system
        self.send = send
    }

    func detach(_ system: EmulatorGamepadSystem) {
        guard activeSystem == system else { return }
        releaseHeld()
        activeSystem = nil
        send = nil
    }

    private func apply(_ inputs: Set<GamepadInput>) {
        guard inputs != pressed else { return }
        let newlyPressed = inputs.subtracting(pressed)
        pressed = inputs
        if let system = mappingSystem, let action = listeningAction,
           let input = GamepadInput.allCases.first(where: { newlyPressed.contains($0) }) {
            setInput(input, for: action, on: system)
            listeningAction = nil
            return
        }
        syncActions()
    }

    private func syncActions() {
        guard let system = activeSystem, let send, mappingSystem == nil else { return }
        let next = actions(for: pressed, on: system)
        for action in heldActions.subtracting(next) { send(action, false) }
        for action in next.subtracting(heldActions) { send(action, true) }
        heldActions = next
    }

    private func releaseHeld() {
        if let send {
            for action in heldActions { send(action, false) }
        }
        heldActions = []
    }

    private func actions(for inputs: Set<GamepadInput>, on system: EmulatorGamepadSystem) -> Set<String> {
        var result = Set<String>()
        for (action, input) in mappings[system] ?? [:] where input != .none && inputs.contains(input) {
            result.insert(action)
        }
        if leftStickMoves(on: system) {
            if inputs.contains(.leftStickUp) { result.insert("up") }
            if inputs.contains(.leftStickDown) { result.insert("down") }
            if inputs.contains(.leftStickLeft) { result.insert("left") }
            if inputs.contains(.leftStickRight) { result.insert("right") }
        }
        return result
    }

    private func mapKey(_ system: EmulatorGamepadSystem) -> String { "dagodesk.gamepad.\(system.rawValue).map" }
    private func stickKey(_ system: EmulatorGamepadSystem) -> String { "dagodesk.gamepad.\(system.rawValue).leftStick" }

    private func load(_ system: EmulatorGamepadSystem) {
        let saved = UserDefaults.standard.dictionary(forKey: mapKey(system)) as? [String: String] ?? [:]
        var map: [String: GamepadInput] = [:]
        for action in system.actions {
            map[action.id] = saved[action.id].flatMap(GamepadInput.init(rawValue:)) ?? action.defaultInput
        }
        mappings[system] = map
        stickMoves[system] = UserDefaults.standard.object(forKey: stickKey(system)) as? Bool ?? true
    }

    private func save(_ system: EmulatorGamepadSystem) {
        UserDefaults.standard.set((mappings[system] ?? [:]).mapValues(\.rawValue), forKey: mapKey(system))
        UserDefaults.standard.set(leftStickMoves(on: system), forKey: stickKey(system))
        revision += 1
    }

    // MARK: - Reading

    nonisolated private static func inputs(of pad: GCExtendedGamepad) -> Set<GamepadInput> {
        var result = Set<GamepadInput>()
        let buttons: [(GamepadInput, GCControllerButtonInput?)] = [
            (.dpadUp, pad.dpad.up), (.dpadDown, pad.dpad.down),
            (.dpadLeft, pad.dpad.left), (.dpadRight, pad.dpad.right),
            (.a, pad.buttonA), (.b, pad.buttonB), (.x, pad.buttonX), (.y, pad.buttonY),
            (.leftShoulder, pad.leftShoulder), (.rightShoulder, pad.rightShoulder),
            (.leftTrigger, pad.leftTrigger), (.rightTrigger, pad.rightTrigger),
            (.menu, pad.buttonMenu), (.options, pad.buttonOptions),
            (.leftStickPress, pad.leftThumbstickButton), (.rightStickPress, pad.rightThumbstickButton)
        ]
        for (input, button) in buttons where button?.isPressed == true {
            result.insert(input)
        }
        addStick(pad.leftThumbstick, to: &result, up: .leftStickUp, down: .leftStickDown, left: .leftStickLeft, right: .leftStickRight)
        addStick(pad.rightThumbstick, to: &result, up: .rightStickUp, down: .rightStickDown, left: .rightStickLeft, right: .rightStickRight)
        return result
    }

    nonisolated private static func inputs(of pad: GCMicroGamepad) -> Set<GamepadInput> {
        var result = Set<GamepadInput>()
        let buttons: [(GamepadInput, GCControllerButtonInput)] = [
            (.dpadUp, pad.dpad.up), (.dpadDown, pad.dpad.down),
            (.dpadLeft, pad.dpad.left), (.dpadRight, pad.dpad.right),
            (.a, pad.buttonA), (.x, pad.buttonX), (.menu, pad.buttonMenu)
        ]
        for (input, button) in buttons where button.isPressed {
            result.insert(input)
        }
        return result
    }

    nonisolated private static func addStick(
        _ stick: GCControllerDirectionPad,
        to result: inout Set<GamepadInput>,
        up: GamepadInput, down: GamepadInput, left: GamepadInput, right: GamepadInput
    ) {
        let x = stick.xAxis.value
        let y = stick.yAxis.value
        if y > 0.5 { result.insert(up) }
        if y < -0.5 { result.insert(down) }
        if x < -0.5 { result.insert(left) }
        if x > 0.5 { result.insert(right) }
    }

    /// Keeps the emulator page from reading the controller itself, so only the mapped buttons reach the game.
    static func prepare(_ configuration: WKWebViewConfiguration) {
        let source = """
        (function () {
          try {
            Object.defineProperty(navigator, 'getGamepads', { value: function () { return []; }, configurable: true, writable: true });
          } catch (e) {}
          window.addEventListener('gamepadconnected', function (e) { e.stopImmediatePropagation(); }, true);
          window.addEventListener('gamepaddisconnected', function (e) { e.stopImmediatePropagation(); }, true);
        })();
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
    }
}

/// Sends controller input to this emulator while it is the one on screen.
struct EmulatorGamepadConnection: ViewModifier {
    var system: EmulatorGamepadSystem
    var isActive: Bool
    @Binding var showsMapping: Bool
    var send: (String, Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { update(isActive) }
            .onChange(of: isActive) { _, active in update(active) }
            .onDisappear { EmulatorGamepad.shared.detach(system) }
            .sheet(isPresented: $showsMapping) {
                EmulatorGamepadSheet(system: system)
            }
    }

    private func update(_ active: Bool) {
        if active {
            EmulatorGamepad.shared.attach(system, send: send)
        } else {
            EmulatorGamepad.shared.detach(system)
        }
    }
}

struct EmulatorGamepadButton: View {
    var action: () -> Void
    @ObservedObject private var gamepad = EmulatorGamepad.shared

    var body: some View {
        Button(action: action) {
            Label("Controller", systemImage: gamepad.selectedName == nil ? "gamecontroller" : "gamecontroller.fill")
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .help(gamepad.selectedName.map { "\($0) is connected. Click to map the buttons." }
            ?? "Connect a game controller and map the buttons")
    }
}

struct EmulatorGamepadSheet: View {
    var system: EmulatorGamepadSystem

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var gamepad = EmulatorGamepad.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(system.title) Controller")
                .font(.headline)

            connection

            Text("Choose a gamepad button for each game button, or click Set and press that button on the controller.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(system.actions) { action in
                        row(action)
                    }
                }
            }
            .frame(minHeight: 260)

            Toggle("Left stick also moves", isOn: Binding(
                get: { gamepad.leftStickMoves(on: system) },
                set: { gamepad.setLeftStickMoves($0, for: system) }
            ))

            HStack {
                Button("Reset Buttons") { gamepad.reset(system) }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
        .onAppear { gamepad.beginMapping(system) }
        .onDisappear { gamepad.endMapping() }
    }

    @ViewBuilder
    private var connection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: gamepad.selectedName == nil ? "gamecontroller" : "gamecontroller.fill")
                    .foregroundStyle(gamepad.selectedName == nil ? Color.secondary : Color.green)
                if gamepad.controllers.count > 1 {
                    Picker("Controller", selection: Binding(
                        get: { gamepad.selectedID },
                        set: { gamepad.select($0) }
                    )) {
                        ForEach(gamepad.controllers) { controller in
                            Text(controller.name).tag(Optional(controller.id))
                        }
                    }
                    .labelsHidden()
                } else if let name = gamepad.selectedName {
                    Text("\(name) is connected")
                } else {
                    Text(gamepad.isSearching ? "Looking for a controller…" : "No controller connected")
                }
                Spacer(minLength: 0)
            }
            if gamepad.selectedName == nil {
                Text("Plug in a controller, or pair a Bluetooth controller in Bluetooth Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Find Controller") { gamepad.findController() }
                        .disabled(gamepad.isSearching)
                    Button("Bluetooth Settings…") { gamepad.openBluetoothSettings() }
                }
            }
        }
    }

    private func row(_ action: EmulatorGamepadAction) -> some View {
        let listening = gamepad.listeningAction == action.id
        return HStack(spacing: 8) {
            Circle()
                .fill(gamepad.isHeld(action.id, on: system) ? Color.green : Color.secondary.opacity(0.25))
                .frame(width: 8, height: 8)
            Text(action.title)
                .frame(width: 70, alignment: .leading)
            Picker(action.title, selection: Binding(
                get: { gamepad.input(for: action.id, on: system) },
                set: { gamepad.setInput($0, for: action.id, on: system) }
            )) {
                ForEach(GamepadInput.allCases) { input in
                    Text(input.title).tag(input)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            Button(listening ? "Press a button…" : "Set") {
                gamepad.listeningAction = listening ? nil : action.id
            }
            .frame(width: 130)
            .disabled(gamepad.selectedName == nil)
            .help("Press a button on the controller to use it for \(action.title)")
        }
    }
}
