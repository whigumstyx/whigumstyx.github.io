import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

// MARK: - Basic values

struct PhotoColor: Equatable, Hashable, Codable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8 = 255

    static let black = PhotoColor(r: 0, g: 0, b: 0)
    static let white = PhotoColor(r: 255, g: 255, b: 255)

    init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        r = PhotoMath.byte(red * 255)
        g = PhotoMath.byte(green * 255)
        b = PhotoMath.byte(blue * 255)
        a = PhotoMath.byte(alpha * 255)
    }

    init(hex: UInt32) {
        r = UInt8((hex >> 16) & 0xFF)
        g = UInt8((hex >> 8) & 0xFF)
        b = UInt8(hex & 0xFF)
        a = 255
    }

    init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(hex: value)
    }

    var hexString: String { String(format: "%02X%02X%02X", Int(r), Int(g), Int(b)) }

    var premultiplied: (Int, Int, Int, Int) {
        let alpha = Int(a)
        return (PhotoMath.mul(Int(r), alpha), PhotoMath.mul(Int(g), alpha), PhotoMath.mul(Int(b), alpha), alpha)
    }
}

enum PhotoMath {
    /// Runs `body` for bands of rows on every core.
    static func rows(_ range: Range<Int>, _ body: (Range<Int>) -> Void) {
        let count = range.count
        guard count > 64 else { if count > 0 { body(range) }; return }
        let bands = min(16, max(2, ProcessInfo.processInfo.activeProcessorCount * 2))
        let size = (count + bands - 1) / bands
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            let start = range.lowerBound + band * size
            let end = min(range.upperBound, start + size)
            if start < end { body(start..<end) }
        }
    }

    @inline(__always) static func mul(_ value: Int, _ factor: Int) -> Int {
        let t = value * factor + 128
        return (t + (t >> 8)) >> 8
    }

    @inline(__always) static func byte(_ value: Double) -> UInt8 {
        if value.isNaN || value <= 0 { return 0 }
        if value >= 255 { return 255 }
        return UInt8(value + 0.5)
    }

    @inline(__always) static func clampByte(_ value: Int) -> Int {
        value < 0 ? 0 : (value > 255 ? 255 : value)
    }

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}

struct PhotoPoint: Equatable {
    var x: Double
    var y: Double

    init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    var pixelX: Int { Int(floor(PhotoMath.clamp(x, -1e6, 1e6))) }
    var pixelY: Int { Int(floor(PhotoMath.clamp(y, -1e6, 1e6))) }

    func distance(to other: PhotoPoint) -> Double {
        let dx = other.x - x
        let dy = other.y - y
        return (dx * dx + dy * dy).squareRoot()
    }
}

