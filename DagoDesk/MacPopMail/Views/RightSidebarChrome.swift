import AppKit
import QuartzCore
import SwiftUI

/// How far a right sidebar reaches over the column, or the page, on its left.
enum RightSidebarOverlap {
    static let amount: CGFloat = 8
}

/// How far a left sidebar reaches over the editor on its right.
enum LeftSidebarOverlap {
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
                .ambientEffects(enabled: isExpanded)
                .frame(width: expandedWidth, alignment: .trailing)
                .opacity(isExpanded ? 1 : 0)
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
            collapsed()
                .ambientEffects(enabled: !isExpanded)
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

/// Trailing edge of a left sidebar: rounded where it overlaps the editor on its right.
struct OverlappingLeftSidebarShape: Shape {
    var radius: CGFloat = LeftSidebarOverlap.amount

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + r),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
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

    /// Draws this left sidebar over the editor on its right.
    /// The shadow matches the Files column and falls onto the editor.
    func overlappingLeftSidebar(stackOrder: Double) -> some View {
        let overlap = LeftSidebarOverlap.amount
        return self
            .clipShape(OverlappingLeftSidebarShape())
            .shadow(color: Color.black.opacity(0.32), radius: 3.5, x: 1.5, y: 0)
            .padding(.trailing, -overlap)
            .zIndex(stackOrder)
    }
}

enum LineShadowDirection {
    case down
    case right
}

/// Soft shadow that falls away from a divider line, matching the right columns’ shadow.
struct LineShadow: View {
    static let depth: CGFloat = 7
    var direction: LineShadowDirection = .down

