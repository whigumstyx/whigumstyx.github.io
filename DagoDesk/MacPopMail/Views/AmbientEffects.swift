import AppKit
import QuartzCore
import SwiftUI

private struct AmbientEffectsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False inside hidden workspaces and collapsed columns, so their ambient effects stop.
    var ambientEffectsEnabled: Bool {
        get { self[AmbientEffectsEnabledKey.self] }
        set { self[AmbientEffectsEnabledKey.self] = newValue }
    }
}

extension View {
    func ambientEffects(enabled: Bool) -> some View {
        transformEnvironment(\.ambientEffectsEnabled) { $0 = $0 && enabled }
    }
}

/// One shared frame clock for every ambient effect in the app.
/// Effects move Core Animation layers directly, so a frame never updates the SwiftUI view graph.
/// The clock stops while the app is inactive or no effect is on screen.
@MainActor
final class AmbientEffectClock {
    static let shared = AmbientEffectClock()
    static let frameInterval: TimeInterval = 1.0 / 20.0

    private let clients = NSHashTable<AmbientEffectView>.weakObjects()
    private var timer: Timer?

    private init() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in names {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AmbientEffectClock.shared.refresh() }
            }
        }
    }

    func add(_ client: AmbientEffectView) {
        clients.add(client)
        refresh()
    }

    func remove(_ client: AmbientEffectView) {
        clients.remove(client)
        refresh()
    }

    func refresh() {
        let running = NSApp.isActive && !NSApp.isHidden && clients.allObjects.contains { $0.wantsFrames }
        if running, timer == nil {
            let next = Timer(timeInterval: Self.frameInterval, repeats: true) { _ in
                MainActor.assumeIsolated { AmbientEffectClock.shared.tick() }
            }
            next.tolerance = Self.frameInterval * 0.15
            RunLoop.main.add(next, forMode: .common)
            timer = next
        } else if !running, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }

    private func tick() {
        let time = Date.timeIntervalSinceReferenceDate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var any = false
        for client in clients.allObjects where client.wantsFrames {
            any = true
            if client.isOnScreen { client.render(at: time) }
        }
        CATransaction.commit()
        if !any { refresh() }
    }
}

/// Hosts an ambient effect as Core Animation layers. Subclasses draw in SwiftUI's top-left coordinates.
@MainActor
class AmbientEffectView: NSView {
    let stage = CALayer()
    private var lastSize: CGSize = .zero

    var paused = false {
        didSet {
            guard paused != oldValue else { return }
            AmbientEffectClock.shared.refresh()
            if !paused { redraw() }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        layer?.addSublayer(stage)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { true }

    var wantsFrames: Bool {
        guard !paused, let window, window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible) else { return false }
        return !isHiddenOrHasHiddenAncestor
    }

    var isOnScreen: Bool {
        let visible = visibleRect
        return visible.width > 0 && visible.height > 0
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            AmbientEffectClock.shared.remove(self)
        } else {
            AmbientEffectClock.shared.add(self)
            redraw()
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        AmbientEffectClock.shared.refresh()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        AmbientEffectClock.shared.refresh()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize != lastSize else { return }
        lastSize = newSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.bounds = CGRect(origin: .zero, size: newSize)
        stage.position = CGPoint(x: newSize.width / 2, y: newSize.height / 2)
        sizeChanged(newSize)
        render(at: Date.timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        render(at: Date.timeIntervalSinceReferenceDate)
        CATransaction.commit()
    }

    func sizeChanged(_ size: CGSize) {}
    func render(at time: TimeInterval) {}

    /// Converts a top-left point into the stage's bottom-left coordinates.
    func place(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }
}

enum AmbientSprite {
    static func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    static func color(_ color: Color) -> CGColor {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return ns.cgColor
    }

    static func image(size: CGSize, scale: CGFloat = 4, draw: (CGContext) -> Void) -> CGImage? {
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        draw(context)
        return context.makeImage()
    }

    /// A soft disc that matches a circle of radius `radius` blurred by `blur`.
    /// The image spans `radius + 2 * blur` from its center.
    static func glow(radius: CGFloat, blur: CGFloat, color: CGColor) -> CGImage? {
        let outer = radius + 2 * blur
        let size = CGSize(width: outer * 2, height: outer * 2)
        let scale = min(4, 128 / max(size.width, 1))
        return image(size: size, scale: scale) { context in
            let steps = 24
            var colors: [CGColor] = []
            var locations: [CGFloat] = []
            let sigma = max(blur, 0.01)
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let distance = t * outer
                let alpha = 0.5 * erfc(Double((distance - radius) / (sigma * 1.4142)))
                colors.append(color.copy(alpha: (color.alpha) * CGFloat(step == steps ? 0 : alpha)) ?? color)
                locations.append(t)
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { return }
            let center = CGPoint(x: outer, y: outer)
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: outer, options: [])
        }
    }

    /// A round dot of unit size that is scaled into place.
    static func dot(_ color: CGColor) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 2, height: 2)
        layer.cornerRadius = 1
        layer.backgroundColor = color
        return layer
    }

    static func setDot(_ layer: CALayer, at center: CGPoint, radius: CGFloat, opacity: Double) {
        layer.position = center
        layer.transform = CATransform3DMakeScale(radius, radius, 1)
        layer.opacity = Float(max(0, min(1, opacity)))
    }
}

