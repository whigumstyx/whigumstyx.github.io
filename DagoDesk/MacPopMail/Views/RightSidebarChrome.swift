import SwiftUI

/// How far a right sidebar reaches over the column, or the page, on its left.
enum RightSidebarOverlap {
    static let amount: CGFloat = 8
}

/// Open and close motion for the right sidebar columns.
enum RightSidebarMotion {
    static let animation = Animation.easeInOut(duration: 0.34)
}

/// Twice the earlier column chevron. The artwork points left; flip it when the column opens the other way.
struct ColumnChevron: View {
    var pointsLeft: Bool
    var size: CGFloat = 26
    var color: Color = Color.secondary

    var body: some View {
        Image("ColumnChevron")
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .scaleEffect(x: pointsLeft ? 1 : -1, y: 1)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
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

/// White comets that travel the outer folder-tab outline.
struct TabBorderLights: View {
    var paused: Bool = false

    private let headRadius: CGFloat = 1.45
    private let tailCount = 12
    private let pointsPerSecond: CGFloat = 78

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
        let inset: CGFloat = 1.4
        let rect = CGRect(x: inset, y: inset, width: max(0, size.width - inset * 2), height: max(0, size.height - inset * 2))
        guard rect.width > 16, rect.height > 12 else { return }
        let path = FolderTabPerimeter(rect: rect)
        guard path.length > 20 else { return }
        let travel = CGFloat(time) * pointsPerSecond
        drawComet(in: &context, path: path, distance: travel, time: time, phase: 0)
        drawComet(in: &context, path: path, distance: travel + path.length / 2, time: time, phase: .pi)
    }

    private func drawComet(
        in context: inout GraphicsContext,
        path: FolderTabPerimeter,
        distance: CGFloat,
        time: TimeInterval,
        phase: Double
    ) {
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.1
        for step in stride(from: tailCount, through: 0, by: -1) {
            let point = path.point(at: distance - CGFloat(step) * spacing)
            if step == 0 {
                let glow = head * (1.35 + 0.4 * pulse)
                var halo = context
                halo.addFilter(.blur(radius: 1.5))
                halo.fill(
                    Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: glow * 2, height: glow * 2)),
                    with: .color(.white.opacity(0.28 + 0.4 * pulse))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - head, y: point.y - head, width: head * 2, height: head * 2)),
                    with: .color(.white.opacity(0.72 + 0.28 * pulse))
                )
            } else {
                let t = CGFloat(step) / CGFloat(tailCount)
                let radius = head * (1 - t) + 0.24 * t
                let fade = (1 - t) * (1 - t)
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(.white.opacity(0.7 * fade + 0.04))
                )
            }
        }
    }
}

/// White light balls that travel around the top of a top workspace tab.
struct TabTopLights: View {
    var phaseOffset: Double = 0

    private let headRadius: CGFloat = 1.45
    private let tailCount = 10
    private let pointsPerSecond: CGFloat = 64

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let inset: CGFloat = 1.4
        let rect = CGRect(x: inset, y: inset, width: max(0, size.width - inset * 2), height: max(0, size.height - inset * 2))
        guard rect.width > 16, rect.height > 12 else { return }
        let path = FolderTabPerimeter(rect: rect)
        guard path.topLength > 16 else { return }
        let travel = CGFloat(time + phaseOffset) * pointsPerSecond
        drawComet(in: &context, path: path, distance: travel, time: time, phase: phaseOffset)
        drawComet(in: &context, path: path, distance: travel + path.topLength / 2, time: time, phase: phaseOffset + .pi)
    }

    private func drawComet(
        in context: inout GraphicsContext,
        path: FolderTabPerimeter,
        distance: CGFloat,
        time: TimeInterval,
        phase: Double
    ) {
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.1
        let wrapped = path.wrappedTopDistance(distance)
        let endFade = min(1, min(wrapped, path.topLength - wrapped) / 10)
        guard endFade > 0.02 else { return }
        for step in stride(from: tailCount, through: 0, by: -1) {
            let along = wrapped - CGFloat(step) * spacing
            guard along >= 0, along <= path.topLength else { continue }
            let point = path.topPoint(at: along)
            if step == 0 {
                let glow = head * (1.35 + 0.4 * pulse)
                var halo = context
                halo.addFilter(.blur(radius: 1.5))
                halo.fill(
                    Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: glow * 2, height: glow * 2)),
                    with: .color(.white.opacity((0.28 + 0.4 * pulse) * endFade))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - head, y: point.y - head, width: head * 2, height: head * 2)),
                    with: .color(.white.opacity((0.72 + 0.28 * pulse) * endFade))
                )
            } else {
                let t = CGFloat(step) / CGFloat(tailCount)
                let radius = head * (1 - t) + 0.24 * t
                let fade = (1 - t) * (1 - t)
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(.white.opacity((0.7 * fade + 0.04) * endFade))
                )
            }
        }
    }
}

/// Samples the closed folder-tab outline so a light can travel its perimeter.
private struct FolderTabPerimeter {
    let points: [CGPoint]
    let cumulative: [CGFloat]
    let length: CGFloat