struct PhotoRect: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    static let zero = PhotoRect(x: 0, y: 0, width: 0, height: 0)

    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var isEmpty: Bool { width <= 0 || height <= 0 }

    func contains(_ px: Int, _ py: Int) -> Bool {
        px >= x && py >= y && px < maxX && py < maxY
    }

    func intersection(_ other: PhotoRect) -> PhotoRect {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(maxX, other.maxX)
        let bottom = min(maxY, other.maxY)
        guard right > left, bottom > top else { return .zero }
        return PhotoRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    func union(_ other: PhotoRect) -> PhotoRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let left = min(x, other.x)
        let top = min(y, other.y)
        return PhotoRect(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }

    func offset(_ dx: Int, _ dy: Int) -> PhotoRect {
        PhotoRect(x: x + dx, y: y + dy, width: width, height: height)
    }

    func inset(_ amount: Int) -> PhotoRect {
        PhotoRect(x: x + amount, y: y + amount, width: width - amount * 2, height: height - amount * 2)
    }

    static func spanning(_ a: PhotoPoint, _ b: PhotoPoint) -> PhotoRect {
        let left = Int(min(a.x, b.x).rounded())
        let top = Int(min(a.y, b.y).rounded())
        let right = Int(max(a.x, b.x).rounded())
        let bottom = Int(max(a.y, b.y).rounded())
        return PhotoRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

enum PhotoBlendMode: String, CaseIterable, Identifiable, Codable {
    case normal = "Normal"
    case multiply = "Multiply"
    case screen = "Screen"
    case overlay = "Overlay"
    case softLight = "Soft Light"
    case hardLight = "Hard Light"
    case darken = "Darken Only"
    case lighten = "Lighten Only"
    case difference = "Difference"
    case addition = "Addition"

    var id: String { rawValue }

    @inline(__always) fileprivate func mix(_ d: Int, _ s: Int) -> Int {
        switch self {
        case .normal: return s
        case .multiply: return PhotoMath.mul(d, s)
        case .screen: return 255 - PhotoMath.mul(255 - d, 255 - s)
        case .overlay: return d < 128 ? 2 * d * s / 255 : 255 - 2 * (255 - d) * (255 - s) / 255
        case .hardLight: return s < 128 ? 2 * d * s / 255 : 255 - 2 * (255 - d) * (255 - s) / 255
        case .softLight:
            let screen = 255 - PhotoMath.mul(255 - d, 255 - s)
            return ((255 - d) * PhotoMath.mul(d, s) + d * screen) / 255
        case .darken: return min(d, s)
        case .lighten: return max(d, s)
        case .difference: return abs(d - s)
        case .addition: return min(255, d + s)
        }
    }
}

// MARK: - Raster

/// Premultiplied RGBA pixels, top row first.
struct PhotoRaster {
    static let maxSide = 8192

    let width: Int
    let height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = max(1, width)
        self.height = max(1, height)
        pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
    }

    init(width: Int, height: Int, fill: PhotoColor) {
        self.init(width: width, height: height)
        let bounds = self.bounds
        replace(bounds, with: fill)
    }

    var bounds: PhotoRect { PhotoRect(x: 0, y: 0, width: width, height: height) }
    var byteCount: Int { pixels.count }

    static func isValidSize(_ width: Int, _ height: Int) -> Bool {
        width >= 1 && height >= 1 && width <= maxSide && height <= maxSide && width * height <= 40_000_000
    }

    func sharesStorage(with other: PhotoRaster) -> Bool {
        guard width == other.width, height == other.height else { return false }
        return pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        }
    }

    /// Straight (not premultiplied) color of one pixel.
    func color(x: Int, y: Int) -> PhotoColor? {
        guard bounds.contains(x, y) else { return nil }
        let i = (y * width + x) * 4
        let a = Int(pixels[i + 3])
        guard a > 0 else { return PhotoColor(r: 0, g: 0, b: 0, a: 0) }
        if a == 255 { return PhotoColor(r: pixels[i], g: pixels[i + 1], b: pixels[i + 2], a: 255) }
        return PhotoColor(
            r: UInt8(min(255, (Int(pixels[i]) * 255 + a / 2) / a)),
            g: UInt8(min(255, (Int(pixels[i + 1]) * 255 + a / 2) / a)),
            b: UInt8(min(255, (Int(pixels[i + 2]) * 255 + a / 2) / a)),
            a: UInt8(a)
        )
    }

    mutating func clear(_ area: PhotoRect) {
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        let w = width
        pixels.withUnsafeMutableBufferPointer { p in
            for y in rect.y..<rect.maxY {
                let start = (y * w + rect.x) * 4
                (p.baseAddress! + start).update(repeating: 0, count: rect.width * 4)
            }
        }
    }

    mutating func replace(_ area: PhotoRect, with color: PhotoColor) {
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        let (r, g, b, a) = color.premultiplied
        let w = width
        pixels.withUnsafeMutableBufferPointer { p in
            for y in rect.y..<rect.maxY {
                var i = (y * w + rect.x) * 4
                for _ in 0..<rect.width {
                    p[i] = UInt8(r)
                    p[i + 1] = UInt8(g)
                    p[i + 2] = UInt8(b)
                    p[i + 3] = UInt8(a)
                    i += 4
                }
            }
        }
    }

    /// Draws `source` over this raster with its top left at (x, y).
    mutating func draw(
        _ source: PhotoRaster,
        x: Int,
        y: Int,
        opacity: Int = 255,
        mode: PhotoBlendMode = .normal,
        clip: PhotoRect? = nil
    ) {
        var area = PhotoRect(x: x, y: y, width: source.width, height: source.height).intersection(bounds)
        if let clip { area = area.intersection(clip) }
        guard !area.isEmpty, opacity > 0 else { return }
        let w = width
        let sw = source.width
        let rect = area
        pixels.withUnsafeMutableBufferPointer { dst in
            source.pixels.withUnsafeBufferPointer { src in
                PhotoRaster.composite(dst.baseAddress!, w, src.baseAddress!, sw, rect, x, y, opacity, mode)
            }
        }
    }

    private static func composite(
        _ dst: UnsafeMutablePointer<UInt8>, _ dw: Int,
        _ src: UnsafePointer<UInt8>, _ sw: Int,
        _ rect: PhotoRect, _ ox: Int, _ oy: Int,
        _ opacity: Int, _ mode: PhotoBlendMode
    ) {
        PhotoMath.rows(rect.y..<rect.maxY) { band in
        for y in band {
            var d = (y * dw + rect.x) * 4
            var s = ((y - oy) * sw + (rect.x - ox)) * 4
            for _ in 0..<rect.width {
                defer { d += 4; s += 4 }
                var sa = Int(src[s + 3])
                if sa == 0 { continue }
                var sr = Int(src[s]), sg = Int(src[s + 1]), sb = Int(src[s + 2])
                if opacity < 255 {
                    sr = PhotoMath.mul(sr, opacity)
                    sg = PhotoMath.mul(sg, opacity)
                    sb = PhotoMath.mul(sb, opacity)
                    sa = PhotoMath.mul(sa, opacity)
                }
                let da = Int(dst[d + 3])
                if sa == 255 && (mode == .normal || da == 0) {
                    dst[d] = UInt8(sr); dst[d + 1] = UInt8(sg); dst[d + 2] = UInt8(sb); dst[d + 3] = 255
                    continue
                }
                if mode != .normal && da > 0 && sa > 0 {
                    let mixedR = blended(mode, sr, sa, Int(dst[d]), da)
                    let mixedG = blended(mode, sg, sa, Int(dst[d + 1]), da)
                    let mixedB = blended(mode, sb, sa, Int(dst[d + 2]), da)
                    sr = mixedR; sg = mixedG; sb = mixedB
                }
                let inv = 255 - sa
                dst[d] = UInt8(min(255, sr + PhotoMath.mul(Int(dst[d]), inv)))
                dst[d + 1] = UInt8(min(255, sg + PhotoMath.mul(Int(dst[d + 1]), inv)))
                dst[d + 2] = UInt8(min(255, sb + PhotoMath.mul(Int(dst[d + 2]), inv)))
                dst[d + 3] = UInt8(min(255, sa + PhotoMath.mul(da, inv)))
            }
        }
        }
    }

    @inline(__always) private static func blended(_ mode: PhotoBlendMode, _ s: Int, _ sa: Int, _ d: Int, _ da: Int) -> Int {
        let su = sa == 255 ? s : min(255, s * 255 / sa)
        let du = da == 255 ? d : min(255, d * 255 / da)
        let m = PhotoMath.clampByte(mode.mix(du, su))
        let result = (su * (255 - da) + m * da) / 255
        return PhotoMath.mul(result, sa)
    }

    func cropped(_ area: PhotoRect) -> PhotoRaster {
        var out = PhotoRaster(width: area.width, height: area.height)
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return out }
        let w = width
        let ow = out.width
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                for y in rect.y..<rect.maxY {
                    let s = (y * w + rect.x) * 4
                    let d = ((y - area.y) * ow + (rect.x - area.x)) * 4
                    (dst.baseAddress! + d).update(from: src.baseAddress! + s, count: rect.width * 4)
                }
            }
        }
        return out
    }

    func flipped(horizontal: Bool) -> PhotoRaster {
        var out = PhotoRaster(width: width, height: height)
        let w = width, h = height
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                PhotoRaster.remap(src.baseAddress!, dst.baseAddress!, w, h, w) { x, y in
                    horizontal ? (w - 1 - x, y) : (x, h - 1 - y)
                }
            }
        }
        return out
    }

    /// Quarter turns clockwise.
    func turned(_ quarters: Int) -> PhotoRaster {
        let q = ((quarters % 4) + 4) % 4
        if q == 0 { return self }
        let w = width, h = height
        let ow = q == 2 ? w : h
        let oh = q == 2 ? h : w
        var out = PhotoRaster(width: ow, height: oh)
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                PhotoRaster.remap(src.baseAddress!, dst.baseAddress!, w, h, ow) { x, y in
                    switch q {
                    case 1: return (h - 1 - y, x)
                    case 2: return (w - 1 - x, h - 1 - y)
                    default: return (y, w - 1 - x)
                    }
                }
            }
        }
        return out
    }

    private static func remap(
        _ src: UnsafePointer<UInt8>, _ dst: UnsafeMutablePointer<UInt8>,
        _ w: Int, _ h: Int, _ ow: Int, _ map: (Int, Int) -> (Int, Int)
    ) {
        PhotoMath.rows(0..<h) { band in
        for y in band {
            for x in 0..<w {
                let (nx, ny) = map(x, y)
                (dst + (ny * ow + nx) * 4).update(from: src + (y * w + x) * 4, count: 4)
            }
        }
        }
    }

    func scaled(width newWidth: Int, height newHeight: Int) -> PhotoRaster {
        let nw = max(1, newWidth), nh = max(1, newHeight)
        if nw == width && nh == height { return self }
        #if canImport(Accelerate)
        var fast = PhotoRaster(width: nw, height: nh)
        if PhotoVImage.scale(self, into: &fast) { return fast }
        #endif
        var source = self
        // Halve repeatedly before a large reduction so detail is averaged instead of dropped.
        while source.width >= nw * 2 && source.height >= nh * 2 {
            source = source.halved()
        }
        var out = PhotoRaster(width: nw, height: nh)
        let sw = source.width, sh = source.height
        let fx = Double(sw) / Double(nw), fy = Double(sh) / Double(nh)
        source.pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                PhotoRaster.resample(src.baseAddress!, sw, sh, dst.baseAddress!, nw, nh) { x, y in
                    ((Double(x) + 0.5) * fx - 0.5, (Double(y) + 0.5) * fy - 0.5)
                }
            }
        }
        return out
    }

    private func halved() -> PhotoRaster {
        let nw = max(1, width / 2), nh = max(1, height / 2)
        var out = PhotoRaster(width: nw, height: nh)
        let w = width
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                PhotoRaster.halve(src.baseAddress!, w, dst.baseAddress!, nw, nh)
            }
        }
        return out
    }

    private static func halve(_ src: UnsafePointer<UInt8>, _ w: Int, _ dst: UnsafeMutablePointer<UInt8>, _ nw: Int, _ nh: Int) {
        for y in 0..<nh {
            for x in 0..<nw {
                let a = (y * 2 * w + x * 2) * 4
                let b = a + w * 4
                let d = (y * nw + x) * 4
                for c in 0..<4 {
                    let sum = Int(src[a + c]) + Int(src[a + 4 + c]) + Int(src[b + c]) + Int(src[b + 4 + c])
                    dst[d + c] = UInt8((sum + 2) >> 2)
                }
            }
        }
    }

    /// Rotates clockwise around the center into a larger raster that holds every corner.
    func rotated(degrees: Double) -> PhotoRaster {
        let radians = degrees * .pi / 180
        let c = cos(radians), s = sin(radians)
        let w = width, h = height
        let nw = Int((abs(Double(w) * c) + abs(Double(h) * s)).rounded(.up))
        let nh = Int((abs(Double(w) * s) + abs(Double(h) * c)).rounded(.up))
        var out = PhotoRaster(width: max(1, nw), height: max(1, nh))
        let ow = out.width, oh = out.height
        let scx = Double(w) / 2, scy = Double(h) / 2
        let dcx = Double(ow) / 2, dcy = Double(oh) / 2
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                PhotoRaster.resample(src.baseAddress!, w, h, dst.baseAddress!, ow, oh, clamp: false) { x, y in
                    let dx = Double(x) + 0.5 - dcx
                    let dy = Double(y) + 0.5 - dcy
                    return (dx * c + dy * s + scx - 0.5, -dx * s + dy * c + scy - 0.5)
                }
            }
        }
        return out
    }

    private static func resample(
        _ src: UnsafePointer<UInt8>, _ sw: Int, _ sh: Int,
        _ dst: UnsafeMutablePointer<UInt8>, _ dw: Int, _ dh: Int,
        clamp: Bool = true,
        _ map: (Int, Int) -> (Double, Double)
    ) {
        PhotoMath.rows(0..<dh) { band in
        for y in band {
            for x in 0..<dw {
                var (sx, sy) = map(x, y)
                if clamp {
                    sx = min(max(sx, 0), Double(sw - 1))
                    sy = min(max(sy, 0), Double(sh - 1))
                } else if sx <= -1 || sy <= -1 || sx >= Double(sw) || sy >= Double(sh) {
                    continue
                }
                let fx0 = floor(sx), fy0 = floor(sy)
                let x0 = Int(fx0), y0 = Int(fy0)
                let tx = Int((sx - fx0) * 256), ty = Int((sy - fy0) * 256)
                let x1 = x0 + 1, y1 = y0 + 1
                let ok00 = x0 >= 0 && y0 >= 0 && x0 < sw && y0 < sh
                let ok10 = x1 >= 0 && y0 >= 0 && x1 < sw && y0 < sh
                let ok01 = x0 >= 0 && y1 >= 0 && x0 < sw && y1 < sh
                let ok11 = x1 >= 0 && y1 >= 0 && x1 < sw && y1 < sh
                let i00 = (y0 * sw + x0) * 4, i10 = (y0 * sw + x1) * 4
                let i01 = (y1 * sw + x0) * 4, i11 = (y1 * sw + x1) * 4
                let w00 = (256 - tx) * (256 - ty), w10 = tx * (256 - ty)
                let w01 = (256 - tx) * ty, w11 = tx * ty
                let d = (y * dw + x) * 4
                for c in 0..<4 {
                    var sum = 32768
                    if ok00 { sum += Int(src[i00 + c]) * w00 }
                    if ok10 { sum += Int(src[i10 + c]) * w10 }
                    if ok01 { sum += Int(src[i01 + c]) * w01 }
                    if ok11 { sum += Int(src[i11 + c]) * w11 }
                    dst[d + c] = UInt8(sum >> 16)
                }
            }
        }
        }
    }

    /// Smallest rectangle holding every visible pixel.
    func opaqueBounds() -> PhotoRect {
        let w = width, h = height
        return pixels.withUnsafeBufferPointer { p in PhotoRaster.visibleBounds(p.baseAddress!, w, h) }
    }

    private static func visibleBounds(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int) -> PhotoRect {
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = y * w * 4
            for x in 0..<w where p[row + x * 4 + 3] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                maxY = y
            }
        }
        guard maxX >= 0 else { return .zero }
        return PhotoRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    var hasTransparency: Bool {
        var i = 3
        while i < pixels.count {
            if pixels[i] < 255 { return true }
            i += 4
        }
        return false
    }

    func flattened(onto color: PhotoColor) -> PhotoRaster {
        var out = PhotoRaster(width: width, height: height, fill: color)
        out.draw(self, x: 0, y: 0)
        return out
    }

    /// Mixes `other` into this raster by each mask value.
    mutating func blend(toward other: PhotoRaster, mask: PhotoMask?, amount: Int = 255, area: PhotoRect? = nil) {
        guard other.width == width, other.height == height else { return }
        if let mask, mask.width != width || mask.height != height { return }
        var rect = (area ?? bounds).intersection(bounds)
        if let mask { rect = rect.intersection(mask.extent) }
        guard !rect.isEmpty, amount > 0 else { return }
        let w = width
        let values = mask?.values ?? []
        pixels.withUnsafeMutableBufferPointer { dst in
            other.pixels.withUnsafeBufferPointer { src in
                values.withUnsafeBufferPointer { m in
                    PhotoRaster.mix(dst.baseAddress!, src.baseAddress!, mask == nil ? nil : m.baseAddress, w, rect, amount)
                }
            }
        }
    }

    private static func mix(
        _ dst: UnsafeMutablePointer<UInt8>, _ src: UnsafePointer<UInt8>, _ mask: UnsafePointer<UInt8>?,
        _ w: Int, _ rect: PhotoRect, _ amount: Int
    ) {
        PhotoMath.rows(rect.y..<rect.maxY) { band in
        for y in band {
            for x in rect.x..<rect.maxX {
                let index = y * w + x
                var k = amount
                if let mask { k = PhotoMath.mul(k, Int(mask[index])) }
                if k == 0 { continue }
                let i = index * 4
                if k >= 255 {
                    (dst + i).update(from: src + i, count: 4)
                    continue
                }
                let inv = 255 - k
                for c in 0..<4 {
                    dst[i + c] = UInt8(min(255, PhotoMath.mul(Int(src[i + c]), k) + PhotoMath.mul(Int(dst[i + c]), inv)))
                }
            }
        }
        }
    }

    /// Paints a color over the masked area, or erases it.
    mutating func paint(_ color: PhotoColor, mask: PhotoMask?, amount: Int = 255, erase: Bool = false) {
        if let mask, mask.width != width || mask.height != height { return }
        let rect = mask?.extent ?? bounds
        guard !rect.isEmpty, amount > 0 else { return }
        let w = width
        let values = mask?.values ?? []
        let rgba = color.premultiplied
        pixels.withUnsafeMutableBufferPointer { dst in
            values.withUnsafeBufferPointer { m in
                PhotoRaster.cover(dst.baseAddress!, mask == nil ? nil : m.baseAddress, w, rect, rgba, amount, erase)
            }
        }
    }

    private static func cover(
        _ dst: UnsafeMutablePointer<UInt8>, _ mask: UnsafePointer<UInt8>?, _ w: Int, _ rect: PhotoRect,
        _ rgba: (Int, Int, Int, Int), _ amount: Int, _ erase: Bool
    ) {
        PhotoMath.rows(rect.y..<rect.maxY) { band in
        for y in band {
            for x in rect.x..<rect.maxX {
                let index = y * w + x
                var k = amount
                if let mask {
                    let mv = Int(mask[index])
                    if mv == 0 { continue }
                    k = PhotoMath.mul(k, mv)
                }
                if k == 0 { continue }
                let i = index * 4
                if erase {
                    let inv = 255 - k
                    for c in 0..<4 { dst[i + c] = UInt8(PhotoMath.mul(Int(dst[i + c]), inv)) }
                } else {
                    let sa = PhotoMath.mul(rgba.3, k)
                    let inv = 255 - sa
                    dst[i] = UInt8(min(255, PhotoMath.mul(rgba.0, k) + PhotoMath.mul(Int(dst[i]), inv)))
                    dst[i + 1] = UInt8(min(255, PhotoMath.mul(rgba.1, k) + PhotoMath.mul(Int(dst[i + 1]), inv)))
                    dst[i + 2] = UInt8(min(255, PhotoMath.mul(rgba.2, k) + PhotoMath.mul(Int(dst[i + 2]), inv)))
                    dst[i + 3] = UInt8(min(255, sa + PhotoMath.mul(Int(dst[i + 3]), inv)))
                }
            }
        }
        }
    }

    /// Keeps only the masked part.
    func masked(_ mask: PhotoMask) -> PhotoRaster {
        var out = PhotoRaster(width: width, height: height)
        out.blend(toward: self, mask: mask)
        return out
    }

    /// Multiplies pixel alpha by a same-size coverage mask. Used to drop a background.
    mutating func applyCoverage(_ mask: PhotoMask) {
        guard mask.width == width, mask.height == height else { return }
        pixels.withUnsafeMutableBufferPointer { dst in
            mask.values.withUnsafeBufferPointer { cover in
                let p = dst.baseAddress!, m = cover.baseAddress!
                for i in 0..<(width * height) {
                    let a = Int(p[i * 4 + 3])
                    let next = PhotoMath.mul(a, Int(m[i]))
                    if a > 0, next != a {
                        p[i * 4] = UInt8(Int(p[i * 4]) * next / a)
                        p[i * 4 + 1] = UInt8(Int(p[i * 4 + 1]) * next / a)
                        p[i * 4 + 2] = UInt8(Int(p[i * 4 + 2]) * next / a)
                    }
                    p[i * 4 + 3] = UInt8(next)
                }
            }
        }
    }

    mutating func copyPixels(from source: PhotoRaster, area: PhotoRect) {
        guard source.width == width, source.height == height else { return }
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        let w = width
        pixels.withUnsafeMutableBufferPointer { dst in
            source.pixels.withUnsafeBufferPointer { src in
                for y in rect.y..<rect.maxY {
                    let i = (y * w + rect.x) * 4
                    (dst.baseAddress! + i).update(from: src.baseAddress! + i, count: rect.width * 4)
                }
            }
        }
    }

    /// Copies from `source` shifted by (dx, dy), limited to a mask area.
    mutating func clone(from source: PhotoRaster, dx: Int, dy: Int, coverage: PhotoMask, limit: PhotoMask?, amount: Int, base: PhotoRaster, area: PhotoRect) {
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        let w = width, h = height
        let limits = limit?.values ?? []
        pixels.withUnsafeMutableBufferPointer { dst in
            source.pixels.withUnsafeBufferPointer { src in
                base.pixels.withUnsafeBufferPointer { orig in
                    coverage.values.withUnsafeBufferPointer { cov in
                        limits.withUnsafeBufferPointer { lim in
                            PhotoRaster.clonePixels(dst.baseAddress!, src.baseAddress!, orig.baseAddress!, cov.baseAddress!,
                                                    limit == nil ? nil : lim.baseAddress, w, h, rect, dx, dy, amount)
                        }
                    }
                }
            }
        }
    }

    private static func clonePixels(
        _ dst: UnsafeMutablePointer<UInt8>, _ src: UnsafePointer<UInt8>, _ orig: UnsafePointer<UInt8>,
        _ cov: UnsafePointer<UInt8>, _ lim: UnsafePointer<UInt8>?,
        _ w: Int, _ h: Int, _ rect: PhotoRect, _ dx: Int, _ dy: Int, _ amount: Int
    ) {
        for y in rect.y..<rect.maxY {
            for x in rect.x..<rect.maxX {
                let index = y * w + x
                let i = index * 4
                (dst + i).update(from: orig + i, count: 4)
                var k = Int(cov[index])
                if k == 0 { continue }
                k = PhotoMath.mul(k, amount)
                if let lim { k = PhotoMath.mul(k, Int(lim[index])) }
                let sx = x + dx, sy = y + dy
                if k == 0 || sx < 0 || sy < 0 || sx >= w || sy >= h { continue }
                let s = (sy * w + sx) * 4
                let sa = PhotoMath.mul(Int(src[s + 3]), k)
                let inv = 255 - sa
                for c in 0..<3 {
                    dst[i + c] = UInt8(min(255, PhotoMath.mul(Int(src[s + c]), k) + PhotoMath.mul(Int(orig[i + c]), inv)))
                }
                dst[i + 3] = UInt8(min(255, sa + PhotoMath.mul(Int(orig[i + 3]), inv)))
            }
        }
    }

    /// Applies one brush stroke region on top of `base`.
    mutating func stroke(base: PhotoRaster, coverage: PhotoMask, limit: PhotoMask?, color: PhotoColor, amount: Int, erase: Bool, area: PhotoRect) {
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        if erase {
            copyPixels(from: base, area: rect)
            var piece = coverage.cropped(rect)
            if let limit {
                let lim = limit.cropped(rect)
                piece.intersect(lim, within: piece.bounds)
            }
            // Erase through the stroke as a small tile.
            var tile = cropped(rect)
            piece.extent = piece.bounds
            tile.paint(color, mask: piece, amount: amount, erase: true)
            blit(tile, x: rect.x, y: rect.y)
            return
        }
        // A uniformly colored source painted through the coverage is the same as cloning that color.
        let w = width
        let rgba = color.premultiplied
        let limits = limit?.values ?? []
        pixels.withUnsafeMutableBufferPointer { dst in
            base.pixels.withUnsafeBufferPointer { orig in
                coverage.values.withUnsafeBufferPointer { cov in
                    limits.withUnsafeBufferPointer { lim in
                        PhotoRaster.strokePixels(dst.baseAddress!, orig.baseAddress!, cov.baseAddress!, limit == nil ? nil : lim.baseAddress,
                                                 w, rect, rgba, amount)
                    }
                }
            }
        }
    }

    private static func strokePixels(_ dst: UnsafeMutablePointer<UInt8>, _ orig: UnsafePointer<UInt8>, _ cov: UnsafePointer<UInt8>,
                                     _ lim: UnsafePointer<UInt8>?, _ w: Int, _ rect: PhotoRect, _ rgba: (Int, Int, Int, Int), _ amount: Int) {
        for y in rect.y..<rect.maxY {
            for x in rect.x..<rect.maxX {
                let index = y * w + x
                let i = index * 4
                var k = PhotoMath.mul(Int(cov[index]), amount)
                if let lim { k = PhotoMath.mul(k, Int(lim[index])) }
                let sa = PhotoMath.mul(rgba.3, k)
                let inv = 255 - sa
                dst[i] = UInt8(min(255, PhotoMath.mul(rgba.0, k) + PhotoMath.mul(Int(orig[i]), inv)))
                dst[i + 1] = UInt8(min(255, PhotoMath.mul(rgba.1, k) + PhotoMath.mul(Int(orig[i + 1]), inv)))
                dst[i + 2] = UInt8(min(255, PhotoMath.mul(rgba.2, k) + PhotoMath.mul(Int(orig[i + 2]), inv)))
                dst[i + 3] = UInt8(min(255, sa + PhotoMath.mul(Int(orig[i + 3]), inv)))
            }
        }
    }

    /// Copies `part` over these pixels without blending.
    mutating func blit(_ part: PhotoRaster, x: Int, y: Int) {
        let w = width
        let pw = part.width
        pixels.withUnsafeMutableBufferPointer { dst in
            part.pixels.withUnsafeBufferPointer { src in
                for row in 0..<part.height {
                    (dst.baseAddress! + ((y + row) * w + x) * 4).update(from: src.baseAddress! + row * pw * 4, count: pw * 4)
                }
            }
        }
    }

    mutating func gradient(from start: PhotoPoint, to end: PhotoPoint, first: PhotoColor, second: PhotoColor, radial: Bool, mask: PhotoMask?, amount: Int) {
        let rect = mask?.extent ?? bounds
        guard !rect.isEmpty else { return }
        let length = max(1, start.distance(to: end))
        let ux = (end.x - start.x) / length, uy = (end.y - start.y) / length
        var table = [Int](repeating: 0, count: 256 * 4)
        let a = first.premultiplied, b = second.premultiplied
        for t in 0..<256 {
            table[t * 4] = (a.0 * (255 - t) + b.0 * t) / 255
            table[t * 4 + 1] = (a.1 * (255 - t) + b.1 * t) / 255
            table[t * 4 + 2] = (a.2 * (255 - t) + b.2 * t) / 255
            table[t * 4 + 3] = (a.3 * (255 - t) + b.3 * t) / 255
        }
        let w = width
        let values = mask?.values ?? []
        pixels.withUnsafeMutableBufferPointer { dst in
            values.withUnsafeBufferPointer { m in
                table.withUnsafeBufferPointer { lut in
                    PhotoRaster.fillGradient(dst.baseAddress!, mask == nil ? nil : m.baseAddress, lut.baseAddress!, w, rect,
                                             start.x, start.y, ux, uy, length, radial, amount)
                }
            }
        }
    }

    private static func fillGradient(
        _ dst: UnsafeMutablePointer<UInt8>, _ mask: UnsafePointer<UInt8>?, _ lut: UnsafePointer<Int>, _ w: Int, _ rect: PhotoRect,
        _ sx: Double, _ sy: Double, _ ux: Double, _ uy: Double, _ length: Double, _ radial: Bool, _ amount: Int
    ) {
        PhotoMath.rows(rect.y..<rect.maxY) { band in
        for y in band {
            for x in rect.x..<rect.maxX {
                let index = y * w + x
                var k = amount
                if let mask { k = PhotoMath.mul(k, Int(mask[index])) }
                if k == 0 { continue }
                let dx = Double(x) + 0.5 - sx, dy = Double(y) + 0.5 - sy
                let along = radial ? (dx * dx + dy * dy).squareRoot() : dx * ux + dy * uy
                let t = min(255, max(0, Int(along / length * 255)))
                let l = t * 4
                let i = index * 4
                let inv = 255 - PhotoMath.mul(lut[l + 3], k)
                for c in 0..<4 {
                    dst[i + c] = UInt8(min(255, PhotoMath.mul(lut[l + c], k) + PhotoMath.mul(Int(dst[i + c]), inv)))
                }
            }
        }
        }
    }

    /// Pixels similar to the one at (x, y).
    func similarRegion(x: Int, y: Int, threshold: Int, contiguous: Bool) -> PhotoMask {
        var mask = PhotoMask(width: width, height: height)
        guard bounds.contains(x, y) else { return mask }
        let w = width, h = height
        pixels.withUnsafeBufferPointer { src in
            mask.values.withUnsafeMutableBufferPointer { out in
                PhotoRaster.flood(src.baseAddress!, out.baseAddress!, w, h, x, y, threshold, contiguous)
            }
        }
        mask.updateExtent()
        return mask
    }

    private static func flood(
        _ src: UnsafePointer<UInt8>, _ out: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int,
        _ sx: Int, _ sy: Int, _ threshold: Int, _ contiguous: Bool
    ) {
        let seed = (sy * w + sx) * 4
        let r0 = Int(src[seed]), g0 = Int(src[seed + 1]), b0 = Int(src[seed + 2]), a0 = Int(src[seed + 3])
        @inline(__always) func matches(_ index: Int) -> Bool {
            let i = index * 4
            if abs(Int(src[i + 3]) - a0) > threshold { return false }
            if abs(Int(src[i]) - r0) > threshold { return false }
            if abs(Int(src[i + 1]) - g0) > threshold { return false }
            return abs(Int(src[i + 2]) - b0) <= threshold
        }
        if !contiguous {
            for index in 0..<(w * h) where matches(index) { out[index] = 255 }
            return
        }
        var stack = [sy * w + sx]
        stack.reserveCapacity(1024)
        while let next = stack.popLast() {
            if out[next] != 0 { continue }
            let y = next / w
            let row = y * w
            var left = next - row
            var right = left
            while left > 0 && out[row + left - 1] == 0 && matches(row + left - 1) { left -= 1 }
            while right < w - 1 && out[row + right + 1] == 0 && matches(row + right + 1) { right += 1 }
            for x in left...right { out[row + x] = 255 }
            for ny in [y - 1, y + 1] where ny >= 0 && ny < h {
                let nrow = ny * w
                var spanning = false
                for x in left...right {
                    let n = nrow + x
                    if out[n] == 0 && matches(n) {
                        if !spanning { stack.append(n); spanning = true }
                    } else {
                        spanning = false
                    }
                }
            }
        }
    }

    func histogram(mask: PhotoMask?) -> [Int] {
        var bins = [Int](repeating: 0, count: 256)
        let rect = mask?.extent ?? bounds
        guard !rect.isEmpty else { return bins }
        let step = max(1, (rect.width * rect.height) / 200_000)
        var counter = 0
        for y in rect.y..<rect.maxY {
            var x = rect.x
            while x < rect.maxX {
                counter += 1
                if counter % step == 0 || step == 1 {
                    let index = y * width + x
                    let i = index * 4
                    let a = Int(pixels[i + 3])
                    if a > 0 && (mask == nil || mask!.values[index] > 0) {
                        let lum = (Int(pixels[i]) * 54 + Int(pixels[i + 1]) * 183 + Int(pixels[i + 2]) * 19) >> 8
                        bins[min(255, lum * 255 / a)] += 1
                    }
                }
                x += 1
            }
        }
        return bins
    }
}

