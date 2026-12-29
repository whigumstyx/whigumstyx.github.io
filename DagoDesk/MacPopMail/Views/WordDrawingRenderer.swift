import AppKit

/// Draws Word objects. Expects the current NSGraphicsContext to be flipped.
enum WordDrawingRenderer {
    static func draw(_ drawing: WordDrawing, in rect: CGRect, hidesText: Bool = false) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let stroke = drawing.stroke.nsColor
        let fill = drawing.fill.nsColor

        switch drawing.kind {
        case .line, .arrow:
            guard drawing.points.count >= 2 else { return }
            let start = point(drawing.points[0], in: rect)
            let end = point(drawing.points[1], in: rect)
            let path = NSBezierPath()
            path.lineWidth = max(0.5, drawing.lineWidth)
            path.lineCapStyle = .round
            path.move(to: start)
            path.line(to: end)
            stroke.setStroke()
            path.stroke()
            if drawing.kind == .arrow {
                let angle = atan2(end.y - start.y, end.x - start.x)
                let size = max(9, drawing.lineWidth * 4)
                let head = NSBezierPath()
                head.move(to: end)
                head.line(to: CGPoint(x: end.x - size * cos(angle - 0.45), y: end.y - size * sin(angle - 0.45)))
                head.line(to: CGPoint(x: end.x - size * cos(angle + 0.45), y: end.y - size * sin(angle + 0.45)))
                head.close()
                stroke.setFill()
                head.fill()
            }
        case .freehand:
            guard drawing.points.count > 1 else { return }
            let path = NSBezierPath()
            path.lineWidth = max(0.5, drawing.lineWidth)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: point(drawing.points[0], in: rect))
            for p in drawing.points.dropFirst() { path.line(to: point(p, in: rect)) }
            stroke.setStroke()
            path.stroke()
        case .chart:
            drawChart(drawing, in: rect)
        default:
            let inset = rect.insetBy(dx: drawing.lineWidth / 2, dy: drawing.lineWidth / 2)
            let path = shape(drawing.kind, in: inset)
            if drawing.fill.alpha > 0 {
                fill.setFill()
                path.fill()
            }
            if drawing.stroke.alpha > 0, drawing.lineWidth > 0 {
                path.lineWidth = drawing.lineWidth
                path.lineJoinStyle = .round
                stroke.setStroke()
                path.stroke()
            }
            if !hidesText, !drawing.text.isEmpty {
                drawLabel(drawing.text, size: drawing.textSize, in: textFrame(drawing, in: rect), centered: drawing.kind != .textBox)
            }
        }
    }

    static func textFrame(_ drawing: WordDrawing, in rect: CGRect) -> CGRect {
        if drawing.kind == .textBox || drawing.kind == .rectangle || drawing.kind == .roundedRectangle {
            return rect.insetBy(dx: 6, dy: 5)
        }
        return rect.insetBy(dx: rect.width * 0.18, dy: rect.height * 0.18)
    }

    private static func point(_ unit: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + unit.x * rect.width, y: rect.minY + unit.y * rect.height)
    }

    private static func drawLabel(_ text: String, size: CGFloat, in frame: CGRect, centered: Bool) {
        guard frame.width > 2, frame.height > 2 else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .left
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size),
            .foregroundColor: NSColor.black,
            .paragraphStyle: style
        ])
        var target = frame
        if centered {
            let used = string.boundingRect(with: CGSize(width: frame.width, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading])
            target.origin.y = frame.midY - used.height / 2
            target.size.height = used.height + 2
        }
        string.draw(with: target, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    static func shape(_ kind: WordDrawingKind, in r: CGRect) -> NSBezierPath {
        switch kind {
        case .roundedRectangle:
            let radius = min(r.width, r.height) * 0.18
            return NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        case .ellipse:
            return NSBezierPath(ovalIn: r)
        case .triangle:
            return polygon([(0.5, 0), (1, 1), (0, 1)], in: r)
        case .rightTriangle:
            return polygon([(0, 0), (1, 1), (0, 1)], in: r)
        case .diamond:
            return polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)], in: r)
        case .pentagon:
            return regular(5, in: r)
        case .hexagon:
            return regular(6, in: r, rotation: 0)
        case .octagon:
            return regular(8, in: r, rotation: .pi / 8)
        case .star:
            var points: [CGPoint] = []
            for i in 0..<10 {
                let angle = -CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                let radius: CGFloat = i % 2 == 0 ? 1 : 0.42
                points.append(CGPoint(x: r.midX + cos(angle) * r.width / 2 * radius,
                                      y: r.midY + sin(angle) * r.height / 2 * radius))
            }
            return closed(points)
        case .rightArrow:
            return polygon([(0, 0.3), (0.6, 0.3), (0.6, 0), (1, 0.5), (0.6, 1), (0.6, 0.7), (0, 0.7)], in: r)
        case .parallelogram:
            return polygon([(0.22, 0), (1, 0), (0.78, 1), (0, 1)], in: r)
        default:
            return NSBezierPath(rect: r)
        }
    }

    private static func polygon(_ units: [(CGFloat, CGFloat)], in r: CGRect) -> NSBezierPath {
        closed(units.map { CGPoint(x: r.minX + $0.0 * r.width, y: r.minY + $0.1 * r.height) })
    }

    private static func regular(_ sides: Int, in r: CGRect, rotation: CGFloat = -.pi / 2) -> NSBezierPath {
        closed((0..<sides).map { i in
            let angle = rotation + CGFloat(i) * 2 * .pi / CGFloat(sides)
            return CGPoint(x: r.midX + cos(angle) * r.width / 2, y: r.midY + sin(angle) * r.height / 2)
        })
    }

    private static func closed(_ points: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for p in points.dropFirst() { path.line(to: p) }
        path.close()
        return path
    }

    static let seriesColors: [NSColor] = [
        NSColor(srgbRed: 0.0, green: 0.27, blue: 0.53, alpha: 1),
        NSColor(srgbRed: 1.0, green: 0.26, blue: 0.05, alpha: 1),
        NSColor(srgbRed: 1.0, green: 0.83, blue: 0.13, alpha: 1),
        NSColor(srgbRed: 0.34, green: 0.62, blue: 0.81, alpha: 1),
        NSColor(srgbRed: 0.49, green: 0.0, blue: 0.13, alpha: 1),
        NSColor(srgbRed: 0.51, green: 0.79, blue: 1.0, alpha: 1),
        NSColor(srgbRed: 0.19, green: 0.27, blue: 0.45, alpha: 1),
        NSColor(srgbRed: 1.0, green: 0.97, blue: 0.51, alpha: 1)
    ]

    private static func label(_ text: String, at rect: CGRect, size: CGFloat = 9, bold: Bool = false, align: NSTextAlignment = .center) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: style])
            .draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e12 ? String(Int(value)) : String(format: "%.2f", value)
    }

    private static func drawChart(_ drawing: WordDrawing, in rect: CGRect) {
        let data = drawing.chart ?? WordChartData()
        let background = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        if drawing.fill.alpha > 0 {
            drawing.fill.nsColor.setFill()
            background.fill()
        }
        if drawing.stroke.alpha > 0, drawing.lineWidth > 0 {
            background.lineWidth = drawing.lineWidth
            drawing.stroke.nsColor.setStroke()
            background.stroke()
        }
        var area = rect.insetBy(dx: 10, dy: 8)
        guard area.width > 20, area.height > 20 else { return }
        if !data.title.isEmpty {
            label(data.title, at: CGRect(x: area.minX, y: area.minY, width: area.width, height: 16), size: 12, bold: true)
            area.origin.y += 22
            area.size.height -= 22
        }
        let rows = data.rows
        guard !rows.isEmpty, area.height > 20 else { return }
        let color = seriesColors[0]

        if data.type == .pie {
            let total = rows.reduce(0) { $0 + max(0, $1.value) }
            let legendWidth = min(110, area.width * 0.38)
            let pieBox = CGRect(x: area.minX, y: area.minY, width: area.width - legendWidth - 6, height: area.height)
            let radius = max(4, min(pieBox.width, pieBox.height) / 2)
            let center = CGPoint(x: pieBox.midX, y: pieBox.midY)
            var angle: CGFloat = -90
            for (index, row) in rows.enumerated() {
                let tint = seriesColors[index % seriesColors.count]
                if total > 0, row.value > 0 {
                    let sweep = CGFloat(row.value / total) * 360
                    let slice = NSBezierPath()
                    slice.move(to: center)
                    slice.appendArc(withCenter: center, radius: radius, startAngle: angle, endAngle: angle + sweep, clockwise: false)
                    slice.close()
                    tint.setFill()
                    slice.fill()
                    NSColor.white.setStroke()
                    slice.lineWidth = 1
                    slice.stroke()
                    angle += sweep
                }
                let y = area.minY + CGFloat(index) * 14
                if y + 12 <= area.maxY {
                    let x = area.maxX - legendWidth
                    tint.setFill()
                    NSBezierPath(rect: CGRect(x: x, y: y + 2, width: 9, height: 9)).fill()
                    label(row.label, at: CGRect(x: x + 13, y: y, width: legendWidth - 13, height: 12), align: .left)
                }
            }
            return
        }

        let maxValue = max(rows.map(\.value).max() ?? 0, 0)
        let minValue = min(rows.map(\.value).min() ?? 0, 0)
        let span = max(maxValue - minValue, 1e-9)
        let leftGutter: CGFloat = data.type == .bar ? min(70, area.width * 0.3) : 34
        let plot = CGRect(x: area.minX + leftGutter, y: area.minY + 4,
                          width: max(10, area.width - leftGutter - 6), height: max(10, area.height - 22))

        let grid = NSColor(white: 0.82, alpha: 1)
        for step in 0...4 {
            let fraction = CGFloat(step) / 4
            let value = minValue + span * Double(fraction)
            let path = NSBezierPath()
            path.lineWidth = 0.5
            if data.type == .bar {
                let x = plot.minX + plot.width * fraction
                path.move(to: CGPoint(x: x, y: plot.minY))
                path.line(to: CGPoint(x: x, y: plot.maxY))
                label(number(value), at: CGRect(x: x - 16, y: plot.maxY + 3, width: 32, height: 11), size: 8)
            } else {
                let y = plot.maxY - plot.height * fraction
                path.move(to: CGPoint(x: plot.minX, y: y))
                path.line(to: CGPoint(x: plot.maxX, y: y))
                label(number(value), at: CGRect(x: area.minX, y: y - 5, width: leftGutter - 4, height: 11), size: 8, align: .right)
            }
            grid.setStroke()
            path.stroke()
        }

        func fractionOf(_ value: Double) -> CGFloat { CGFloat((value - minValue) / span) }
        let count = CGFloat(rows.count)

        switch data.type {
        case .bar:
            let slot = plot.height / count
            let zero = plot.minX + plot.width * fractionOf(0)
            for (index, row) in rows.enumerated() {
                let y = plot.minY + slot * CGFloat(index)
                let end = plot.minX + plot.width * fractionOf(row.value)
                color.setFill()
                NSBezierPath(rect: CGRect(x: min(zero, end), y: y + slot * 0.15, width: abs(end - zero), height: slot * 0.7)).fill()
                label(row.label, at: CGRect(x: area.minX, y: y + slot / 2 - 6, width: leftGutter - 4, height: 12), size: 8, align: .right)
            }
        case .column:
            let slot = plot.width / count
            let zero = plot.maxY - plot.height * fractionOf(0)
            for (index, row) in rows.enumerated() {
                let x = plot.minX + slot * CGFloat(index)
                let end = plot.maxY - plot.height * fractionOf(row.value)
                color.setFill()
                NSBezierPath(rect: CGRect(x: x + slot * 0.15, y: min(zero, end), width: slot * 0.7, height: abs(end - zero))).fill()
                label(row.label, at: CGRect(x: x, y: plot.maxY + 3, width: slot, height: 12), size: 8)
            }
        default:
            let slot = plot.width / count
            let points = rows.enumerated().map { index, row in
                CGPoint(x: plot.minX + slot * (CGFloat(index) + 0.5), y: plot.maxY - plot.height * fractionOf(row.value))
            }
            for (index, row) in rows.enumerated() {
                label(row.label, at: CGRect(x: plot.minX + slot * CGFloat(index), y: plot.maxY + 3, width: slot, height: 12), size: 8)
            }
            let zero = plot.maxY - plot.height * fractionOf(0)
            if data.type == .area, let first = points.first, let last = points.last {
                let shape = closed([CGPoint(x: first.x, y: zero)] + points + [CGPoint(x: last.x, y: zero)])
                color.withAlphaComponent(0.7).setFill()
                shape.fill()
            }
            let line = NSBezierPath()
            line.lineWidth = 2
            line.move(to: points[0])
            for p in points.dropFirst() { line.line(to: p) }
            color.setStroke()
            line.stroke()
            color.setFill()
            for p in points {
                NSBezierPath(ovalIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
            }
        }

        let axes = NSBezierPath()
        axes.lineWidth = 0.8
        axes.move(to: CGPoint(x: plot.minX, y: plot.minY))
        axes.line(to: CGPoint(x: plot.minX, y: plot.maxY))
        axes.line(to: CGPoint(x: plot.maxX, y: plot.maxY))
        NSColor.darkGray.setStroke()
        axes.stroke()
    }

    /// Whether a point in document space lands on the object.
    static func contains(_ drawing: WordDrawing, _ p: CGPoint) -> Bool {
        if drawing.kind.isLine, drawing.points.count >= 2 {
            return distance(p, drawing.absolute(drawing.points[0]), drawing.absolute(drawing.points[1])) <= max(6, drawing.lineWidth)
        }
        if drawing.kind == .freehand {
            let pts = drawing.points.map { drawing.absolute($0) }
            guard pts.count > 1 else { return false }
            for i in 1..<pts.count where distance(p, pts[i - 1], pts[i]) <= max(6, drawing.lineWidth) { return true }
            return false
        }
        return drawing.hitFrame.contains(p)
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        guard length > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