    init(rect: CGRect) {
        let flare = FolderTabShape.defaultFlare
        let f = min(max(flare, 4), rect.width * 0.32)
        let bodyWidth = max(0, rect.width - 2 * f)
        let r = min(FolderTabShape.defaultCornerRadius, rect.height / 2.4, bodyWidth / 2)
        let left = rect.minX + f
        let right = rect.maxX - f
        var sampled: [CGPoint] = [CGPoint(x: rect.minX, y: rect.maxY)]
        Self.appendCurve(
            &sampled,
            from: CGPoint(x: rect.minX, y: rect.maxY),
            control1: CGPoint(x: rect.minX + f * 0.12, y: rect.maxY),
            control2: CGPoint(x: left, y: rect.maxY - f * 0.42),
            to: CGPoint(x: left, y: rect.minY + r)
        )
        Self.appendQuad(
            &sampled,
            from: CGPoint(x: left, y: rect.minY + r),
            control: CGPoint(x: left, y: rect.minY),
            to: CGPoint(x: left + r, y: rect.minY)
        )
        sampled.append(CGPoint(x: right - r, y: rect.minY))
        Self.appendQuad(
            &sampled,
            from: CGPoint(x: right - r, y: rect.minY),
            control: CGPoint(x: right, y: rect.minY),
            to: CGPoint(x: right, y: rect.minY + r)
        )
        Self.appendCurve(
            &sampled,
            from: CGPoint(x: right, y: rect.minY + r),
            control1: CGPoint(x: right, y: rect.maxY - f * 0.42),
            control2: CGPoint(x: rect.maxX - f * 0.12, y: rect.maxY),
            to: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        sampled.append(CGPoint(x: rect.minX, y: rect.maxY))

        var distances: [CGFloat] = [0]
        var total: CGFloat = 0
        for index in 1..<sampled.count {
            let dx = sampled[index].x - sampled[index - 1].x
            let dy = sampled[index].y - sampled[index - 1].y
            total += hypot(dx, dy)
            distances.append(total)
        }
        points = sampled
        cumulative = distances
        length = total
    }

    /// Length of the outline from the left bottom, around the top, to the right bottom.
    var topLength: CGFloat {
        guard cumulative.count >= 2 else { return 0 }
        return cumulative[cumulative.count - 2]
    }

    func wrappedTopDistance(_ distance: CGFloat) -> CGFloat {
        let span = topLength
        guard span > 0 else { return 0 }
        var traveled = distance.truncatingRemainder(dividingBy: span)
        if traveled < 0 { traveled += span }
        return traveled
    }

    func topPoint(at distance: CGFloat) -> CGPoint {
        let span = topLength
        guard span > 0, points.count > 2 else { return points.first ?? .zero }
        let traveled = min(max(distance, 0), span)
        var low = 0
        var high = cumulative.count - 2
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] < traveled {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let index = max(1, low)
        let start = cumulative[index - 1]
        let piece = max(0.001, cumulative[index] - start)
        let t = (traveled - start) / piece
        let a = points[index - 1]
        let b = points[index]
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    func point(at distance: CGFloat) -> CGPoint {
        guard length > 0, points.count > 1 else { return points.first ?? .zero }
        var traveled = distance.truncatingRemainder(dividingBy: length)
        if traveled < 0 { traveled += length }
        var low = 0
        var high = cumulative.count - 1
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] < traveled {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let index = max(1, low)
        let start = cumulative[index - 1]
        let span = max(0.001, cumulative[index] - start)
        let t = (traveled - start) / span
        let a = points[index - 1]
        let b = points[index]
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private static func appendCurve(
        _ points: inout [CGPoint],
        from: CGPoint,
        control1: CGPoint,
        control2: CGPoint,
        to: CGPoint
    ) {
        for step in 1...10 {
            let t = CGFloat(step) / 10
            let u = 1 - t
            let x = u * u * u * from.x + 3 * u * u * t * control1.x + 3 * u * t * t * control2.x + t * t * t * to.x
            let y = u * u * u * from.y + 3 * u * u * t * control1.y + 3 * u * t * t * control2.y + t * t * t * to.y
            points.append(CGPoint(x: x, y: y))
        }
    }

    private static func appendQuad(
        _ points: inout [CGPoint],
        from: CGPoint,
        control: CGPoint,
        to: CGPoint
    ) {
        for step in 1...8 {
            let t = CGFloat(step) / 8
            let u = 1 - t
            let x = u * u * from.x + 2 * u * t * control.x + t * t * to.x
            let y = u * u * from.y + 2 * u * t * control.y + t * t * to.y
            points.append(CGPoint(x: x, y: y))
        }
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
                        .font(appearance.fontControlHeaderFont)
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

/// A sidebar row lights up while the pointer is over it.
private struct SidebarRowHover: ViewModifier {
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var hovering = false
    var cornerRadius: CGFloat = 6

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(hovering ? appearance.mailboxIconColor.opacity(0.16) : Color.clear)
            )
            .onHover { hovering = $0 }
    }
}

extension View {
    func sidebarRowHover(cornerRadius: CGFloat = 6) -> some View {
        modifier(SidebarRowHover(cornerRadius: cornerRadius))
    }
}