// MARK: - Mask

enum PhotoSelectionMode: String, CaseIterable, Identifiable {
    case replace = "Replace"
    case add = "Add"
    case subtract = "Subtract"
    case intersect = "Intersect"
    var id: String { rawValue }
}

/// One byte per pixel: 0 is unselected, 255 is fully selected.
struct PhotoMask {
    let width: Int
    let height: Int
    var values: [UInt8]
    var extent: PhotoRect

    init(width: Int, height: Int, filled: Bool = false) {
        self.width = max(1, width)
        self.height = max(1, height)
        values = [UInt8](repeating: filled ? 255 : 0, count: self.width * self.height)
        extent = filled ? PhotoRect(x: 0, y: 0, width: self.width, height: self.height) : .zero
    }

    var bounds: PhotoRect { PhotoRect(x: 0, y: 0, width: width, height: height) }
    var isEmpty: Bool { extent.isEmpty }

    func value(_ x: Int, _ y: Int) -> UInt8 {
        bounds.contains(x, y) ? values[y * width + x] : 0
    }

    mutating func updateExtent() {
        let w = width, h = height
        extent = values.withUnsafeBufferPointer { PhotoMask.findExtent($0.baseAddress!, w, h) }
    }

    private static func findExtent(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int) -> PhotoRect {
        var minX = w, minY = -1, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = p + y * w
            var first = -1
            var x = 0
            while x < w {
                if row[x] != 0 { first = x; break }
                x += 1
            }
            if first < 0 { continue }
            if minY < 0 { minY = y }
            maxY = y
            if first < minX { minX = first }
            x = w - 1
            while x >= first {
                if row[x] != 0 { if x > maxX { maxX = x }; break }
                x -= 1
            }
        }
        guard minY >= 0 else { return .zero }
        return PhotoRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func rectangle(width: Int, height: Int, _ area: PhotoRect) -> PhotoMask {
        var mask = PhotoMask(width: width, height: height)
        let rect = area.intersection(mask.bounds)
        guard !rect.isEmpty else { return mask }
        let w = mask.width
        mask.values.withUnsafeMutableBufferPointer { p in
            for y in rect.y..<rect.maxY {
                (p.baseAddress! + y * w + rect.x).update(repeating: 255, count: rect.width)
            }
        }
        mask.extent = rect
        return mask
    }

