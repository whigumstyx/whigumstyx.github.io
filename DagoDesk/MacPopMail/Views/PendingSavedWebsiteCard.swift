import AppKit
import QuartzCore
import SwiftUI

/// Placeholder shown in the Saved websites column while a website is being saved.
struct PendingSavedWebsiteCard: View {
    let title: String
    var paused: Bool = false

    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        VStack(spacing: 4) {
            Text("Saving…")
                .font(appearance.sidebarListFont(.savedWebsites, weight: .semibold))
            Text(title)
                .font(appearance.sidebarListFont(.savedWebsites, delta: -1))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            PendingSavedWebsiteOutline(paused: paused)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// White dotted outline that continuously fades in and out.
private struct PendingSavedWebsiteOutline: View {
    var paused: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        PendingSavedWebsiteOutlineHost(light: colorScheme == .light, paused: paused || !enabled)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct PendingSavedWebsiteOutlineHost: NSViewRepresentable {
    var light: Bool
    var paused: Bool

    func makeNSView(context: Context) -> PendingSavedWebsiteOutlineView {
        let view = PendingSavedWebsiteOutlineView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PendingSavedWebsiteOutlineView, context: Context) {
        view.light = light
        view.paused = paused
    }
}

private final class PendingSavedWebsiteOutlineView: AmbientEffectView {
    private let period: TimeInterval = 1.8
    private let shade = CAShapeLayer()
    private let dots = CAShapeLayer()

    var light = false {
        didSet {
            guard light != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shade.isHidden = !light
            CATransaction.commit()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        // Keeps the white dots readable on a light background.
        style(shade, color: AmbientSprite.color(0, 0, 0, 0.35), width: 3.5)
        style(dots, color: AmbientSprite.color(1, 1, 1), width: 2)
        shade.isHidden = true
        stage.addSublayer(shade)
        stage.addSublayer(dots)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func style(_ shape: CAShapeLayer, color: CGColor, width: CGFloat) {
        shape.fillColor = nil
        shape.strokeColor = color
        shape.lineWidth = width
        shape.lineCap = .round
        shape.lineDashPattern = [0.5, 6]
    }

    override func sizeChanged(_ size: CGSize) {
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
        guard rect.width > 0, rect.height > 0 else { return }
        let path = RoundedRectangle(cornerRadius: 8, style: .continuous).path(in: rect).cgPath
        shade.path = path
        dots.path = path
    }

    override func render(at time: TimeInterval) {
        let wave = 0.5 + 0.5 * sin(time / period * 2 * .pi)
        stage.opacity = Float(0.12 + 0.88 * wave)
    }
}