/// A light ball with a fading tail, built from small layers.
@MainActor
final class AmbientComet {
    let root = CALayer()
    private let tail: [CALayer]
    private let halo = CALayer()
    private let head: CALayer
    private let core: CALayer?
    private let haloRadius: CGFloat
    private let haloBlur: CGFloat

    init(tailCount: Int, color: CGColor, haloColor: CGColor, haloRadius: CGFloat, haloBlur: CGFloat, hasCore: Bool) {
        self.haloRadius = haloRadius
        self.haloBlur = haloBlur
        tail = (0..<tailCount).map { _ in AmbientSprite.dot(color) }
        head = AmbientSprite.dot(color)
        core = hasCore ? AmbientSprite.dot(AmbientSprite.color(1, 1, 1)) : nil
        let outer = haloRadius + 2 * haloBlur
        halo.bounds = CGRect(x: 0, y: 0, width: outer * 2, height: outer * 2)
        halo.contents = AmbientSprite.glow(radius: haloRadius, blur: haloBlur, color: haloColor)
        for layer in tail.reversed() { root.addSublayer(layer) }
        root.addSublayer(halo)
        root.addSublayer(head)
        if let core { root.addSublayer(core) }
    }

    func setColor(_ color: CGColor) {
        for layer in tail { layer.backgroundColor = color }
        head.backgroundColor = color
    }

    func setHaloImage(_ image: CGImage?) {
        halo.contents = image
    }

    /// `step` runs from 1 (next to the head) to the tail length.
    func setTail(_ step: Int, at center: CGPoint?, radius: CGFloat, opacity: Double) {
        let layer = tail[step - 1]
        guard let center else {
            layer.isHidden = true
            return
        }
        if layer.isHidden { layer.isHidden = false }
        AmbientSprite.setDot(layer, at: center, radius: radius, opacity: opacity)
    }

    func setHead(at center: CGPoint?, radius: CGFloat, opacity: Double, glow: CGFloat, glowOpacity: Double, coreOpacity: Double = 0) {
        let hidden = center == nil
        for layer in [halo, head, core].compactMap({ $0 }) where layer.isHidden != hidden {
            layer.isHidden = hidden
        }
        guard let center else { return }
        let scale = (glow + 2 * haloBlur) / (haloRadius + 2 * haloBlur)
        halo.position = center
        halo.transform = CATransform3DMakeScale(scale, scale, 1)
        halo.opacity = Float(max(0, min(1, glowOpacity)))
        AmbientSprite.setDot(head, at: center, radius: radius, opacity: opacity)
        if let core {
            AmbientSprite.setDot(core, at: center, radius: radius * 0.48, opacity: coreOpacity)
        }
    }
}