    static func ellipse(width: Int, height: Int, _ area: PhotoRect) -> PhotoMask {
        var mask = PhotoMask(width: width, height: height)
        let rect = area.intersection(mask.bounds)
        guard !rect.isEmpty, area.width > 0, area.height > 0 else { return mask }
        let rx = Double(area.width) / 2, ry = Double(area.height) / 2
        let cx = Double(area.x) + rx, cy = Double(area.y) + ry
        let w = mask.width
        mask.values.withUnsafeMutableBufferPointer { p in
            PhotoMask.fillEllipse(p.baseAddress!, w, rect, cx, cy, rx, ry)
        }
        mask.updateExtent()
        return mask
    }

    private static func fillEllipse(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ rect: PhotoRect, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) {
        for y in rect.y..<rect.maxY {
            let dy = (Double(y) + 0.5 - cy) / ry
            for x in rect.x..<rect.maxX {
                let dx = (Double(x) + 0.5 - cx) / rx
                let d = (dx * dx + dy * dy).squareRoot()
                let edge: Double
                if d == 0 {
                    edge = 1
                } else {
                    // Approximate distance to the outline in pixels.
                    let gx = dx / rx, gy = dy / ry
                    let g = (gx * gx + gy * gy).squareRoot() / d
                    edge = (1 - d) / g + 0.5
                }
                if edge <= 0 { continue }
                p[y * w + x] = edge >= 1 ? 255 : UInt8(edge * 255)
            }
        }
    }

