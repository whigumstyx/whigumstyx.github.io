import SwiftUI

/// Placeholder shown in the Saved websites column while a website is being saved.
struct PendingSavedWebsiteCard: View {
    let title: String
    var paused: Bool = false

    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        VStack(spacing: 4) {
            Text("Saving…")
                .font(appearance.rightSidebarFont(weight: .semibold))
            Text(title)
                .font(appearance.rightSidebarFont(delta: -1))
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

    private let period: TimeInterval = 1.8
    private let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { timeline in
            outline
                .opacity(Self.opacity(at: timeline.date.timeIntervalSinceReferenceDate, period: period))
        }
        .accessibilityHidden(true)
    }

    private var outline: some View {
        ZStack {
            if colorScheme == .light {
                // Keeps the white dots readable on a light background.
                shape.stroke(
                    Color.black.opacity(0.35),
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [0.5, 6])
                )
            }
            shape.stroke(
                Color.white,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 6])
            )
        }
        .padding(1.5)
    }

    private static func opacity(at time: TimeInterval, period: TimeInterval) -> Double {
        let wave = 0.5 + 0.5 * sin(time / period * 2 * .pi)
        return 0.12 + 0.88 * wave
    }
}