    var body: some View {
        let gradient = LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.26), location: 0),
                .init(color: Color.black.opacity(0.14), location: 0.3),
                .init(color: Color.black.opacity(0.05), location: 0.65),
                .init(color: Color.black.opacity(0), location: 1)
            ],
            startPoint: direction == .down ? .top : .leading,
            endPoint: direction == .down ? .bottom : .trailing
        )
        Group {
            if direction == .down {
                gradient.frame(height: Self.depth)
            } else {
                gradient.frame(width: Self.depth)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Casts a shadow past the bottom or trailing edge of this view.
    func lineShadow(_ direction: LineShadowDirection = .down, enabled: Bool = true) -> some View {
        overlay(alignment: direction == .down ? .bottom : .trailing) {
            if enabled {
                LineShadow(direction: direction)
                    .offset(
                        x: direction == .right ? LineShadow.depth : 0,
                        y: direction == .down ? LineShadow.depth : 0
                    )
            }
        }
        .zIndex(enabled ? 1 : 0)
    }

    /// Draws the shadow inside this view, starting at its top or leading edge.
    func innerLineShadow(_ direction: LineShadowDirection = .down, inset: CGFloat = 1) -> some View {
        overlay(alignment: direction == .down ? .top : .leading) {
            LineShadow(direction: direction)
                .padding(direction == .down ? .top : .leading, inset)
        }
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

    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        SidebarBorderLightsHost(paused: paused || !enabled)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct SidebarBorderLightsHost: NSViewRepresentable {
    var paused: Bool

    func makeNSView(context: Context) -> SidebarBorderLightsView {
        let view = SidebarBorderLightsView(frame: .zero)
        view.paused = paused
        return view
    }

    func updateNSView(_ view: SidebarBorderLightsView, context: Context) {
        view.paused = paused
    }
}

private final class SidebarBorderLightsView: AmbientEffectView {
    private let headRadius: CGFloat = 1.55
    private let tailCount = 14
    private let pointsPerSecond: CGFloat = 92
    private var comets: [AmbientComet] = []
    private var haloSteps = [-1, -1]

    private static let haloShades: [CGImage?] = (0...12).map { step in
        AmbientSprite.glow(radius: 1.55 * 1.5, blur: 1.6, color: mix(Double(step) / 12))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        comets = (0..<2).map { _ in
            AmbientComet(
                tailCount: tailCount, color: Self.mix(0.5), haloColor: Self.mix(0.5),
                haloRadius: headRadius * 1.5, haloBlur: 1.6, hasCore: true
            )
        }
        for comet in comets { stage.addSublayer(comet.root) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func render(at time: TimeInterval) {
        let size = bounds.size
        let inset: CGFloat = 1.2
        let rect = CGRect(x: inset, y: inset, width: max(0, size.width - inset * 2), height: max(0, size.height - inset * 2))
        let fits = rect.width > 8 && rect.height > 8
        stage.isHidden = !fits
        guard fits else { return }
        let path = BorderPath(rect: rect)
        let travel = CGFloat(time) * pointsPerSecond
        drawComet(0, path: path, distance: travel, time: time, phase: 0)
        drawComet(1, path: path, distance: travel + path.length / 2, time: time, phase: .pi)
    }

    private func drawComet(_ index: Int, path: BorderPath, distance: CGFloat, time: TimeInterval, phase: Double) {
        let comet = comets[index]
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.15
        comet.setColor(Self.mix(pulse))
        let shade = Int((pulse * 12).rounded())
        if shade != haloSteps[index] {
            haloSteps[index] = shade
            comet.setHaloImage(Self.haloShades[shade])
        }
        for step in 1...tailCount {
            let t = CGFloat(step) / CGFloat(tailCount)
            let radius = head * (1 - t) + 0.28 * t
            let fade = (1 - t) * (1 - t)
            comet.setTail(step, at: place(path.point(at: distance - CGFloat(step) * spacing)), radius: radius, opacity: 0.78 * fade + 0.05)
        }
        comet.setHead(
            at: place(path.point(at: distance)), radius: head, opacity: 1,
            glow: head * (1.35 + 0.45 * pulse), glowOpacity: 0.35 + 0.4 * pulse,
            coreOpacity: 0.55 + 0.45 * pulse
        )
    }

    private static func mix(_ pulse: Double) -> CGColor {
        AmbientSprite.color(0.16 + 0.84 * pulse, 0.42 + 0.58 * pulse, 1.0)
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

    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        TabBorderLightsHost(paused: paused || !enabled)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct TabBorderLightsHost: NSViewRepresentable {
    var paused: Bool

    func makeNSView(context: Context) -> TabBorderLightsView {
        let view = TabBorderLightsView(frame: .zero)
        view.paused = paused
        return view
    }

    func updateNSView(_ view: TabBorderLightsView, context: Context) {
        view.paused = paused
    }
}

private final class TabBorderLightsView: AmbientEffectView {
    private let headRadius: CGFloat = 1.45
    private let tailCount = 12
    private let pointsPerSecond: CGFloat = 78
    private var comets: [AmbientComet] = []
    private var path: FolderTabPerimeter?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let white = AmbientSprite.color(1, 1, 1)
        comets = (0..<2).map { _ in
            AmbientComet(
                tailCount: tailCount, color: white, haloColor: white,
                haloRadius: headRadius * 1.5, haloBlur: 1.5, hasCore: false
            )
        }
        for comet in comets { stage.addSublayer(comet.root) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sizeChanged(_ size: CGSize) {
        let inset: CGFloat = 1.4
        let rect = CGRect(x: inset, y: inset, width: max(0, size.width - inset * 2), height: max(0, size.height - inset * 2))
        guard rect.width > 16, rect.height > 12 else {
            path = nil
            return
        }
        let next = FolderTabPerimeter(rect: rect)
        path = next.length > 20 ? next : nil
    }

    override func render(at time: TimeInterval) {
        stage.isHidden = path == nil
        guard let path else { return }
        let travel = CGFloat(time) * pointsPerSecond
        drawComet(comets[0], path: path, distance: travel, time: time, phase: 0)
        drawComet(comets[1], path: path, distance: travel + path.length / 2, time: time, phase: .pi)
    }

    private func drawComet(_ comet: AmbientComet, path: FolderTabPerimeter, distance: CGFloat, time: TimeInterval, phase: Double) {
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.1
        for step in 1...tailCount {
            let t = CGFloat(step) / CGFloat(tailCount)
            let radius = head * (1 - t) + 0.24 * t
            let fade = (1 - t) * (1 - t)
            comet.setTail(step, at: place(path.point(at: distance - CGFloat(step) * spacing)), radius: radius, opacity: 0.7 * fade + 0.04)
        }
        comet.setHead(
            at: place(path.point(at: distance)), radius: head, opacity: 0.72 + 0.28 * pulse,
            glow: head * (1.35 + 0.4 * pulse), glowOpacity: 0.28 + 0.4 * pulse
        )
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

struct TopTabBoundsKey: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] = []

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func topTabBounds() -> some View {
        anchorPreference(key: TopTabBoundsKey.self, value: .bounds) { anchor -> [Anchor<CGRect>] in
            [anchor]
        }
    }

    func topTabLights() -> some View {
        overlayPreferenceValue(TopTabBoundsKey.self) { (anchors: [Anchor<CGRect>]) in
            TopTabLightsOverlay(anchors: anchors)
        }
    }
}

private struct TopTabLightsOverlay: View {
    let anchors: [Anchor<CGRect>]

    var body: some View {
        GeometryReader { proxy in
            TopTabLights(frames: frames(in: proxy))
        }
        .allowsHitTesting(false)
    }

    private func frames(in proxy: GeometryProxy) -> [CGRect] {
        anchors.map { proxy[$0] }
    }
}

/// Three light balls that wander at random over the outlines of the top tabs.
struct TopTabLights: View {
    let frames: [CGRect]

    @Environment(\.ambientEffectsEnabled) private var enabled

    var body: some View {
        TopTabLightsHost(frames: frames, paused: !enabled)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct TopTabLightsHost: NSViewRepresentable {
    let frames: [CGRect]
    var paused: Bool

    func makeNSView(context: Context) -> TopTabLightsView {
        let view = TopTabLightsView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: TopTabLightsView, context: Context) {
        view.paused = paused
        view.frames = frames
    }
}

private final class TopTabLightsView: AmbientEffectView {
    private let swarm = TopTabLightSwarm()
    private let headRadius: CGFloat = 1.7
    private let tailCount = 14
    private var comets: [AmbientComet] = []

    var frames: [CGRect] = [] {
        didSet {
            if frames != oldValue { redraw() }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let white = AmbientSprite.color(1, 1, 1)
        comets = (0..<3).map { _ in
            AmbientComet(
                tailCount: tailCount, color: white, haloColor: AmbientSprite.color(0.45, 0.68, 1),
                haloRadius: headRadius * 1.6, haloBlur: 1.7, hasCore: false
            )
        }
        for comet in comets { stage.addSublayer(comet.root) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func render(at time: TimeInterval) {
        swarm.advance(frames: frames, time: time)
        for (index, comet) in comets.enumerated() {
            guard index < swarm.balls.count else {
                comet.root.isHidden = true
                continue
            }
            comet.root.isHidden = false
            drawComet(comet, ball: swarm.balls[index], time: time)
        }
    }

    private func drawComet(_ comet: AmbientComet, ball: TopTabLightSwarm.Ball, time: TimeInterval) {
        let pulse = 0.5 + 0.5 * sin((time / 1.5) * .pi * 2 + ball.phase)
        let head = headRadius * (0.84 + 0.28 * pulse)
        let spacing: CGFloat = 1.2
        for step in 1...tailCount {
            let t = CGFloat(step) / CGFloat(tailCount)
            let radius = head * (1 - t) + 0.26 * t
            let fade = (1 - t) * (1 - t)
            let point = ball.trailPoint(back: CGFloat(step) * spacing).map(place)
            comet.setTail(step, at: point, radius: radius, opacity: 0.72 * fade + 0.04)
        }
        comet.setHead(
            at: ball.trailPoint(back: 0).map(place), radius: head, opacity: 0.78 + 0.22 * pulse,
            glow: head * (1.4 + 0.45 * pulse), glowOpacity: 0.4 + 0.35 * pulse
        )
    }
}

private final class TopTabLightSwarm {
    struct Ball {
        var edge: Int
        var forward: Bool
        var distance: CGFloat
        var speed: CGFloat
        var phase: Double
        var heading: CGFloat
        var trail: [CGPoint]

        func trailPoint(back: CGFloat) -> CGPoint? {
            guard var current = trail.last else { return nil }
            var remaining = back
            var index = trail.count - 1
            while index > 0 {
                let previous = trail[index - 1]
                let piece = hypot(current.x - previous.x, current.y - previous.y)
                if piece >= remaining, piece > 0 {
                    let t = remaining / piece
                    return CGPoint(x: current.x + (previous.x - current.x) * t, y: current.y + (previous.y - current.y) * t)
                }
                remaining -= piece
                current = previous
                index -= 1
            }
            return back == 0 ? trail.last : nil
        }
    }

    private(set) var balls: [Ball] = []
    private var graph = TopTabGraph(frames: [])
    private var frames: [CGRect] = []
    private var lastTime: TimeInterval?

    func advance(frames newFrames: [CGRect], time: TimeInterval) {
        let changed = newFrames.count != frames.count || zip(newFrames, frames).contains { new, old in
            abs(new.minX - old.minX) > 0.5 || abs(new.minY - old.minY) > 0.5
                || abs(new.width - old.width) > 0.5 || abs(new.height - old.height) > 0.5
        }
        if changed {
            let next = TopTabGraph(frames: newFrames)
            let sameShape = next.edges.count == graph.edges.count && !balls.isEmpty
            graph = next
            frames = newFrames
            if sameShape {
                for index in balls.indices {
                    let length = graph.edges[balls[index].edge].length
                    balls[index].distance = min(balls[index].distance, length)
                    balls[index].trail = [position(of: balls[index])]
                }
            } else {
                spawn()
            }
        }
        let elapsed = min(max(time - (lastTime ?? time), 0), 0.1)
        lastTime = time
        guard !graph.edges.isEmpty else { return }
        for index in balls.indices {
            var ball = balls[index]
            var remaining = ball.speed * CGFloat(elapsed)
            while remaining > 0 {
                let step = min(remaining, 1)
                remaining -= step
                move(&ball, by: step)
                ball.trail.append(position(of: ball))
            }
            if ball.trail.count > 40 {
                ball.trail.removeFirst(ball.trail.count - 40)
            }
            balls[index] = ball
        }
    }

    private func spawn() {
        balls = []
        let count = graph.tabCount
        guard count > 0 else { return }
        for slot in 0..<3 {
            let tab = min(count - 1, (slot * count) / 3 + Int.random(in: 0..<max(1, count / 3)))
            let edge = graph.topEdges[tab]
            let length = graph.edges[edge].length
            var ball = Ball(
                edge: edge,
                forward: Bool.random(),
                distance: CGFloat.random(in: 0...max(length, 0.001)),
                speed: CGFloat.random(in: 85...125),
                phase: Double(slot) * 2.1,
                heading: 1,
                trail: []
            )
            ball.heading = ball.forward ? 1 : -1
            ball.trail = [position(of: ball)]
            balls.append(ball)
        }
    }

    private func position(of ball: Ball) -> CGPoint {
        let edge = graph.edges[ball.edge]
        return edge.point(at: ball.forward ? ball.distance : edge.length - ball.distance)
    }

    private func move(_ ball: inout Ball, by amount: CGFloat) {
        ball.distance += amount
        var guardCount = 0
        while ball.distance > graph.edges[ball.edge].length, guardCount < 8 {
            guardCount += 1
            let edge = graph.edges[ball.edge]
            ball.distance -= edge.length
            let node = ball.forward ? edge.end : edge.start
            let options = graph.links[node].filter { $0 != ball.edge }
            guard let next = choose(from: options, at: node, ball: ball) else {
                ball.forward.toggle()
                continue
            }
            ball.edge = next
            ball.forward = graph.edges[next].start == node
            if graph.edges[next].kind != .side {
                ball.heading = ball.forward ? 1 : -1
            }
            if Double.random(in: 0..<1) < 0.18 {
                ball.speed = CGFloat.random(in: 80...130)
            }
        }
        ball.distance = min(ball.distance, graph.edges[ball.edge].length)
    }

    private func choose(from options: [Int], at node: Int, ball: Ball) -> Int? {
        guard !options.isEmpty else { return nil }
        let weights: [Double] = options.map { index in
            let edge = graph.edges[index]
            if edge.kind == .side { return 1.0 }
            let direction: CGFloat = edge.start == node ? 1 : -1
            return direction == ball.heading ? 1.8 : 0.8
        }
        var pick = Double.random(in: 0..<weights.reduce(0, +))
        for (index, weight) in weights.enumerated() {
            pick -= weight
            if pick <= 0 { return options[index] }
        }
        return options.last
    }
}

/// The joined outlines of the top tabs: each tab’s top and bottom, and the sides between them.
private struct TopTabGraph {
    enum Kind { case top, bottom, side }

    struct Edge {
        let start: Int
        let end: Int
        let kind: Kind
        let points: [CGPoint]
        let cumulative: [CGFloat]
        let length: CGFloat

        init(start: Int, end: Int, kind: Kind, points: [CGPoint]) {
            self.start = start
            self.end = end
            self.kind = kind
            self.points = points
            var distances: [CGFloat] = [0]
            var total: CGFloat = 0
            for index in points.indices.dropFirst() {
                total += hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
                distances.append(total)
            }
            cumulative = distances
            length = max(total, 0.001)
        }

        func point(at distance: CGFloat) -> CGPoint {
            guard points.count > 1 else { return points.first ?? .zero }
            let traveled = min(max(distance, 0), length)
            var low = 0
            var high = cumulative.count - 1
            while low < high {
                let mid = (low + high) / 2
                if cumulative[mid] < traveled { low = mid + 1 } else { high = mid }
            }
            let index = max(1, low)
            let span = max(0.001, cumulative[index] - cumulative[index - 1])
            let t = min(1, (traveled - cumulative[index - 1]) / span)
            let a = points[index - 1]
            let b = points[index]
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    private(set) var edges: [Edge] = []
    private(set) var links: [[Int]] = []
    private(set) var topEdges: [Int] = []
    private(set) var tabCount = 0

    init(frames: [CGRect]) {
        let tabs = frames
            .filter { $0.width > 16 && $0.height > 12 }
            .sorted { $0.minX < $1.minX }
            .map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height - 1.5) }
        guard let first = tabs.first else { return }
        tabCount = tabs.count
        links = Array(repeating: [], count: (tabs.count + 1) * 2)

        func flare(_ rect: CGRect) -> CGFloat { min(max(FolderTabShape.defaultFlare, 4), rect.width * 0.32) }
        func radius(_ rect: CGRect) -> CGFloat {
            let body = max(0, rect.width - 2 * flare(rect))
            return min(FolderTabShape.defaultCornerRadius, rect.height / 2.4, body / 2)
        }
        func upper(_ seam: Int) -> Int { seam * 2 }
        func lower(_ seam: Int) -> Int { seam * 2 + 1 }

        var uppers = [CGPoint(x: first.minX + flare(first), y: first.minY + radius(first))]
        var lowers = [CGPoint(x: first.minX, y: first.maxY)]
        for rect in tabs {
            uppers.append(CGPoint(x: rect.maxX - flare(rect), y: rect.minY + radius(rect)))
            lowers.append(CGPoint(x: rect.maxX, y: rect.maxY))
        }

        let f0 = flare(first)
        add(Edge(start: upper(0), end: lower(0), kind: .side, points: Self.curve(
            from: uppers[0],
            control1: CGPoint(x: uppers[0].x, y: first.maxY - f0 * 0.42),
            control2: CGPoint(x: first.minX + f0 * 0.12, y: first.maxY),
            to: lowers[0]
        )))

        for (index, rect) in tabs.enumerated() {
            let f = flare(rect)
            let r = radius(rect)
            let left = rect.minX + f
            let right = rect.maxX - f
            var top = [uppers[index]]
            let leftStart = CGPoint(x: left, y: rect.minY + r)
            if leftStart != uppers[index] { top.append(leftStart) }
            top += Self.quad(from: leftStart, control: CGPoint(x: left, y: rect.minY), to: CGPoint(x: left + r, y: rect.minY))
            top.append(CGPoint(x: right - r, y: rect.minY))
            top += Self.quad(from: CGPoint(x: right - r, y: rect.minY), control: CGPoint(x: right, y: rect.minY), to: uppers[index + 1])
            topEdges.append(edges.count)
            add(Edge(start: upper(index), end: upper(index + 1), kind: .top, points: top))
            add(Edge(start: lower(index), end: lower(index + 1), kind: .bottom, points: [lowers[index], lowers[index + 1]]))
            add(Edge(start: upper(index + 1), end: lower(index + 1), kind: .side, points: Self.curve(
                from: uppers[index + 1],
                control1: CGPoint(x: right, y: rect.maxY - f * 0.42),
                control2: CGPoint(x: rect.maxX - f * 0.12, y: rect.maxY),
                to: lowers[index + 1]
            )))
        }
    }

    private mutating func add(_ edge: Edge) {
        links[edge.start].append(edges.count)
        links[edge.end].append(edges.count)
        edges.append(edge)
    }

    private static func curve(from: CGPoint, control1: CGPoint, control2: CGPoint, to: CGPoint) -> [CGPoint] {
        (0...10).map { step in
            let t = CGFloat(step) / 10
            let u = 1 - t
            return CGPoint(
                x: u * u * u * from.x + 3 * u * u * t * control1.x + 3 * u * t * t * control2.x + t * t * t * to.x,
                y: u * u * u * from.y + 3 * u * u * t * control1.y + 3 * u * t * t * control2.y + t * t * t * to.y
            )
        }
    }

    private static func quad(from: CGPoint, control: CGPoint, to: CGPoint) -> [CGPoint] {
        (1...8).map { step in
            let t = CGFloat(step) / 8
            let u = 1 - t
            return CGPoint(
                x: u * u * from.x + 2 * u * t * control.x + t * t * to.x,
                y: u * u * from.y + 2 * u * t * control.y + t * t * to.y
            )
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
        .innerLineShadow()
    }
}

/// Font family and size for one sidebar’s title (or parent folder name) and list.
struct SidebarColumnFontControls: View {
    @ObservedObject var appearance: AppearanceSettings
    let column: SidebarFontColumn
    @AppStorage private var expanded: Bool

    init(appearance: AppearanceSettings, column: SidebarFontColumn) {
        self.appearance = appearance
        self.column = column
        _expanded = AppStorage(wrappedValue: false, "dagodesk.sidebarFonts.expanded.\(column.rawValue)")
    }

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
                        .font(appearance.sidebarListFont(column, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse fonts" : "Expand fonts")

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    fontGroup(
                        title: column.titleLabel,
                        familyLabel: "\(column.titleLabel) family",
                        sizeLabel: "\(column.titleLabel) size",
                        family: titleFontName,
                        size: titleFontSize,
                        sizes: appearance.sidebarSizeChoices(column.titleSizes, current: appearance.sidebarFonts(column).titleSize)
                    )
                    fontGroup(
                        title: column.listLabel,
                        familyLabel: "\(column.listLabel) family",
                        sizeLabel: "\(column.listLabel) size",
                        family: listFontName,
                        size: listFontSize,
                        sizes: appearance.sidebarSizeChoices(column.listSizes, current: appearance.sidebarFonts(column).listSize)
                    )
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
        .innerLineShadow()
    }

    private var titleFontName: Binding<String> {
        Binding(
            get: { appearance.sidebarFonts(column).titleName },
            set: { appearance.setSidebarFonts(column, titleName: $0) }
        )
    }

    private var titleFontSize: Binding<Double> {
        Binding(
            get: { appearance.sidebarFonts(column).titleSize },
            set: { appearance.setSidebarFonts(column, titleSize: $0) }
        )
    }

    private var listFontName: Binding<String> {
        Binding(
            get: { appearance.sidebarFonts(column).listName },
            set: { appearance.setSidebarFonts(column, listName: $0) }
        )
    }

    private var listFontSize: Binding<Double> {
        Binding(
            get: { appearance.sidebarFonts(column).listSize },
            set: { appearance.setSidebarFonts(column, listSize: $0) }
        )
    }

    private func fontGroup(
        title: String,
        familyLabel: String,
        sizeLabel: String,
        family: Binding<String>,
        size: Binding<Double>,
        sizes: [Double]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(appearance.fontControlHeaderFont)
                .foregroundStyle(.secondary)
            Picker(familyLabel, selection: family) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            Picker(sizeLabel, selection: size) {
                ForEach(sizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }
}

/// Font family and size for the Files column parent folder name and folder list.
struct FilesColumnFontControls: View {
    @ObservedObject var appearance: AppearanceSettings
    let page: OfficeFilesPage
    @AppStorage("dagodesk.files.fontControlsExpanded") private var expanded = false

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
            .help(expanded ? "Collapse Files fonts" : "Expand Files fonts")

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    fontGroup(
                        title: "Parent folder name",
                        familyLabel: "Parent folder name family",
                        sizeLabel: "Parent folder name size",
                        family: parentFolderFontName,
                        size: parentFolderFontSize
                    )
                    fontGroup(
                        title: "Folder list",
                        familyLabel: "Folder list family",
                        sizeLabel: "Folder list size",
                        family: listFontName,
                        size: listFontSize
                    )
                    if page == .photo {
                        photoMenuFontGroup
                    }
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
        .innerLineShadow()
    }

    private var parentFolderFontName: Binding<String> {
        Binding(
            get: { appearance.filesFonts(page).parentName },
            set: { appearance.setFilesFonts(page, parentName: $0) }
        )
    }

    private var parentFolderFontSize: Binding<Double> {
        Binding(
            get: { appearance.filesFonts(page).parentSize },
            set: { appearance.setFilesFonts(page, parentSize: $0) }
        )
    }

    private var listFontName: Binding<String> {
        Binding(
            get: { appearance.filesFonts(page).listName },
            set: { appearance.setFilesFonts(page, listName: $0) }
        )
    }

    private var listFontSize: Binding<Double> {
        Binding(
            get: { appearance.filesFonts(page).listSize },
            set: { appearance.setFilesFonts(page, listSize: $0) }
        )
    }

    private func fontGroup(
        title: String,
        familyLabel: String,
        sizeLabel: String,
        family: Binding<String>,
        size: Binding<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(appearance.fontControlHeaderFont)
                .foregroundStyle(.secondary)
            Picker(familyLabel, selection: family) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            Picker(sizeLabel, selection: size) {
                ForEach(AppearanceSettings.rightSidebarSizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var photoMenuFontGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Menu")
                .font(appearance.fontControlHeaderFont)
                .foregroundStyle(.secondary)
            Picker("Photo menu family", selection: $appearance.photoMenuFontName) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            Picker("Photo menu size", selection: $appearance.photoMenuFontSize) {
                ForEach(AppearanceSettings.photoMenuSizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }
}

/// Font family and size for one side column's bar name, chosen from that column’s menu.
struct RightSidebarFontMenu: View {
    @ObservedObject var appearance: AppearanceSettings
    let column: SidebarBarColumn

    var body: some View {
        Menu("Font") {
            Menu("Family") {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Toggle(name, isOn: familyBinding(name))
                }
            }
            Menu("Size") {
                ForEach(AppearanceSettings.rightSidebarSizes, id: \.self) { value in
                    Toggle("\(Int(value)) pt", isOn: sizeBinding(value))
                }
            }
        }
    }

    private func familyBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { appearance.sidebarBarFontName(column) == name },
            set: { on in
                if on { appearance.setSidebarBarFont(column, name: name) }
            }
        )
    }

    private func sizeBinding(_ value: Double) -> Binding<Bool> {
        Binding(
            get: { appearance.sidebarBarFontSize(column) == value },
            set: { on in
                if on { appearance.setSidebarBarFont(column, size: value) }
            }
        )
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