    static func polygon(width: Int, height: Int, _ points: [PhotoPoint]) -> PhotoMask {
        var mask = PhotoMask(width: width, height: height)
        guard points.count >= 3 else { return mask }
        let minY = max(0, Int(floor(points.map(\.y).min()!)))
        let maxY = min(height, Int(ceil(points.map(\.y).max()!)))
        guard maxY > minY else { return mask }
        let w = mask.width
        mask.values.withUnsafeMutableBufferPointer { p in
            PhotoMask.fillPolygon(p.baseAddress!, w, minY, maxY, points)
        }
        mask.updateExtent()
        return mask
    }

    private static func fillPolygon(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ top: Int, _ bottom: Int, _ points: [PhotoPoint]) {
        let samples = 4
        var coverage = [Double](repeating: 0, count: w + 1)
        var crossings: [Double] = []
        for y in top..<bottom {
            for i in 0..<w { coverage[i] = 0 }
            var low = w, high = 0
            for s in 0..<samples {
                let sy = Double(y) + (Double(s) + 0.5) / Double(samples)
                crossings.removeAll(keepingCapacity: true)
                var prev = points[points.count - 1]
                for point in points {
                    if (prev.y <= sy && point.y > sy) || (point.y <= sy && prev.y > sy) {
                        let t = (sy - prev.y) / (point.y - prev.y)
                        crossings.append(prev.x + t * (point.x - prev.x))
                    }
                    prev = point
                }
                crossings.sort()
                var k = 0
                while k + 1 < crossings.count {
                    let a = max(0, crossings[k])
                    let b = min(Double(w), crossings[k + 1])
                    k += 2
                    if b <= a { continue }
                    let ia = Int(a), ib = min(w - 1, Int(b))
                    low = min(low, ia)
                    high = max(high, ib + 1)
                    if ia == ib {
                        coverage[ia] += b - a
                    } else {
                        coverage[ia] += Double(ia + 1) - a
                        var x = ia + 1
                        while x < ib { coverage[x] += 1; x += 1 }
                        coverage[ib] += b - Double(ib)
                    }
                }
            }
            if high > low {
                for x in low..<high {
                    p[y * w + x] = PhotoMath.byte(coverage[x] / Double(samples) * 255)
                }
            }
        }
    }

    mutating func combine(_ other: PhotoMask, _ mode: PhotoSelectionMode) {
        guard other.width == width, other.height == height else { return }
        if mode == .replace {
            self = other
            return
        }
        let count = values.count
        values.withUnsafeMutableBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                PhotoMask.merge(a.baseAddress!, b.baseAddress!, count, mode)
            }
        }
        updateExtent()
    }

    private static func merge(_ a: UnsafeMutablePointer<UInt8>, _ b: UnsafePointer<UInt8>, _ count: Int, _ mode: PhotoSelectionMode) {
        switch mode {
        case .replace:
            a.update(from: b, count: count)
        case .add:
            for i in 0..<count where b[i] > a[i] { a[i] = b[i] }
        case .subtract:
            for i in 0..<count where b[i] != 0 { a[i] = UInt8(PhotoMath.mul(Int(a[i]), 255 - Int(b[i]))) }
        case .intersect:
            for i in 0..<count where b[i] < a[i] { a[i] = b[i] }
        }
    }

    mutating func intersect(_ other: PhotoMask, within area: PhotoRect) {
        guard other.width == width else { return }
        let rect = area.intersection(bounds)
        guard !rect.isEmpty else { return }
        let w = width
        values.withUnsafeMutableBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                for y in rect.y..<rect.maxY {
                    PhotoMask.merge(a.baseAddress! + y * w + rect.x, b.baseAddress! + y * w + rect.x, rect.width, .intersect)
                }
            }
        }
    }

    mutating func invert() {
        let count = values.count
        values.withUnsafeMutableBufferPointer { p in
            let base = p.baseAddress!
            var i = 0
            while i < count { base[i] = 255 &- base[i]; i += 1 }
        }
        updateExtent()
    }

    /// The part of this mask inside `area`, as a new mask of that size.
    func cropped(_ area: PhotoRect) -> PhotoMask {
        if area == bounds { return self }
        var out = PhotoMask(width: area.width, height: area.height)
        let rect = area.intersection(extent)
        guard !rect.isEmpty else { return out }
        let w = width, ow = out.width
        values.withUnsafeBufferPointer { src in
            out.values.withUnsafeMutableBufferPointer { dst in
                for y in rect.y..<rect.maxY {
                    (dst.baseAddress! + (y - area.y) * ow + (rect.x - area.x))
                        .update(from: src.baseAddress! + y * w + rect.x, count: rect.width)
                }
            }
        }
        out.extent = rect.offset(-area.x, -area.y)
        return out
    }

    func feathered(_ radius: Int) -> PhotoMask {
        guard radius > 0, !isEmpty else { return self }
        var out = self
        let w = width, h = height
        var scratch = [UInt8](repeating: 0, count: values.count)
        out.values.withUnsafeMutableBufferPointer { p in
            scratch.withUnsafeMutableBufferPointer { s in
                for _ in 0..<2 {
                    PhotoFilters.boxPass(p.baseAddress!, s.baseAddress!, w, h, 1, max(1, radius / 2))
                }
            }
        }
        out.updateExtent()
        return out
    }

    func grown(_ amount: Int) -> PhotoMask {
        guard amount != 0, !isEmpty else { return self }
        let radius = abs(amount)
        var out = self
        if amount < 0 { out.invert() }
        out = out.dilated(radius)
        if amount < 0 { out.invert() }
        return out
    }

    private func dilated(_ r: Int) -> PhotoMask {
        var out = self
        let w = width, h = height
        var temp = [UInt8](repeating: 0, count: values.count)
        let area = extent.inset(-r).intersection(bounds)
        values.withUnsafeBufferPointer { src in
            temp.withUnsafeMutableBufferPointer { mid in
                out.values.withUnsafeMutableBufferPointer { dst in
                    PhotoMask.dilate(src.baseAddress!, mid.baseAddress!, dst.baseAddress!, w, h, area, r)
                }
            }
        }
        out.updateExtent()
        return out
    }

    private static func dilate(_ src: UnsafePointer<UInt8>, _ mid: UnsafeMutablePointer<UInt8>, _ dst: UnsafeMutablePointer<UInt8>,
                               _ w: Int, _ h: Int, _ area: PhotoRect, _ r: Int) {
        // Two separable passes with a running count of fully selected neighbors.
        for y in area.y..<area.maxY {
            let row = y * w
            var count = 0
            for x in max(0, area.x - r)..<min(w, area.x + r) where src[row + x] > 127 { count += 1 }
            for x in area.x..<area.maxX {
                let enter = x + r
                if enter < w && src[row + enter] > 127 { count += 1 }
                mid[row + x] = count > 0 ? 255 : 0
                let leave = x - r
                if leave >= 0 && src[row + leave] > 127 { count -= 1 }
            }
        }
        for x in area.x..<area.maxX {
            var count = 0
            for y in max(0, area.y - r)..<min(h, area.y + r) where mid[y * w + x] > 127 { count += 1 }
            for y in area.y..<area.maxY {
                let enter = y + r
                if enter < h && mid[enter * w + x] > 127 { count += 1 }
                dst[y * w + x] = count > 0 ? 255 : 0
                let leave = y - r
                if leave >= 0 && mid[leave * w + x] > 127 { count -= 1 }
            }
        }
    }

    /// Outer edges of the selected area, in pixel units.
    func outline() -> [PhotoEdge] {
        guard !isEmpty else { return [] }
        let w = width, h = height
        return values.withUnsafeBufferPointer { PhotoMask.edges($0.baseAddress!, w, h, extent) }
    }

    private static func edges(_ p: UnsafePointer<UInt8>, _ w: Int, _ h: Int, _ e: PhotoRect) -> [PhotoEdge] {
        var result: [PhotoEdge] = []
        @inline(__always) func on(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < w && y < h && p[y * w + x] > 100
        }
        for y in e.y...e.maxY {
            var start = -1
            for x in e.x...e.maxX {
                let edge = x < e.maxX && on(x, y - 1) != on(x, y)
                if edge && start < 0 { start = x }
                if !edge && start >= 0 {
                    result.append(PhotoEdge(x0: Int32(start), y0: Int32(y), x1: Int32(x), y1: Int32(y)))
                    start = -1
                }
            }
        }
        for x in e.x...e.maxX {
            var start = -1
            for y in e.y...e.maxY {
                let edge = y < e.maxY && on(x - 1, y) != on(x, y)
                if edge && start < 0 { start = y }
                if !edge && start >= 0 {
                    result.append(PhotoEdge(x0: Int32(x), y0: Int32(start), x1: Int32(x), y1: Int32(y)))
                    start = -1
                }
            }
        }
        return result
    }

    /// Adds one brush dab and returns the area it touched.
    mutating func stamp(at center: PhotoPoint, radius: Double, hardness: Double, square: Bool) -> PhotoRect {
        let r = max(0.5, radius)
        let box = PhotoRect(x: Int(floor(center.x - r)), y: Int(floor(center.y - r)),
                            width: Int(ceil(center.x + r)) - Int(floor(center.x - r)),
                            height: Int(ceil(center.y + r)) - Int(floor(center.y - r)))
        let rect = box.intersection(bounds)
        guard !rect.isEmpty else { return .zero }
        let w = width
        values.withUnsafeMutableBufferPointer { p in
            PhotoMask.dab(p.baseAddress!, w, rect, center.x, center.y, r, PhotoMath.clamp(hardness, 0, 1), square)
        }
        extent = extent.union(rect)
        return rect
    }

    private static func dab(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ rect: PhotoRect, _ cx: Double, _ cy: Double,
                            _ r: Double, _ hardness: Double, _ square: Bool) {
        let hard = hardness >= 0.999
        let inner = r * hardness
        for y in rect.y..<rect.maxY {
            let dy = Double(y) + 0.5 - cy
            for x in rect.x..<rect.maxX {
                let dx = Double(x) + 0.5 - cx
                let d = square ? max(abs(dx), abs(dy)) : (dx * dx + dy * dy).squareRoot()
                let v: Int
                if hard {
                    if d > r { continue }
                    v = 255
                } else {
                    if d >= r { continue }
                    if d <= inner {
                        v = 255
                    } else {
                        let t = 1 - (d - inner) / max(0.001, r - inner)
                        v = Int(t * t * (3 - 2 * t) * 255)
                    }
                }
                let i = y * w + x
                if v > Int(p[i]) { p[i] = UInt8(v) }
            }
        }
    }
}

