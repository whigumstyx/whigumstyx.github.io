import Foundation

/// One emulator on the Altirra page. Atari stays the 800XL, and Nintendo stays the NES.
enum EmulatorSystem: String, CaseIterable, Identifiable {
    case atari
    case atari2600
    case atari5200
    case atari7800
    case atariLynx
    case colecoVision
    case gameBoy
    case gameBoyAdvance
    case intellivision
    case nintendo
    case nintendo64
    case nintendoDS
    case segaGenesis
    case playStation
    case superNintendo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .atari: return "Atari"
        case .atari2600: return "Atari 2600"
        case .atari5200: return "Atari 5200"
        case .atari7800: return "Atari 7800"
        case .atariLynx: return "Atari Lynx"
        case .colecoVision: return "ColecoVision"
        case .gameBoy: return "Game Boy"
        case .gameBoyAdvance: return "Game Boy Advance"
        case .intellivision: return "Intellivision"
        case .nintendo: return "Nintendo"
        case .nintendo64: return "Nintendo 64"
        case .nintendoDS: return "Nintendo DS"
        case .segaGenesis: return "Sega Genesis"
        case .playStation: return "Sony PlayStation"
        case .superNintendo: return "Super Nintendo"
        }
    }

    var subtitle: String {
        switch self {
        case .atari: return "800XL"
        case .nintendo: return "NES"
        default: return title
        }
    }

    var systemImage: String {
        switch self {
        case .atari: return "desktopcomputer"
        default: return "gamecontroller"
        }
    }

    /// Existing Atari and Nintendo tabs keep their own pages.
    var usesSharedConsolePage: Bool {
        self != .atari && self != .nintendo
    }

    var filesKind: OfficeFilesKind {
        switch self {
        case .atari: return .atari
        case .nintendo: return .nintendo
        case .atari2600: return .atari2600
        case .atari5200: return .atari5200
        case .atari7800: return .atari7800
        case .atariLynx: return .atariLynx
        case .colecoVision: return .colecoVision
        case .gameBoy: return .gameBoy
        case .gameBoyAdvance: return .gameBoyAdvance
        case .intellivision: return .intellivision
        case .nintendo64: return .nintendo64
        case .nintendoDS: return .nintendoDS
        case .segaGenesis: return .segaGenesis
        case .playStation: return .playStation
        case .superNintendo: return .superNintendo
        }
    }

    var filesPage: OfficeFilesPage {
        OfficeFilesPage(kind: filesKind)
    }

    var gamepadSystem: EmulatorGamepadSystem {
        EmulatorGamepadSystem(rawValue: rawValue) ?? .nintendo
    }

    /// EmulatorJS system or core name. Genesis uses BlastEm instead.
    var emulatorCore: String {
        switch self {
        case .atari2600: return "stella2014"
        case .atari5200: return "a5200"
        case .atari7800: return "prosystem"
        case .atariLynx: return "handy"
        case .colecoVision: return "gearcoleco"
        case .gameBoy: return "gambatte"
        case .gameBoyAdvance: return "mgba"
        case .intellivision: return "freeintv"
        case .nintendo64: return "mupen64plus_next"
        case .nintendoDS: return "melonds"
        case .segaGenesis: return "blastem"
        case .playStation: return "pcsx_rearmed"
        case .superNintendo: return "bsnes"
        case .atari, .nintendo: return ""
        }
    }

    var gameExtensions: Set<String> {
        switch self {
        case .atari, .nintendo:
            return []
        case .atari2600:
            return ["a26", "bin", "rom"]
        case .atari5200:
            return ["a52", "bin", "rom"]
        case .atari7800:
            return ["a78", "bin", "rom"]
        case .atariLynx:
            return ["lnx", "lyx", "o"]
        case .colecoVision:
            return ["col", "cv", "bin", "rom"]
        case .gameBoy:
            return ["gb", "gbc", "dmg"]
        case .gameBoyAdvance:
            return ["gba", "agb"]
        case .intellivision:
            return ["int", "bin", "rom"]
        case .nintendo64:
            return ["n64", "v64", "z64", "bin"]
        case .nintendoDS:
            return ["nds", "dsi", "ids"]
        case .segaGenesis:
            return ["md", "gen", "smd", "bin", "mdx"]
        case .playStation:
            return ["bin", "cue", "img", "iso", "pbp", "chd", "mdf"]
        case .superNintendo:
            return ["smc", "sfc", "swc", "fig", "bs"]
        }
    }

    var maxGameBytes: Int {
        switch self {
        case .playStation: return 800 * 1024 * 1024
        case .nintendoDS: return 512 * 1024 * 1024
        case .nintendo64: return 64 * 1024 * 1024
        default: return 64 * 1024 * 1024
        }
    }

    /// True when a game cannot start until the user supplies a BIOS they already have.
    var requiresBIOS: Bool {
        switch self {
        case .atariLynx, .colecoVision, .intellivision, .playStation:
            return true
        default:
            return false
        }
    }

    var biosPrompt: String {
        switch self {
        case .atariLynx:
            return "Choose the Atari Lynx boot ROM you already have (lynxboot.img)."
        case .colecoVision:
            return "Choose the ColecoVision BIOS you already have (colecovision.rom)."
        case .intellivision:
            return "Choose the Intellivision BIOS files you already have (exec.bin and grom.bin), or a zip that holds both."
        case .playStation:
            return "Choose the PlayStation BIOS you already have."
        default:
            return ""
        }
    }

    var biosFileNames: [String] {
        switch self {
        case .atariLynx: return ["lynxboot.img"]
        case .colecoVision: return ["colecovision.rom", "coleco.rom"]
        case .intellivision: return ["exec.bin", "grom.bin"]
        case .playStation:
            return ["scph5500.bin", "scph5501.bin", "scph5502.bin", "scph1001.bin", "scph7001.bin", "scph101.bin", "psxonpsp660.bin"]
        default: return []
        }
    }
}

