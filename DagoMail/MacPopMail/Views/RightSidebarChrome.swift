import SwiftUI

/// How far a right sidebar reaches over the column, or the page, on its left.
enum RightSidebarOverlap {
    static let amount: CGFloat = 8
}

/// Open and close motion for the right sidebar columns.
enum RightSidebarMotion {
    static let animation = Animation.easeInOut(duration: 0.34)
}

/// Keeps the narrow bar and the open column in place and slides the width
/// between them, so the column eases open and closed.
struct RightSidebarSlide<Expanded: View, Collapsed: View>: View {
    var isExpanded: Bool
    var collapsedWidth: CGFloat
    var expandedWidth: CGFloat
    @ViewBuilder var expanded: () -> Expanded
    @ViewBuilder var collapsed: () -> Collapsed

    var body: some View {
        let width = isExpanded ? expandedWidth : collapsedWidth
        ZStack(alignment: .trailing) {
            expanded()
                .frame(width: expandedWidth, alignment: .trailing)
                .opacity(isExpanded ? 1 : 0)
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
            collapsed()
                .frame(width: collapsedWidth)
                .opacity(isExpanded ? 0 : 1)
                .allowsHitTesting(!isExpanded)
                .accessibilityHidden(isExpanded)
        }
        .frame(width: width, alignment: .trailing)
        .frame(maxHeight: .infinity, alignment: .trailing)
        .clipped()
        .animation(RightSidebarMotion.animation, value: isExpanded)
    }
}

/// Leading edge of a right sidebar: rounded where it overlaps the view on its left.
struct OverlappingSidebarShape: Shape {
    var radius: CGFloat = RightSidebarOverlap.amount

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

extension View {
    /// Draws this right sidebar over the column or page on its left.
    /// Higher `stackOrder` sits above the sidebar to the left.
    func overlappingRightSidebar(stackOrder: Double) -> some View {
        let overlap = RightSidebarOverlap.amount
        return self
            .clipShape(OverlappingSidebarShape())
            .shadow(color: Color.black.opacity(0.32), radius: 3.5, x: -1.5, y: 0)
            .padding(.leading, -overlap)
            .zIndex(stackOrder)
    }
}

/// Stored names for the right-hand sidebar bars.
enum RightSidebarTitles {
    static let savedKey = "dagomail.savedWebsitesBarTitle"
    static let railTabTitlesKey = "dagomail.rightRailTabTitles"

    static func savedCollapsedName(_ stored: String) -> String {
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Saved" : trimmed
    }

    static func savedExpandedName(_ stored: String) -> String {
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Saved websites" : trimmed
    }

    static func railTitles(from raw: String) -> [String: String] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    static func encodeRailTitles(_ titles: [String: String]) -> String {
        guard let data = try? JSONEncoder().encode(titles),
              let raw = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return raw
    }

    static func railName(for tab: String, stored raw: String) -> String {
        let custom = railTitles(from: raw)[tab]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? tab : custom
    }
}

/// Blue and white comets that travel the border of a right sidebar.
/// The family-tree head radius is 2.1; these balls are a little narrower.
struct SidebarBorderLights: View {
    /// Pause while this sidebar is hidden so tab clicks are not waiting on the lights.
    var paused: Bool = false

    private let headRadius: CGFloat = 1.55
    private let tailCount = 14
    private let pointsPerSecond: CGFloat = 92

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: paused)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let inset: CGFloat = 1.2
        let rect = CGRect(x: inset, y: inset, width: max(0, size.width - inset * 2), height: max(0, size.height - inset * 2))
        guard rect.width > 8, rect.height > 8 else { return }
        let path = BorderPath(rect: rect)
        let travel = CGFloat(time) * pointsPerSecond
        drawComet(in: &context, path: path, distance: travel, time: time, phase: 0)
        drawComet(in: &context, path: path, distance: travel + path.length / 2, time: time, phase: .pi)
    }

    private func drawComet(
        in context: inout GraphicsContext,
        path: BorderPath,
        distance: CGFloat,
        time: TimeInterval,
        phase: Double
    ) {
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.15
        for step in stride(from: tailCount, through: 0, by: -1) {
            let point = path.point(at: distance - CGFloat(step) * spacing)
            if step == 0 {
                let glow = head * (1.35 + 0.45 * pulse)
                var halo = context
                halo.addFilter(.blur(radius: 1.6))
                halo.fill(
                    Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: glow * 2, height: glow * 2)),
                    with: .color(mix(pulse).opacity(0.35 + 0.4 * pulse))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - head, y: point.y - head, width: head * 2, height: head * 2)),
                    with: .color(mix(pulse))
                )
                let core = head * 0.48
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - core, y: point.y - core, width: core * 2, height: core * 2)),
                    with: .color(.white.opacity(0.55 + 0.45 * pulse))
                )
            } else {
                let t = CGFloat(step) / CGFloat(tailCount)
                let radius = head * (1 - t) + 0.28 * t
                let fade = (1 - t) * (1 - t)
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(mix(pulse).opacity(0.78 * fade + 0.05))
                )
            }
        }
    }

    private func mix(_ pulse: Double) -> Color {
        Color(
            red: 0.16 + 0.84 * pulse,
            green: 0.42 + 0.58 * pulse,
            blue: 1.0
        )
    }
}