struct PhotoEdge {
    var x0: Int32
    var y0: Int32
    var x1: Int32
    var y1: Int32
}

// MARK: - Color and filters

enum PhotoAdjustment: String, CaseIterable, Identifiable {
    case brightnessContrast = "Brightness-Contrast"
    case exposure = "Exposure"
    case levels = "Levels"
    case curves = "Curves"
    case hueSaturation = "Hue-Saturation"
    case colorBalance = "Color Balance"
    case temperature = "Color Temperature"
    case threshold = "Threshold"
    case posterize = "Posterize"
    case desaturate = "Desaturate"
    case invert = "Invert"
    case blur = "Gaussian Blur"
    case motionBlur = "Motion Blur"
    case sharpen = "Sharpen"
    case unsharp = "Unsharp Mask"
    case pixelate = "Pixelize"
    case noise = "Noise"
    case emboss = "Emboss"
    case edges = "Edge Detect"
    case sepia = "Sepia"
    case vignette = "Vignette"

    var id: String { rawValue }

    static let colors: [PhotoAdjustment] = [.brightnessContrast, .exposure, .levels, .curves, .hueSaturation, .colorBalance,
                                            .temperature, .threshold, .posterize, .desaturate, .invert]
    static let filters: [PhotoAdjustment] = [.blur, .motionBlur, .sharpen, .unsharp, .pixelate, .noise, .emboss, .edges, .sepia, .vignette]

    var parameters: [PhotoParameter] {
        switch self {
        case .brightnessContrast: return [PhotoParameter("Brightness", -127, 127, 0), PhotoParameter("Contrast", -127, 127, 0)]
        case .exposure: return [PhotoParameter("Exposure", -3, 3, 0, decimals: 2), PhotoParameter("Black Level", -0.1, 0.1, 0, decimals: 3)]
        case .levels: return [PhotoParameter("Input Black", 0, 254, 0), PhotoParameter("Input White", 1, 255, 255),
                              PhotoParameter("Gamma", 0.1, 5, 1, decimals: 2),
                              PhotoParameter("Output Black", 0, 255, 0), PhotoParameter("Output White", 0, 255, 255)]
        case .curves: return [PhotoParameter("Shadows", 0, 255, 64), PhotoParameter("Midtones", 0, 255, 128),
                              PhotoParameter("Highlights", 0, 255, 192)]
        case .hueSaturation: return [PhotoParameter("Hue", -180, 180, 0), PhotoParameter("Saturation", -100, 100, 0),
                                     PhotoParameter("Lightness", -100, 100, 0)]
        case .colorBalance: return [PhotoParameter("Cyan – Red", -100, 100, 0), PhotoParameter("Magenta – Green", -100, 100, 0),
                                    PhotoParameter("Yellow – Blue", -100, 100, 0)]
        case .temperature: return [PhotoParameter("Cool – Warm", -100, 100, 0)]
        case .threshold: return [PhotoParameter("Level", 0, 255, 127)]
        case .posterize: return [PhotoParameter("Levels", 2, 32, 6)]
        case .desaturate, .invert: return []
        case .blur: return [PhotoParameter("Size", 1, 50, 4)]
        case .motionBlur: return [PhotoParameter("Length", 2, 80, 16)]
        case .sharpen: return [PhotoParameter("Amount", 0, 100, 40)]
        case .unsharp: return [PhotoParameter("Radius", 1, 30, 4), PhotoParameter("Amount", 0, 300, 80)]
        case .pixelate: return [PhotoParameter("Block Width", 2, 100, 12)]
        case .noise: return [PhotoParameter("Amount", 0, 100, 15)]
        case .emboss: return [PhotoParameter("Depth", 1, 10, 3)]
        case .edges: return [PhotoParameter("Amount", 1, 10, 2)]
        case .sepia: return [PhotoParameter("Strength", 0, 100, 80)]
        case .vignette: return [PhotoParameter("Strength", 0, 100, 50), PhotoParameter("Radius", 20, 100, 60)]
        }
    }
}

struct PhotoParameter: Identifiable {
    let title: String
    let low: Double
    let high: Double
    let initial: Double
    let decimals: Int
    var id: String { title }

    init(_ title: String, _ low: Double, _ high: Double, _ initial: Double, decimals: Int = 0) {
        self.title = title
        self.low = low
        self.high = high
        self.initial = initial
        self.decimals = decimals
    }
}

