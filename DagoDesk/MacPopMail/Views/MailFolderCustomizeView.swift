import AppKit
import SwiftUI

enum MailFolderGlyphKind {
    case local
    case favorite
}

/// Draws a local mail folder with its saved color and optional icon.
struct MailFolderGlyph: View {
    let isOpen: Bool
    let showsDisclosure: Bool
    var iconName: String? = nil
    var colorHex: String? = nil
    var kind: MailFolderGlyphKind = .local
    var height: CGFloat = 16

    var body: some View {
        Group {
            if let nsImage = glyphImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: height)
                    .mask(alignment: .leading) {
                        if kind == .favorite {
                            Rectangle().fill(Color.black)
                        } else {
                            MailFolderArrowMask(showsDisclosure: showsDisclosure)
                        }
                    }
            } else {
                Image(systemName: isOpen ? "folder.fill" : "folder")
                    .font(.system(size: height * 0.85))
                    .foregroundStyle(MailFolderColor.color(from: colorHex) ?? Color(red: 0, green: 0.47, blue: 1))
            }
        }
        .frame(minWidth: kind == .favorite ? height * 1.35 : height * 2.25, alignment: .leading)
    }

    private var glyphImage: NSImage? {
        switch kind {
        case .local:
            return MailFolderArtwork.image(isOpen: isOpen, colorHex: colorHex, iconName: iconName)
        case .favorite:
            return MailFavoriteFolderArtwork.image(isOpen: isOpen, colorHex: colorHex, iconName: iconName)
        }
    }
}

/// Covers the leading disclosure arrow in the mail-folder artwork and leaves the folder glyph.
struct MailFolderArrowMask: View {
    let showsDisclosure: Bool

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Rectangle()
                    .fill(showsDisclosure ? Color.black : Color.clear)
                    .frame(width: geo.size.width * Self.arrowFraction)
                Rectangle()
                    .fill(Color.black)
            }
        }
    }

    /// Closed and open artwork both keep the arrow in the leading quarter of the image.
    private static let arrowFraction: CGFloat = 0.28
}

enum MailFolderColor {
    static let presets: [(name: String, hex: String)] = [
        ("Red", "#E24B4A"),
        ("Orange", "#F08A24"),
        ("Yellow", "#E0B400"),
        ("Green", "#34A853"),
        ("Teal", "#1AA6A6"),
        ("Blue", "#0079FF"),
        ("Purple", "#8E5AD7"),
        ("Pink", "#E35D9A"),
        ("Gray", "#8E8E93")
    ]

    static func color(from hex: String?) -> Color? {
        guard let hex, let nsColor = nsColor(from: hex) else { return nil }
        return Color(nsColor: nsColor)
    }

