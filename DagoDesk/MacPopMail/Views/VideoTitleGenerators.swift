import Foundation

/// Drag payload prefix for a Titles or Generators browser item.
enum VideoGeneratedDrag {
    static let prefix = "dagodesk-generated:"

    static func payload(for itemID: String) -> String {
        prefix + itemID
    }

    static func itemID(from payload: String) -> String? {
        guard payload.hasPrefix(prefix) else { return nil }
        let id = String(payload.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}

/// Saved drawing instructions for one title or generator clip.
struct VideoGeneratedSpec: Equatable, Codable {
    enum Kind: String, Codable {
        case title
        case generator
    }

    var kind: Kind
    var itemID: String
    var text: String
    var secondaryText: String

    var isTitle: Bool { kind == .title }
}

struct VideoLibraryItem: Identifiable, Equatable {
    var id: String
    var name: String
    var category: String
    var kind: VideoGeneratedSpec.Kind
    var defaultText: String
    var defaultSecondary: String
    var animated: Bool

    var dragPayload: String { VideoGeneratedDrag.payload(for: id) }

    func makeSpec() -> VideoGeneratedSpec {
        VideoGeneratedSpec(
            kind: kind,
            itemID: id,
            text: defaultText,
            secondaryText: defaultSecondary
        )
    }
}

struct VideoLibraryCategory: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: VideoGeneratedSpec.Kind
    var items: [VideoLibraryItem]
}

/// Titles and generators DagoDesk draws itself. Designs are original, not copied from another editor.
enum VideoTitleGeneratorCatalog {
    static let movieDuration: TimeInterval = 8
    static let framesPerSecond: Int32 = 15
    static let renderSize = CGSize(width: 1280, height: 720)

    static let titleCategories: [VideoLibraryCategory] = [
        category("3D", kind: .title, items: [
            item("title.3d.block", "Block Title", "3D", .title, "Title", "", animated: false)
        ]),
        category("3D Cinematic", kind: .title, items: [
            item("title.3d-cinematic.wide", "Wide Card", "3D Cinematic", .title, "Title", "", animated: false)
        ]),
        category("360°", kind: .title, items: [
            item("title.360.ring", "Ring Title", "360°", .title, "Title", "", animated: false)
        ]),
        category("Basic Text", kind: .title, items: [
            item("title.basic.center", "Center Text", "Basic Text", .title, "Title", "", animated: false)
        ]),
        category("Build In/Out", kind: .title, items: [
            item("title.build.fade", "Fade Build", "Build In/Out", .title, "Title", "", animated: true)
        ]),
        category("Bumper/Opener", kind: .title, items: [
            item("title.bumper.opener", "Opener", "Bumper/Opener", .title, "DAGODESK", "A DagoDesk film", animated: true)
        ]),
        category("Credits", kind: .title, items: [
            item("title.credits.roll", "Credit Roll", "Credits", .title, "Directed by\nDagoDesk\nEdited by\nDagoDesk", "", animated: true)
        ]),
        category("Dynamic Titles", kind: .title, items: [
            item("title.dynamic.slide", "Slide Title", "Dynamic Titles", .title, "Title", "", animated: true)
        ]),
        category("Elements", kind: .title, items: [
            item("title.elements.bar", "Bar Title", "Elements", .title, "Title", "", animated: false)
        ]),
        category("Essential Titles", kind: .title, items: [
            item("title.essential.clean", "Clean Title", "Essential Titles", .title, "Title", "", animated: false)
        ]),
        category("Lower Thirds", kind: .title, items: [
            item("title.lower-third.name", "Name Plate", "Lower Thirds", .title, "Name", "Role", animated: false)
        ]),
        category("Social", kind: .title, items: [
            item("title.social.handle", "Handle Card", "Social", .title, "@dagodesk", "Watch now", animated: false)
        ]),
        category("Subtitles", kind: .title, items: [
            item("title.subtitles.caption", "Caption", "Subtitles", .title, "Subtitle", "", animated: false)
        ])
    ]

    static let generatorCategories: [VideoLibraryCategory] = [
        category("360°", kind: .generator, items: [
            item("generator.360.horizon", "Horizon Wrap", "360°", .generator, "", "", animated: false)
        ]),
        category("Backgrounds", kind: .generator, items: [
            item("generator.backgrounds.dusk", "Dusk Wash", "Backgrounds", .generator, "", "", animated: false)
        ]),
        category("Dynamic Backgrounds", kind: .generator, items: [
            item("generator.dynamic.drift", "Drifting Lights", "Dynamic Backgrounds", .generator, "", "", animated: true)
        ]),
        category("Elements", kind: .generator, items: [
            item("generator.elements.marks", "Corner Marks", "Elements", .generator, "", "", animated: false)
        ]),
        category("Essential", kind: .generator, items: [
            item("generator.essential.slate", "Soft Slate", "Essential", .generator, "", "", animated: false)
        ]),
        category("Objects", kind: .generator, items: [
            item("generator.objects.disc", "Round Object", "Objects", .generator, "", "", animated: false)
        ]),
        category("Pattern Backgrounds", kind: .generator, items: [
            item("generator.pattern.grid", "Line Grid", "Pattern Backgrounds", .generator, "", "", animated: false)
        ]),
        category("Solids", kind: .generator, items: [
            item("generator.solids.navy", "Navy Solid", "Solids", .generator, "", "", animated: false)
        ]),
        category("Textures", kind: .generator, items: [
            item("generator.textures.grain", "Paper Grain", "Textures", .generator, "", "", animated: false)
        ])
    ]

    static var allItems: [VideoLibraryItem] {
        (titleCategories + generatorCategories).flatMap(\.items)
    }

    static func item(id: String) -> VideoLibraryItem? {
        allItems.first { $0.id == id }
    }

    private static func category(
        _ name: String,
        kind: VideoGeneratedSpec.Kind,
        items: [VideoLibraryItem]
    ) -> VideoLibraryCategory {
        VideoLibraryCategory(id: "\(kind.rawValue).\(name)", name: name, kind: kind, items: items)
    }

    private static func item(
        _ id: String,
        _ name: String,
        _ category: String,
        _ kind: VideoGeneratedSpec.Kind,
        _ text: String,
        _ secondary: String,
        animated: Bool
    ) -> VideoLibraryItem {
        VideoLibraryItem(
            id: id,
            name: name,
            category: category,
            kind: kind,
            defaultText: text,
            defaultSecondary: secondary,
            animated: animated
        )
    }
}