enum PhotoFilters {
    static func apply(_ kind: PhotoAdjustment, _ v: [Double], to source: PhotoRaster) -> PhotoRaster {
        func p(_ i: Int) -> Double { i < v.count ? v[i] : kind.parameters[i].initial }
        switch kind {
        case .brightnessContrast:
            let brightness = p(0) / 255
            let slope = tan((p(1) / 128 + 1) * .pi / 4)
            let lut = table { x in
                var y = brightness < 0 ? x * (1 + brightness * 2) : x + (1 - x) * brightness * 2
                y = (y - 0.5) * slope + 0.5
                return y
            }
            return mapped(source, lut, lut, lut)
        case .exposure:
            let gain = pow(2, p(0)), black = p(1)
            let lut = table { x in (x - black) / max(0.01, 1 - black) * gain }
            return mapped(source, lut, lut, lut)
        case .levels:
            let low = p(0) / 255, high = max(p(1), p(0) + 1) / 255, gamma = p(2)
            let outLow = p(3) / 255, outHigh = p(4) / 255
            let lut = table { x in
                let t = pow(PhotoMath.clamp((x - low) / (high - low), 0, 1), 1 / gamma)
                return outLow + t * (outHigh - outLow)
            }
            return mapped(source, lut, lut, lut)
        case .curves:
            let lut = curveTable(shadows: p(0), midtones: p(1), highlights: p(2))
            return mapped(source, lut, lut, lut)
        case .hueSaturation:
            return hueShift(source, hue: p(0), saturation: p(1) / 100, lightness: p(2) / 100)
        case .colorBalance:
            func channel(_ amount: Double) -> [UInt8] {
                table { x in x + amount / 100 * 0.3 * sin(.pi * PhotoMath.clamp(x, 0.02, 0.98)) }
            }
            return mapped(source, channel(p(0)), channel(p(1)), channel(p(2)))
        case .temperature:
            let t = p(0) / 100 * 0.15
            return mapped(source, table { $0 + t * (1.2 - $0) }, table { $0 + t * 0.15 * (1.2 - $0) }, table { $0 - t * (1.2 - $0) })
        case .threshold:
            return perPixel(source, mode: 0, p(0))
        case .posterize:
            let levels = max(2, p(0).rounded())
            let lut = table { x in (x * (levels - 1)).rounded() / (levels - 1) }
            return mapped(source, lut, lut, lut)
        case .desaturate:
            return perPixel(source, mode: 1, 0)
        case .invert:
            let lut = table { 1 - $0 }
            return mapped(source, lut, lut, lut)
        case .blur:
            return blurred(source, radius: Int(p(0).rounded()))
        case .motionBlur:
            return motionBlurred(source, length: Int(p(0).rounded()))
        case .sharpen:
            return sharpened(source, radius: 1, amount: p(0) / 50)
        case .unsharp:
            return sharpened(source, radius: Int(p(0).rounded()), amount: p(1) / 100)
        case .pixelate:
            return pixelated(source, block: Int(p(0).rounded()))
        case .noise:
            return perPixel(source, mode: 2, p(0) * 1.28)
        case .emboss:
            return convolved(source, emboss: true, strength: p(0))
        case .edges:
            return convolved(source, emboss: false, strength: p(0))
        case .sepia:
            return perPixel(source, mode: 3, p(0) / 100)
        case .vignette:
            return vignetted(source, strength: p(0) / 100, radius: p(1) / 100)
        }
    }

    static func table(_ f: (Double) -> Double) -> [UInt8] {
        (0..<256).map { PhotoMath.byte(f(Double($0) / 255) * 255) }
    }

    /// Smooth curve through 0, three adjustable points, and 255.
    static func curveTable(shadows: Double, midtones: Double, highlights: Double) -> [UInt8] {
        // Resting values sit on the straight line at quarters of 0...255.
        let ys = [0, shadows - 0.25, midtones - 0.5, highlights - 0.75, 255]
        var slopes = [0.0, 0, 0, 0, 0]
        let step = 63.75
        for i in 0..<5 {
            let a = ys[max(0, i - 1)], b = ys[min(4, i + 1)]
            let span = Double(min(4, i + 1) - max(0, i - 1)) * step
            slopes[i] = (b - a) / span
        }
        return (0..<256).map { index -> UInt8 in
            let x = Double(index)
            let seg = min(3, Int(x / step))
            let t = (x - Double(seg) * step) / step
            let t2 = t * t, t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let y = h00 * ys[seg] + h10 * step * slopes[seg] + h01 * ys[seg + 1] + h11 * step * slopes[seg + 1]
            return PhotoMath.byte(y)
        }
    }

    static func mapped(_ source: PhotoRaster, _ r: [UInt8], _ g: [UInt8], _ b: [UInt8]) -> PhotoRaster {
        var out = source
        let luts = r + g + b
        let count = source.width * source.height
        out.pixels.withUnsafeMutableBufferPointer { p in
            luts.withUnsafeBufferPointer { l in mapPixels(p.baseAddress!, count, l.baseAddress!) }
        }
        return out
    }

    private static func mapPixels(_ p: UnsafeMutablePointer<UInt8>, _ count: Int, _ lut: UnsafePointer<UInt8>) {
        PhotoMath.rows(0..<count) { band in
        for index in band {
            let i = index * 4
            let a = Int(p[i + 3])
            if a == 0 { continue }
            if a == 255 {
                p[i] = lut[Int(p[i])]
                p[i + 1] = lut[256 + Int(p[i + 1])]
                p[i + 2] = lut[512 + Int(p[i + 2])]
            } else {
                for c in 0..<3 {
                    let u = min(255, Int(p[i + c]) * 255 / a)
                    p[i + c] = UInt8(PhotoMath.mul(Int(lut[c * 256 + u]), a))
                }
            }
        }
        }
    }

    private static func perPixel(_ source: PhotoRaster, mode: Int, _ value: Double) -> PhotoRaster {
        var out = source
        let count = source.width * source.height
        out.pixels.withUnsafeMutableBufferPointer { colorize($0.baseAddress!, count, mode, value) }
        return out
    }

    private static func colorize(_ p: UnsafeMutablePointer<UInt8>, _ count: Int, _ mode: Int, _ value: Double) {
        PhotoMath.rows(0..<count) { band in
        var seed: UInt32 = 0x9E37_79B9 &+ UInt32(truncatingIfNeeded: band.lowerBound)
        if seed == 0 { seed = 1 }
        for index in band {
            let i = index * 4
            let a = Int(p[i + 3])
            if a == 0 { continue }
            var r = Double(p[i]) * 255 / Double(a)
            var g = Double(p[i + 1]) * 255 / Double(a)
            var b = Double(p[i + 2]) * 255 / Double(a)
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            switch mode {
            case 0:
                let v: Double = lum >= value ? 255 : 0
                r = v; g = v; b = v
            case 1:
                r = lum; g = lum; b = lum
            case 2:
                seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                let n = (Double(seed & 0xFFFF) / 32768 - 1) * value
                r += n; g += n; b += n
            default:
                let sr = 0.393 * r + 0.769 * g + 0.189 * b
                let sg = 0.349 * r + 0.686 * g + 0.168 * b
                let sb = 0.272 * r + 0.534 * g + 0.131 * b
                r += (sr - r) * value; g += (sg - g) * value; b += (sb - b) * value
            }
            let k = Double(a) / 255
            p[i] = UInt8(min(a, Int(PhotoMath.byte(PhotoMath.clamp(r, 0, 255) * k))))
            p[i + 1] = UInt8(min(a, Int(PhotoMath.byte(PhotoMath.clamp(g, 0, 255) * k))))
            p[i + 2] = UInt8(min(a, Int(PhotoMath.byte(PhotoMath.clamp(b, 0, 255) * k))))
        }
        }
    }

    private static func hueShift(_ source: PhotoRaster, hue: Double, saturation: Double, lightness: Double) -> PhotoRaster {
        var out = source
        let count = source.width * source.height
        out.pixels.withUnsafeMutableBufferPointer { shiftHue($0.baseAddress!, count, hue / 360, saturation, lightness) }
        return out
    }

