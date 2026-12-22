import SwiftUI

/// Seven-segment clock readout used by the Audio and Video transport bars.
struct EditorDigitalTimeText: View {
    let text: String
    var color: Color = .primary
    /// Digit height. Body text is about 13pt, so 26 is 2×.
    var digitHeight: CGFloat = 26

    var body: some View {
        HStack(alignment: .center, spacing: max(2, digitHeight * 0.08)) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                EditorDigitalGlyph(character: character, height: digitHeight, color: color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct EditorDigitalGlyph: View {
    let character: Character
    let height: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .frame(width: glyphWidth, height: height)
    }

    private var glyphWidth: CGFloat {
        switch character {
        case ":", ".", "/":
            return height * 0.28
        default:
            return height * 0.62
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        switch character {
        case ":":
            drawColon(in: &context, size: size)
        case ".":
            drawDot(in: &context, size: size, y: size.height - size.height * 0.12)
        case "/":
            drawSlash(in: &context, size: size)
        default:
            drawDigit(in: &context, size: size)
        }
    }

    private func drawDigit(in context: inout GraphicsContext, size: CGSize) {
        let mask = Self.digitMask[character] ?? 0
        let thickness = max(2.2, size.height * 0.12)
        let inset = thickness * 0.28
        let midY = (size.height - thickness) / 2
        let top = inset
        let bottom = size.height - thickness - inset
        let left = inset
        let right = size.width - thickness - inset
        let verticalHeight = max(2, midY - top - thickness * 0.55)
        let horizontalWidth = max(2, size.width - inset * 2 - thickness * 1.15)
        let horizontalX = inset + thickness * 0.55

        fillSegment(
            in: &context,
            rect: CGRect(x: horizontalX, y: top, width: horizontalWidth, height: thickness),
            lit: mask & 0b0000001 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: right, y: top + thickness * 0.7, width: thickness, height: verticalHeight),
            lit: mask & 0b0000010 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: right, y: midY + thickness * 0.55, width: thickness, height: verticalHeight),
            lit: mask & 0b0000100 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: horizontalX, y: bottom, width: horizontalWidth, height: thickness),
            lit: mask & 0b0001000 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: left, y: midY + thickness * 0.55, width: thickness, height: verticalHeight),
            lit: mask & 0b0010000 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: left, y: top + thickness * 0.7, width: thickness, height: verticalHeight),
            lit: mask & 0b0100000 != 0
        )
        fillSegment(
            in: &context,
            rect: CGRect(x: horizontalX, y: midY, width: horizontalWidth, height: thickness),
            lit: mask & 0b1000000 != 0
        )
    }

    private func fillSegment(in context: inout GraphicsContext, rect: CGRect, lit: Bool) {
        let path = Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2)
        context.fill(path, with: .color(lit ? color : color.opacity(0.14)))
    }

    private func drawColon(in context: inout GraphicsContext, size: CGSize) {
        let diameter = max(2.4, size.height * 0.12)
        drawDot(in: &context, size: size, y: size.height * 0.32, diameter: diameter)
        drawDot(in: &context, size: size, y: size.height * 0.68, diameter: diameter)
    }

    private func drawDot(
        in context: inout GraphicsContext,
        size: CGSize,
        y: CGFloat,
        diameter: CGFloat? = nil
    ) {
        let d = diameter ?? max(2.4, size.height * 0.12)
        let rect = CGRect(x: (size.width - d) / 2, y: y - d / 2, width: d, height: d)
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }

    private func drawSlash(in context: inout GraphicsContext, size: CGSize) {
        var path = Path()
        path.move(to: CGPoint(x: size.width * 0.72, y: size.height * 0.12))
        path.addLine(to: CGPoint(x: size.width * 0.28, y: size.height * 0.88))
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: max(1.6, size.height * 0.08), lineCap: .round)
        )
    }

    /// Bits: a b c d e f g
    private static let digitMask: [Character: UInt8] = [
        "0": 0b0111111,
        "1": 0b0000110,
        "2": 0b1011011,
        "3": 0b1001111,
        "4": 0b1100110,
        "5": 0b1101101,
        "6": 0b1111101,
        "7": 0b0000111,
        "8": 0b1111111,
        "9": 0b1101111,
    ]
}