    static func nsColor(from hex: String) -> NSColor? {
        var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        let red = CGFloat((value >> 16) & 0xFF) / 255
        let green = CGFloat((value >> 8) & 0xFF) / 255
        let blue = CGFloat(value & 0xFF) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    static func hex(from color: Color) -> String? {
        let nsColor = NSColor(color)
        guard let converted = nsColor.usingColorSpace(.sRGB) else { return nil }
        let red = Int((converted.redComponent * 255).rounded())
        let green = Int((converted.greenComponent * 255).rounded())
        let blue = Int((converted.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

enum MailFolderArtwork {
    private static var cache: [String: NSImage] = [:]

    static func image(isOpen: Bool, colorHex: String?, iconName: String? = nil) -> NSImage? {
        let asset = isOpen ? "MailFolderOpen" : "MailFolderClosed"
        return composedImage(baseName: asset, isOpen: isOpen, colorHex: colorHex, iconName: iconName, cache: &cache)
    }

    fileprivate static func composedImage(
        baseName: String,
        isOpen: Bool,
        colorHex: String?,
        iconName: String?,
        cache: inout [String: NSImage]
    ) -> NSImage? {
        guard let base = NSImage(named: baseName) else { return nil }
        let color = colorHex.flatMap(MailFolderColor.nsColor(from:))
        let symbol = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasIcon = symbol?.isEmpty == false
        if color == nil && !hasIcon { return base }

        let key = "\(baseName)|\(colorHex?.uppercased() ?? "")|\(symbol ?? "")"
        if let cached = cache[key] { return cached }

        var drawn = base
        if let color {
            let style: MailFolderRecolorStyle
            if baseName.contains("Favorite") {
                style = isOpen ? .favoriteOpen : .favoriteClosed
            } else {
                style = isOpen ? .localOpen : .localClosed
            }
            drawn = MailFolderRecolor.recolor(base, to: color, style: style) ?? base
        }
        if let symbol, hasIcon {
            drawn = stamp(symbol, onto: drawn) ?? drawn
        }
        cache[key] = drawn
        return drawn
    }

    /// Draws the chosen icon on the front of the folder, centered on the folder body.
    private static func stamp(_ symbolName: String, onto folder: NSImage) -> NSImage? {
        let size = folder.size
        guard size.width > 1, size.height > 1 else { return folder }
        let pointSize = max(7, size.height * 0.48)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return folder
        }

        let output = NSImage(size: size, flipped: false) { _ in
            folder.draw(
                in: NSRect(origin: .zero, size: size),
                from: .zero,
                operation: .sourceOver,
                fraction: 1
            )

            // The disclosure arrow stays on the left. The icon sits on the folder face.
            let bodyMinX = size.width * 0.36
            let body = NSRect(x: bodyMinX, y: 0, width: size.width - bodyMinX, height: size.height)
            var iconSize = symbol.size
            let maxSide = min(body.width * 0.58, body.height * 0.56)
            let scale = min(maxSide / max(iconSize.width, 1), maxSide / max(iconSize.height, 1), 1.4)
            iconSize = NSSize(width: iconSize.width * scale, height: iconSize.height * scale)
            let iconRect = NSRect(
                x: body.midX - iconSize.width / 2,
                y: body.midY - iconSize.height / 2 - size.height * 0.05,
                width: iconSize.width,
                height: iconSize.height
            )

            if let shadow = tinted(symbol, color: NSColor.black.withAlphaComponent(0.38)) {
                shadow.draw(
                    in: iconRect.offsetBy(dx: 0, dy: -0.35),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
            }
            if let white = tinted(symbol, color: .white) {
                white.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        output.isTemplate = false
        return output
    }

    private static func tinted(_ symbol: NSImage, color: NSColor) -> NSImage? {
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }

}

enum MailFavoriteFolderArtwork {
    private static var cache: [String: NSImage] = [:]

    static func image(isOpen: Bool, colorHex: String?, iconName: String? = nil) -> NSImage? {
        let asset = isOpen ? "MailFavoriteFolderOpen" : "MailFavoriteFolderClosed"
        return MailFolderArtwork.composedImage(
            baseName: asset,
            isOpen: isOpen,
            colorHex: colorHex,
            iconName: iconName,
            cache: &cache
        )
    }
}

enum MailFolderRecolorStyle {
    case localClosed
    case localOpen
    case favoriteClosed
    case favoriteOpen
}

/// Keeps darker tab / back regions visible for any chosen folder color.
enum MailFolderRecolor {
    static func recolor(_ image: NSImage, to color: NSColor, style: MailFolderRecolorStyle = .localClosed) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = source.width
        let height = source.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let target = color.usingColorSpace(.sRGB) else { return nil }
        var targetHue: CGFloat = 0
        var targetSaturation: CGFloat = 0
        var targetBrightness: CGFloat = 0
        var targetAlpha: CGFloat = 0
        target.getHue(&targetHue, saturation: &targetSaturation, brightness: &targetBrightness, alpha: &targetAlpha)

        var samples: [CGFloat] = []
        samples.reserveCapacity(width * height / 4)
        for index in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
            let alpha = pixels[index + 3]
            guard alpha > 12 else { continue }
            let scale = CGFloat(alpha) / 255
            let red = min(1, CGFloat(pixels[index]) / 255 / max(scale, 0.01))
            let green = min(1, CGFloat(pixels[index + 1]) / 255 / max(scale, 0.01))
            let blue = min(1, CGFloat(pixels[index + 2]) / 255 / max(scale, 0.01))
            if red > 0.72, green > 0.72, blue > 0.72, max(red, green, blue) - min(red, green, blue) < 0.12 {
                continue
            }
            samples.append(max(red, green, blue))
        }
        guard !samples.isEmpty else { return nil }
        samples.sort()
        let low = samples[max(0, samples.count / 8)]
        let high = samples[min(samples.count - 1, samples.count * 7 / 8)]
        let spread = max(high - low, 0.10)

        let bodyOut = min(1, max(targetBrightness, targetBrightness < 0.38 ? 0.58 : max(targetBrightness, 0.74)))
        let accentOut = max(0.22, bodyOut - 0.30)
        let shadeSpread = max(bodyOut - accentOut, 0.30)
        let achromatic = targetSaturation < 0.12

        for y in 0 ..< height {
            for x in 0 ..< width {
                let index = (y * width + x) * bytesPerPixel
                let alpha = pixels[index + 3]
                guard alpha > 12 else {
                    pixels[index] = 0
                    pixels[index + 1] = 0
                    pixels[index + 2] = 0
                    pixels[index + 3] = 0
                    continue
                }
                let scale = CGFloat(alpha) / 255
                let red = min(1, CGFloat(pixels[index]) / 255 / max(scale, 0.01))
                let green = min(1, CGFloat(pixels[index + 1]) / 255 / max(scale, 0.01))
                let blue = min(1, CGFloat(pixels[index + 2]) / 255 / max(scale, 0.01))
                if red > 0.72, green > 0.72, blue > 0.72, max(red, green, blue) - min(red, green, blue) < 0.12 {
                    pixels[index] = 0
                    pixels[index + 1] = 0
                    pixels[index + 2] = 0
                    pixels[index + 3] = 0
                    continue
                }
                let brightness = max(red, green, blue)
                let xFrac = CGFloat(x) / CGFloat(max(width - 1, 1))
                let yFrac = CGFloat(y) / CGFloat(max(height - 1, 1))
                let isAccent: Bool
                switch style {
                case .favoriteClosed:
                    isAccent = yFrac < 0.52 && xFrac < 0.58
                case .favoriteOpen:
                    isAccent = xFrac < 0.40
                case .localClosed, .localOpen:
                    isAccent = false
                }
                let outBrightness: CGFloat
                if style == .localClosed || style == .localOpen {
                    let normalized = max(0, min(1, (brightness - low) / spread))
                    outBrightness = isAccent
                        ? accentOut
                        : accentOut + normalized * shadeSpread
                } else {
                    outBrightness = isAccent ? accentOut : bodyOut
                }
                let recolored: NSColor
                if achromatic {
                    recolored = NSColor(srgbRed: outBrightness, green: outBrightness, blue: outBrightness, alpha: scale)
                } else {
                    let saturation = max(targetSaturation, targetBrightness < 0.22 ? 0.46 : targetSaturation)
                    recolored = NSColor(
                        hue: targetHue,
                        saturation: saturation,
                        brightness: outBrightness,
                        alpha: scale
                    )
                }
                var outRed: CGFloat = 0
                var outGreen: CGFloat = 0
                var outBlue: CGFloat = 0
                var outAlpha: CGFloat = 0
                guard let channel = recolored.usingColorSpace(.sRGB) else { continue }
                channel.getRed(&outRed, green: &outGreen, blue: &outBlue, alpha: &outAlpha)
                pixels[index] = UInt8((outRed * outAlpha * 255).rounded())
                pixels[index + 1] = UInt8((outGreen * outAlpha * 255).rounded())
                pixels[index + 2] = UInt8((outBlue * outAlpha * 255).rounded())
                pixels[index + 3] = alpha
            }
        }

        guard let output = context.makeImage() else { return nil }
        let tinted = NSImage(cgImage: output, size: image.size)
        tinted.isTemplate = false
        return tinted
    }
}

struct MailFolderIconChoice: Identifiable, Hashable {
    var id: String { symbol }
    let symbol: String
    let name: String
}

struct MailFolderIconGroup: Identifiable {
    var id: String { title }
    let title: String
    let icons: [MailFolderIconChoice]
}

enum MailFolderIconCatalog {
    static let groups: [MailFolderIconGroup] = [
        MailFolderIconGroup(title: "People", icons: [
            MailFolderIconChoice(symbol: "person", name: "Person"),
            MailFolderIconChoice(symbol: "person.2", name: "People"),
            MailFolderIconChoice(symbol: "person.3", name: "Group"),
            MailFolderIconChoice(symbol: "figure.stand", name: "Figure"),
            MailFolderIconChoice(symbol: "heart", name: "Heart"),
            MailFolderIconChoice(symbol: "hand.raised", name: "Hand"),
            MailFolderIconChoice(symbol: "face.smiling", name: "Smile"),
            MailFolderIconChoice(symbol: "brain.head.profile", name: "Mind")
        ]),
        MailFolderIconGroup(title: "Animals & Nature", icons: [
            MailFolderIconChoice(symbol: "pawprint", name: "Paw"),
            MailFolderIconChoice(symbol: "hare", name: "Hare"),
            MailFolderIconChoice(symbol: "tortoise", name: "Tortoise"),
            MailFolderIconChoice(symbol: "bird", name: "Bird"),
            MailFolderIconChoice(symbol: "fish", name: "Fish"),
            MailFolderIconChoice(symbol: "leaf", name: "Leaf"),
            MailFolderIconChoice(symbol: "tree", name: "Tree"),
            MailFolderIconChoice(symbol: "flame", name: "Flame"),
            MailFolderIconChoice(symbol: "drop", name: "Drop"),
            MailFolderIconChoice(symbol: "snowflake", name: "Snow"),
            MailFolderIconChoice(symbol: "moon.stars", name: "Night"),
            MailFolderIconChoice(symbol: "sun.max", name: "Sun")
        ]),
        MailFolderIconGroup(title: "Food & Drink", icons: [
            MailFolderIconChoice(symbol: "fork.knife", name: "Meal"),
            MailFolderIconChoice(symbol: "cup.and.saucer", name: "Coffee"),
            MailFolderIconChoice(symbol: "wineglass", name: "Wine"),
            MailFolderIconChoice(symbol: "birthday.cake", name: "Cake"),
            MailFolderIconChoice(symbol: "carrot", name: "Carrot"),
            MailFolderIconChoice(symbol: "takeoutbag.and.cup.and.straw", name: "Takeout")
        ]),
        MailFolderIconGroup(title: "Activity", icons: [
            MailFolderIconChoice(symbol: "sportscourt", name: "Sports"),
            MailFolderIconChoice(symbol: "figure.run", name: "Run"),
            MailFolderIconChoice(symbol: "bicycle", name: "Bicycle"),
            MailFolderIconChoice(symbol: "dumbbell", name: "Fitness"),
            MailFolderIconChoice(symbol: "gamecontroller", name: "Games"),
            MailFolderIconChoice(symbol: "music.note", name: "Music"),
            MailFolderIconChoice(symbol: "theatermasks", name: "Theater"),
            MailFolderIconChoice(symbol: "paintpalette", name: "Art")
        ]),
        MailFolderIconGroup(title: "Travel & Places", icons: [
            MailFolderIconChoice(symbol: "house", name: "Home"),
            MailFolderIconChoice(symbol: "building.2", name: "Building"),
            MailFolderIconChoice(symbol: "car", name: "Car"),
            MailFolderIconChoice(symbol: "airplane", name: "Airplane"),
            MailFolderIconChoice(symbol: "tram", name: "Tram"),
            MailFolderIconChoice(symbol: "ferry", name: "Ferry"),
            MailFolderIconChoice(symbol: "map", name: "Map"),
            MailFolderIconChoice(symbol: "globe", name: "Globe")
        ]),
        MailFolderIconGroup(title: "Objects", icons: [
            MailFolderIconChoice(symbol: "folder", name: "Folder"),
            MailFolderIconChoice(symbol: "tray", name: "Tray"),
            MailFolderIconChoice(symbol: "envelope", name: "Mail"),
            MailFolderIconChoice(symbol: "paperclip", name: "Clip"),
            MailFolderIconChoice(symbol: "doc", name: "Document"),
            MailFolderIconChoice(symbol: "book", name: "Book"),
            MailFolderIconChoice(symbol: "bookmark", name: "Bookmark"),
            MailFolderIconChoice(symbol: "briefcase", name: "Work"),
            MailFolderIconChoice(symbol: "cart", name: "Cart"),
            MailFolderIconChoice(symbol: "creditcard", name: "Card"),
            MailFolderIconChoice(symbol: "gift", name: "Gift"),
            MailFolderIconChoice(symbol: "camera", name: "Camera"),
            MailFolderIconChoice(symbol: "photo", name: "Photo"),
            MailFolderIconChoice(symbol: "film", name: "Film"),
            MailFolderIconChoice(symbol: "headphones", name: "Audio"),
            MailFolderIconChoice(symbol: "calendar", name: "Calendar"),
            MailFolderIconChoice(symbol: "clock", name: "Clock"),
            MailFolderIconChoice(symbol: "bell", name: "Bell"),
            MailFolderIconChoice(symbol: "flag", name: "Flag"),
            MailFolderIconChoice(symbol: "tag", name: "Tag"),
            MailFolderIconChoice(symbol: "star", name: "Star"),
            MailFolderIconChoice(symbol: "lock", name: "Lock"),
            MailFolderIconChoice(symbol: "key", name: "Key"),
            MailFolderIconChoice(symbol: "wrench.and.screwdriver", name: "Tools")
        ]),
        MailFolderIconGroup(title: "Symbols", icons: [
            MailFolderIconChoice(symbol: "checkmark.circle", name: "Check"),
            MailFolderIconChoice(symbol: "exclamationmark.triangle", name: "Alert"),
            MailFolderIconChoice(symbol: "questionmark.circle", name: "Question"),
            MailFolderIconChoice(symbol: "info.circle", name: "Info"),
            MailFolderIconChoice(symbol: "plus.circle", name: "Plus"),
            MailFolderIconChoice(symbol: "minus.circle", name: "Minus"),
            MailFolderIconChoice(symbol: "lightbulb", name: "Idea"),
            MailFolderIconChoice(symbol: "bolt", name: "Bolt")
        ])
    ]
}

/// Panel for a local folder’s icon and color.
struct MailFolderCustomizeView: View {
    @EnvironmentObject private var store: MailStore
    var folderID: UUID?
    var favoriteFolderID: UUID?
    var onDone: () -> Void

    @State private var customColor = Color(red: 0, green: 0.47, blue: 1)
    @State private var colorPickerReady = false
    @State private var saveError: String?

    private var customFolder: CustomMailFolder? {
        guard let folderID else { return nil }
        return store.customFolders.first(where: { $0.id == folderID })
    }

    private var favoriteFolder: FavoriteMailFolder? {
        guard let favoriteFolderID else { return nil }
        return store.favoriteFolders.first(where: { $0.id == favoriteFolderID })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let folder = customFolder {
                header(name: folder.name, iconName: folder.iconName, colorHex: folder.folderColor, isFavorite: false)
                colorRow(iconName: folder.iconName, colorHex: folder.folderColor)
                iconGrid(iconName: folder.iconName, colorHex: folder.folderColor)
            } else if let folder = favoriteFolder {
                header(name: folder.name, iconName: folder.iconName, colorHex: folder.folderColor, isFavorite: true)
                colorRow(iconName: folder.iconName, colorHex: folder.folderColor)
                iconGrid(iconName: folder.iconName, colorHex: folder.folderColor)
            } else {
                Text("That folder is no longer available.")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520, height: 560)
        .onAppear {
            let hex = customFolder?.folderColor ?? favoriteFolder?.folderColor
            if let hex, let color = MailFolderColor.color(from: hex) {
                customColor = color
            }
            colorPickerReady = true
        }
        .alert("Folder", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func header(name: String, iconName: String?, colorHex: String?, isFavorite: Bool) -> some View {
        HStack(spacing: 14) {
            MailFolderGlyph(
                isOpen: false,
                showsDisclosure: false,
                iconName: iconName,
                colorHex: colorHex,
                kind: isFavorite ? .favorite : .local,
                height: 56
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                Text(isFavorite
                     ? "Choose a color and an icon for this Favorite Folder."
                     : "Choose a color and an icon for this folder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func colorRow(iconName: String?, colorHex: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Color")
                .font(.headline)
            HStack(spacing: 8) {
                colorSwatch(
                    name: "Default",
                    selected: colorHex == nil,
                    fill: Color(red: 0, green: 0.47, blue: 1)
                ) {
                    apply(iconName: iconName, folderColor: nil)
                }

                ForEach(MailFolderColor.presets, id: \.hex) { preset in
                    colorSwatch(
                        name: preset.name,
                        selected: colorHex?.uppercased() == preset.hex,
                        fill: MailFolderColor.color(from: preset.hex) ?? .blue
                    ) {
                        apply(iconName: iconName, folderColor: preset.hex)
                    }
                }

                ColorPicker("Custom color", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .help("Custom color")
                    .onChange(of: customColor) { _, newValue in
                        guard colorPickerReady else { return }
                        guard let hex = MailFolderColor.hex(from: newValue) else { return }
                        apply(iconName: iconName, folderColor: hex)
                    }
            }
        }
    }

    private func colorSwatch(name: String, selected: Bool, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(fill)
                .frame(width: 22, height: 22)
                .overlay {
                    Circle()
                        .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.2), lineWidth: selected ? 2.5 : 1)
                }
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func iconGrid(iconName: String?, colorHex: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Icon")
                .font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    iconChoiceButton(
                        title: "Folder",
                        symbol: nil,
                        selected: iconName == nil
                    ) {
                        apply(iconName: nil, folderColor: colorHex)
                    }

                    ForEach(MailFolderIconCatalog.groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                                ForEach(group.icons) { choice in
                                    iconChoiceButton(
                                        title: choice.name,
                                        symbol: choice.symbol,
                                        selected: iconName == choice.symbol
                                    ) {
                                        apply(iconName: choice.symbol, folderColor: colorHex)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func iconChoiceButton(
        title: String,
        symbol: String?,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .frame(width: 18)
                } else {
                    Image(systemName: "folder")
                        .frame(width: 18)
                }
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func apply(iconName: String?, folderColor: String?) {
        do {
            if let folderID {
                try store.customizeFolder(folderID, iconName: iconName, folderColor: folderColor)
            } else if let favoriteFolderID {
                try store.customizeFavoriteFolder(favoriteFolderID, iconName: iconName, folderColor: folderColor)
            }
        } catch {
            saveError = error.localizedDescription
        }
    }
}