extension OfficeFilesKind {
    var isGameLibrary: Bool {
        gameSystem != nil
    }

    var gameSystem: EmulatorSystem? {
        EmulatorSystem.allCases.first { $0.filesKind == self }
    }
}

/// BIOS files the user chose. Nothing is downloaded, and no BIOS is bundled.
enum ConsoleBIOSStore {
    static func directory(for system: EmulatorSystem) -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = root.appendingPathComponent("DagoDesk/ConsoleBIOS/\(system.rawValue)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func storedFiles(for system: EmulatorSystem) -> [URL] {
        let folder = directory(for: system)
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func isReady(_ system: EmulatorSystem) -> Bool {
        guard system.requiresBIOS else { return true }
        let names = Set(storedFiles(for: system).map { $0.lastPathComponent.lowercased() })
        switch system {
        case .intellivision:
            if names.contains("bios.zip") { return true }
            return names.contains("exec.bin") && names.contains("grom.bin")
        case .atariLynx:
            return names.contains("lynxboot.img") || !names.isEmpty
        case .colecoVision:
            return names.contains("colecovision.rom") || names.contains("coleco.rom") || !names.isEmpty
        case .playStation:
            return !names.isEmpty
        default:
            return true
        }
    }

    static func save(urls: [URL], for system: EmulatorSystem) throws {
        let folder = directory(for: system)
        if let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for url in existing {
                try? FileManager.default.removeItem(at: url)
            }
        }
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
        }
        if system == .intellivision {
            try packIntellivisionIfNeeded(in: folder)
        }
    }

    /// EmulatorJS accepts one BIOS URL, so two Intellivision files are stored as a zip as well.
    private static func packIntellivisionIfNeeded(in folder: URL) throws {
        let exec = folder.appendingPathComponent("exec.bin")
        let grom = folder.appendingPathComponent("grom.bin")
        let files = storedFiles(in: folder)
        let execURL = files.first { $0.lastPathComponent.lowercased() == "exec.bin" } ?? (FileManager.default.fileExists(atPath: exec.path) ? exec : nil)
        let gromURL = files.first { $0.lastPathComponent.lowercased() == "grom.bin" } ?? (FileManager.default.fileExists(atPath: grom.path) ? grom : nil)
        guard let execURL, let gromURL else { return }
        let zip = folder.appendingPathComponent("bios.zip")
        try StoredZip.write(files: [
            ("exec.bin", try Data(contentsOf: execURL)),
            ("grom.bin", try Data(contentsOf: gromURL))
        ], to: zip)
    }

    private static func storedFiles(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// File the emulator page should load as the BIOS.
    static func servedBIOS(for system: EmulatorSystem) -> URL? {
        let files = storedFiles(for: system)
        if system == .intellivision {
            if let zip = files.first(where: { $0.lastPathComponent.lowercased() == "bios.zip" }) {
                return zip
            }
        }
        return files.first
    }
}

/// Uncompressed ZIP writer for the two Intellivision BIOS files.
enum StoredZip {
    static func write(files: [(String, Data)], to url: URL) throws {
        var output = Data()
        var central = Data()
        var offset: UInt32 = 0
        for (name, payload) in files {
            let nameData = Data(name.utf8)
            let crc = crc32(payload)
            var local = Data()
            local.append(contentsOf: [0x50, 0x4b, 0x03, 0x04])
            local.append(contentsOf: u16(20))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u16(0))
            local.append(contentsOf: u32(crc))
            local.append(contentsOf: u32(UInt32(payload.count)))
            local.append(contentsOf: u32(UInt32(payload.count)))
            local.append(contentsOf: u16(UInt16(nameData.count)))
            local.append(contentsOf: u16(0))
            local.append(nameData)
            local.append(payload)
            output.append(local)

            var entry = Data()
            entry.append(contentsOf: [0x50, 0x4b, 0x01, 0x02])
            entry.append(contentsOf: u16(20))
            entry.append(contentsOf: u16(20))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u32(crc))
            entry.append(contentsOf: u32(UInt32(payload.count)))
            entry.append(contentsOf: u32(UInt32(payload.count)))
            entry.append(contentsOf: u16(UInt16(nameData.count)))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u16(0))
            entry.append(contentsOf: u32(0))
            entry.append(contentsOf: u32(offset))
            entry.append(nameData)
            central.append(entry)
            offset += UInt32(local.count)
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        output.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        output.append(contentsOf: u16(0))
        output.append(contentsOf: u16(0))
        output.append(contentsOf: u16(UInt16(files.count)))
        output.append(contentsOf: u16(UInt16(files.count)))
        output.append(contentsOf: u32(UInt32(central.count)))
        output.append(contentsOf: u32(centralOffset))
        output.append(contentsOf: u16(0))
        try output.write(to: url)
    }

    private static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xff), UInt8(value >> 8)]
    }

    private static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8(value >> 24)]
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1
            }
        }
        return crc ^ 0xffffffff
    }
}