private struct BorderPath {
    let rect: CGRect

    var length: CGFloat {
        2 * (rect.width + rect.height)
    }

    func point(at distance: CGFloat) -> CGPoint {
        var traveled = distance.truncatingRemainder(dividingBy: length)
        if traveled < 0 { traveled += length }
        if traveled <= rect.width {
            return CGPoint(x: rect.minX + traveled, y: rect.minY)
        }
        traveled -= rect.width
        if traveled <= rect.height {
            return CGPoint(x: rect.maxX, y: rect.minY + traveled)
        }
        traveled -= rect.height
        if traveled <= rect.width {
            return CGPoint(x: rect.maxX - traveled, y: rect.maxY)
        }
        traveled -= rect.width
        return CGPoint(x: rect.minX, y: rect.maxY - traveled)
    }
}

/// Column name pressed into the sidebar, with a dark cut and a light lower lip.
struct EmbeddedSidebarName: View {
    let text: String
    var font: Font
    /// Collapsed bars show the name on its side.
    var vertical: Bool = false

    var body: some View {
        let label = ZStack {
            Text(text)
                .foregroundStyle(Color.white.opacity(0.38))
                .offset(x: 0.6, y: 0.8)
            Text(text)
                .foregroundStyle(Color.black.opacity(0.7))
                .offset(x: -0.5, y: -0.6)
            Text(text)
                .foregroundStyle(Color.primary.opacity(0.48))
        }
        .font(font)
        .compositingGroup()

        Group {
            if vertical {
                // Swap the layout size so a short name and a long name start at the same top edge.
                SidewaysSidebarLabel {
                    label
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                        .fixedSize()
                }
            } else {
                label
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityLabel(text)
    }
}

/// Reports the rotated name's tall, narrow size so neighboring sidebar labels line up.
private struct SidewaysSidebarLabel<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var textSize = CGSize(width: 16, height: 16)

    var body: some View {
        ZStack {
            content()
                .hidden()
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(key: SidewaysSidebarLabelSizeKey.self, value: geo.size)
                    }
                }
            content()
                .rotationEffect(.degrees(-90))
        }
        .onPreferenceChange(SidewaysSidebarLabelSizeKey.self) { textSize = $0 }
        .frame(width: max(textSize.height, 1), height: max(textSize.width, 1))
    }
}

private struct SidewaysSidebarLabelSizeKey: PreferenceKey {
    static var defaultValue = CGSize(width: 16, height: 16)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

/// Font family and size for the right sidebars.
struct RightSidebarFontControls: View {
    @ObservedObject var appearance: AppearanceSettings
    @AppStorage("dagomail.rightSidebar.fontControlsExpanded") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text("Fonts")
                        .font(appearance.rightSidebarFont(weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse right sidebar fonts" : "Expand right sidebar fonts")

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Right sidebar font")
                        .font(appearance.font(named: appearance.rightSidebarFontName, size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Picker("Right sidebar family", selection: $appearance.rightSidebarFontName) {
                        ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Picker("Right sidebar size", selection: $appearance.rightSidebarFontSize) {
                        ForEach(AppearanceSettings.rightSidebarSizes, id: \.self) { value in
                            Text("\(Int(value)) pt").tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }
}

struct RightSidebarRenameSheet: View {
    let title: String
    @Binding var text: String
    var onCancel: () -> Void
    var onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)
            TextField("Bar name", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(onSave)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