    private static func shiftHue(_ p: UnsafeMutablePointer<UInt8>, _ count: Int, _ shift: Double, _ saturation: Double, _ lightness: Double) {
        PhotoMath.rows(0..<count) { band in
        var lastIn: UInt32 = 0
        var lr: UInt8 = 0, lg: UInt8 = 0, lb: UInt8 = 0
        for index in band {
            let i = index * 4
            let a = Int(p[i + 3])
            if a == 0 { continue }
            let key = UInt32(p[i]) | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2]) << 16 | UInt32(p[i + 3]) << 24
            if key == lastIn {
                p[i] = lr; p[i + 1] = lg; p[i + 2] = lb
                continue
            }
            let r = Double(p[i]) / Double(a), g = Double(p[i + 1]) / Double(a), b = Double(p[i + 2]) / Double(a)
            let high = max(r, g, b), low = min(r, g, b)
            let delta = high - low
            var l = (high + low) / 2
            var s = 0.0, h = 0.0
            if delta > 0.00001 {
                s = l > 0.5 ? delta / (2 - high - low) : delta / (high + low)
                if high == r { h = (g - b) / delta + (g < b ? 6 : 0) } else if high == g { h = (b - r) / delta + 2 } else { h = (r - g) / delta + 4 }
                h /= 6
            }
            h += shift
            h -= floor(h)
            s = saturation < 0 ? s * (1 + saturation) : s + (1 - s) * saturation * (delta > 0.00001 ? 1 : 0)
            s = PhotoMath.clamp(s, 0, 1)
            l = lightness < 0 ? l * (1 + lightness) : l + (1 - l) * lightness
            var nr = l, ng = l, nb = l
            if s > 0 {
                let q = l < 0.5 ? l * (1 + s) : l + s - l * s
                let o = 2 * l - q
                nr = hueChannel(o, q, h + 1.0 / 3)
                ng = hueChannel(o, q, h)
                nb = hueChannel(o, q, h - 1.0 / 3)
            }
            lr = min(p[i + 3], PhotoMath.byte(nr * Double(a)))
            lg = min(p[i + 3], PhotoMath.byte(ng * Double(a)))
            lb = min(p[i + 3], PhotoMath.byte(nb * Double(a)))
            lastIn = key
            p[i] = lr; p[i + 1] = lg; p[i + 2] = lb
        }
        }
    }

    @inline(__always) private static func hueChannel(_ o: Double, _ q: Double, _ value: Double) -> Double {
        var t = value
        if t < 0 { t += 1 }
        if t > 1 { t -= 1 }
        if t < 1.0 / 6 { return o + (q - o) * 6 * t }
        if t < 0.5 { return q }
        if t < 2.0 / 3 { return o + (q - o) * (2.0 / 3 - t) * 6 }
        return o
    }

    static func blurred(_ source: PhotoRaster, radius: Int) -> PhotoRaster {
        guard radius > 0 else { return source }
        var out = source
        let w = source.width, h = source.height
        let box = max(1, Int((Double(radius) * 0.6).rounded()))
        #if canImport(Accelerate)
        if PhotoVImage.blur(&out, radius: box, passes: 3, horizontalOnly: false) { return out }
        out = source
        #endif
        var scratch = [UInt8](repeating: 0, count: source.pixels.count)
        out.pixels.withUnsafeMutableBufferPointer { p in
            scratch.withUnsafeMutableBufferPointer { s in
                for _ in 0..<3 { boxPass(p.baseAddress!, s.baseAddress!, w, h, 4, box) }
            }
        }
        return out
    }

    private static func motionBlurred(_ source: PhotoRaster, length: Int) -> PhotoRaster {
        #if canImport(Accelerate)
        var fast = source
        if PhotoVImage.blur(&fast, radius: max(1, length / 2), passes: 1, horizontalOnly: true) { return fast }
        #endif
        var out = PhotoRaster(width: source.width, height: source.height)
        let w = source.width, h = source.height
        source.pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                horizontalBox(src.baseAddress!, dst.baseAddress!, w, h, 4, max(1, length / 2))
            }
        }
        return out
    }

    static func boxPass(_ data: UnsafeMutablePointer<UInt8>, _ scratch: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ channels: Int, _ r: Int) {
        horizontalBox(data, scratch, w, h, channels, r)
        let stride = w * channels
        let window = 2 * r + 1
        for column in 0..<stride {
            var sum = 0
            for k in -r...r { sum += Int(scratch[min(max(k, 0), h - 1) * stride + column]) }
            for y in 0..<h {
                data[y * stride + column] = UInt8(sum / window)
                sum += Int(scratch[min(y + r + 1, h - 1) * stride + column])
                sum -= Int(scratch[max(y - r, 0) * stride + column])
            }
        }
    }

    private static func horizontalBox(_ src: UnsafePointer<UInt8>, _ dst: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ channels: Int, _ r: Int) {
        let window = 2 * r + 1
        let stride = w * channels
        for y in 0..<h {
            let s = src + y * stride
            let d = dst + y * stride
            for c in 0..<channels {
                var sum = 0
                for k in -r...r { sum += Int(s[min(max(k, 0), w - 1) * channels + c]) }
                for x in 0..<w {
                    d[x * channels + c] = UInt8(sum / window)
                    sum += Int(s[min(x + r + 1, w - 1) * channels + c])
                    sum -= Int(s[max(x - r, 0) * channels + c])
                }
            }
        }
    }

    private static func sharpened(_ source: PhotoRaster, radius: Int, amount: Double) -> PhotoRaster {
        let soft = blurred(source, radius: radius)
        var out = source
        let count = source.pixels.count
        let k = Int(amount * 256)
        out.pixels.withUnsafeMutableBufferPointer { p in
            soft.pixels.withUnsafeBufferPointer { s in unsharp(p.baseAddress!, s.baseAddress!, count, k) }
        }
        return out
    }

    private static func unsharp(_ p: UnsafeMutablePointer<UInt8>, _ s: UnsafePointer<UInt8>, _ count: Int, _ k: Int) {
        PhotoMath.rows(0..<(count / 4)) { band in
        for index in band {
            let i = index * 4
            let a = Int(p[i + 3])
            if a > 0 {
                for c in 0..<3 {
                    let v = Int(p[i + c])
                    p[i + c] = UInt8(min(a, max(0, v + ((v - Int(s[i + c])) * k) / 256)))
                }
            }
        }
        }
    }

    private static func pixelated(_ source: PhotoRaster, block: Int) -> PhotoRaster {
        var out = source
        let w = source.width, h = source.height
        out.pixels.withUnsafeMutableBufferPointer { pixelize($0.baseAddress!, w, h, max(2, block)) }
        return out
    }

    private static func pixelize(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ block: Int) {
        let bands = (h + block - 1) / block
        DispatchQueue.concurrentPerform(iterations: bands) { index in
        let by = index * block
        var sums = [0, 0, 0, 0]
        do {
            for bx in stride(from: 0, to: w, by: block) {
                let ex = min(w, bx + block), ey = min(h, by + block)
                sums[0] = 0; sums[1] = 0; sums[2] = 0; sums[3] = 0
                for y in by..<ey {
                    for x in bx..<ex {
                        let i = (y * w + x) * 4
                        for c in 0..<4 { sums[c] += Int(p[i + c]) }
                    }
                }
                let n = (ex - bx) * (ey - by)
                for y in by..<ey {
                    for x in bx..<ex {
                        let i = (y * w + x) * 4
                        for c in 0..<4 { p[i + c] = UInt8(sums[c] / n) }
                    }
                }
            }
        }
        }
    }

    private static func convolved(_ source: PhotoRaster, emboss: Bool, strength: Double) -> PhotoRaster {
        var out = source
        let w = source.width, h = source.height
        let k = Int(strength * 64)
        source.pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                convolve(src.baseAddress!, dst.baseAddress!, w, h, emboss, k)
            }
        }
        return out
    }

    private static func convolve(_ src: UnsafePointer<UInt8>, _ dst: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ emboss: Bool, _ k: Int) {
        guard w > 2, h > 2 else { return }
        let row = w * 4
        PhotoMath.rows(1..<(h - 1)) { band in
        for y in band {
            for x in 1..<(w - 1) {
                let i = y * row + x * 4
                let a = Int(src[i + 3])
                if a == 0 { continue }
                for c in 0..<3 {
                    let j = i + c
                    let v: Int
                    if emboss {
                        let diff = Int(src[j + row + 4]) - Int(src[j - row - 4])
                        v = 128 + diff * k / 64
                        dst[j] = UInt8(PhotoMath.mul(PhotoMath.clampByte(v), a))
                    } else {
                        let gx = Int(src[j + 4]) - Int(src[j - 4])
                        let gy = Int(src[j + row]) - Int(src[j - row])
                        v = (abs(gx) + abs(gy)) * k / 32
                        dst[j] = UInt8(min(a, v))
                    }
                }
            }
        }
        }
    }

    private static func vignetted(_ source: PhotoRaster, strength: Double, radius: Double) -> PhotoRaster {
        var out = source
        let w = source.width, h = source.height
        out.pixels.withUnsafeMutableBufferPointer { vignette($0.baseAddress!, w, h, strength, radius) }
        return out
    }

    private static func vignette(_ p: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int, _ strength: Double, _ radius: Double) {
        let cx = Double(w) / 2, cy = Double(h) / 2
        PhotoMath.rows(0..<h) { band in
        for y in band {
            let dy = (Double(y) - cy) / cy
            for x in 0..<w {
                let dx = (Double(x) - cx) / cx
                let d = (dx * dx + dy * dy).squareRoot() / 1.4142
                if d <= radius * 0.7 { continue }
                let t = PhotoMath.clamp((d - radius * 0.7) / max(0.05, 1 - radius * 0.7), 0, 1)
                let k = Int(255 * (1 - strength * t * t))
                let i = (y * w + x) * 4
                for c in 0..<3 { p[i + c] = UInt8(PhotoMath.mul(Int(p[i + c]), k)) }
            }
        }
        }
    }
}

#if canImport(Accelerate)
/// Vectorized versions of the slowest full-image operations.
enum PhotoVImage {
    private static func buffer(_ data: UnsafeMutableRawPointer, _ w: Int, _ h: Int) -> vImage_Buffer {
        vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
    }

    static func scale(_ source: PhotoRaster, into target: inout PhotoRaster) -> Bool {
        let sw = source.width, sh = source.height, tw = target.width, th = target.height
        return source.pixels.withUnsafeBufferPointer { src in
            target.pixels.withUnsafeMutableBufferPointer { dst in
                var a = buffer(UnsafeMutableRawPointer(mutating: src.baseAddress!), sw, sh)
                var b = buffer(UnsafeMutableRawPointer(dst.baseAddress!), tw, th)
                return vImageScale_ARGB8888(&a, &b, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
        }
    }

    static func blur(_ raster: inout PhotoRaster, radius: Int, passes: Int, horizontalOnly: Bool) -> Bool {
        let w = raster.width, h = raster.height
        let kernel = UInt32(radius * 2 + 1)
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: raster.pixels.count, alignment: 64)
        defer { scratch.deallocate() }
        return raster.pixels.withUnsafeMutableBufferPointer { p in
            var a = buffer(UnsafeMutableRawPointer(p.baseAddress!), w, h)
            var b = buffer(scratch, w, h)
            var background: [UInt8] = [0, 0, 0, 0]
            for pass in 0..<passes {
                let result = pass % 2 == 0
                    ? vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, horizontalOnly ? 1 : kernel, kernel, &background, vImage_Flags(kvImageEdgeExtend))
                    : vImageBoxConvolve_ARGB8888(&b, &a, nil, 0, 0, horizontalOnly ? 1 : kernel, kernel, &background, vImage_Flags(kvImageEdgeExtend))
                if result != kvImageNoError { return false }
            }
            if passes % 2 == 1 {
                UnsafeMutableRawPointer(p.baseAddress!).copyMemory(from: scratch, byteCount: w * h * 4)
            }
            return true
        }
    }
}
#endif
