import AppKit
import Foundation

/// Atari / cabinet titles GameWeaver worked on in this Grok Build games project.
struct GameWeaverGame: Identifiable, Hashable {
    let id: String
    let title: String
    /// Asset catalog image name (matches menu-art icons from the Games page).
    let iconName: String
    /// Short summary of what was built or updated in Grok Build.
    let workSummary: String
    let sitePath: String
    /// When true, the Games rail tries the desktop Java game before the website.
    var opensJavaGrove: Bool = false

    var siteURL: URL? {
        URL(string: "https://whigumstyx.github.io/\(sitePath)/")
    }

    static let atariCatalog: [GameWeaverGame] = [
        GameWeaverGame(
            id: "frogger",
            title: "Frogger",
            iconName: "frogger",
            workSummary: "New canvas remake — hop traffic, ride logs and turtles into five homes; timer, lives, score; keyboard and touch.",
            sitePath: "frogger"
        ),
        GameWeaverGame(
            id: "pengo",
            title: "Pengo",
            iconName: "pengo",
            workSummary: "New ice-maze remake — push blocks, crush Sno-Bees, diamond bonus; lives, score, rounds; keyboard and pad.",
            sitePath: "pengo"
        ),
        GameWeaverGame(
            id: "boulder-dash",
            title: "Boulder Dash",
            iconName: "boulder-dash",
            workSummary: "New cave digger — dirt, diamond quota, falling rocks, fireflies and butterflies, exit; four caves; keyboard and touch.",
            sitePath: "boulder-dash"
        ),
        GameWeaverGame(
            id: "jumpman",
            title: "Jumpman",
            iconName: "jumpman",
            workSummary: "New platform remake — six screens with run/jump, ladders and ropes, bombs and hazards; lives and score; keyboard and pad.",
            sitePath: "jumpman"
        ),
        GameWeaverGame(
            id: "space-invaders",
            title: "Space Invaders",
            iconName: "space-invaders",
            workSummary: "Updates to the existing arcade game — death sound, miss splat, floor chipping, fire sound balance, and a Menu/home button.",
            sitePath: "space-invaders"
        ),
    ]

    static let groveBlocks = GameWeaverGame(
        id: "grove-blocks",
        title: "DigginDago",
        iconName: "grove-blocks",
        workSummary: "DigginDago, a Java first-person grove — walk, fly, break and place blocks, craft, smelt, and store items. Opens the desktop game when Java is installed.",
        sitePath: "grove-blocks",
        opensJavaGrove: true
    )
}

/// Finds a JDK and the built Grove Blocks jar, then starts the desktop game.
enum GroveBlocksLaunch {
    static let website = URL(string: "https://whigumstyx.github.io/grove-blocks/")!

    @MainActor
    static func openFromGamesRail() {
        if launchJava() { return }
        if websitePublished() {
            DagoDeskLinkOpening.open(website)
            return
        }
        let alert = NSAlert()
        alert.messageText = "DigginDago"
        alert.informativeText = "The Java game is not ready, and the website game is not published. Install a JDK, build grove-blocks-java, then try again."
        alert.alertStyle = .informational
        alert.runModal()
    }

    @discardableResult
    static func launchJava() -> Bool {
        guard let java = findJava() else { return false }
        guard let root = findGameRoot() else { return false }
        let jar = root.appendingPathComponent("grove-blocks.jar")
        if !FileManager.default.fileExists(atPath: jar.path) {
            guard buildJar(root: root) else { return false }
        }
        guard FileManager.default.fileExists(atPath: jar.path) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: java)
        process.arguments = ["-jar", jar.path]
        process.currentDirectoryURL = root
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    static func findJava() -> String? {
        var paths: [String] = []
        if let home = ProcessInfo.processInfo.environment["JAVA_HOME"], !home.isEmpty {
            paths.append((home as NSString).appendingPathComponent("bin/java"))
        }
        if let found = javaHomeFromTool() {
            paths.append((found as NSString).appendingPathComponent("bin/java"))
        }
        paths.append(contentsOf: [
            "/usr/bin/java",
            "/opt/homebrew/opt/openjdk/bin/java",
            "/opt/homebrew/opt/openjdk@21/bin/java",
            "/opt/homebrew/opt/openjdk@17/bin/java",
            "/usr/local/opt/openjdk/bin/java",
            "/usr/local/opt/openjdk@21/bin/java",
        ])
        for path in paths where FileManager.default.isExecutableFile(atPath: path) {
            if javaWorks(path) { return path }
        }
        return nil
    }

    static func findGameRoot() -> URL? {
        var starts: [URL] = []
        if let env = ProcessInfo.processInfo.environment["GROVE_BLOCKS_JAVA"], !env.isEmpty {
            starts.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        starts.append(Bundle.main.bundleURL)
        starts.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
        starts.append(FileManager.default.homeDirectoryForCurrentUser)
        let extras = [
            "whigumstyx.github.io/grove-blocks-java",
            "Documents/whigumstyx.github.io/grove-blocks-java",
            "Developer/whigumstyx.github.io/grove-blocks-java",
            "grove-blocks-java",
        ]
        for extra in extras {
            starts.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(extra))
        }
        for start in starts {
            if let found = search(from: start) { return found }
        }
        return nil
    }

    private static func search(from start: URL) -> URL? {
        var url = start.standardizedFileURL
        for _ in 0..<8 {
            let direct = url.appendingPathComponent("grove-blocks-java")
            if isGameRoot(direct) { return direct }
            if isGameRoot(url) { return url }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    private static func isGameRoot(_ url: URL) -> Bool {
        let jar = url.appendingPathComponent("grove-blocks.jar")
        let build = url.appendingPathComponent("build.sh")
        let src = url.appendingPathComponent("src/grove/blocks/GroveBlocks.java")
        let fm = FileManager.default
        return fm.fileExists(atPath: jar.path) || (fm.fileExists(atPath: build.path) && fm.fileExists(atPath: src.path))
    }

    private static func buildJar(root: URL) -> Bool {
        let script = root.appendingPathComponent("build.sh")
        guard FileManager.default.fileExists(atPath: script.path) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        process.currentDirectoryURL = root
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func javaHomeFromTool() -> String? {
        let tool = "/usr/libexec/java_home"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private static func javaWorks(_ path: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-version"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func websitePublished() -> Bool {
        var request = URLRequest(url: website)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4
        let lock = DispatchSemaphore(value: 0)
        var published = false
        URLSession.shared.dataTask(with: request) { _, response, _ in
            if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
                published = true
            }
            lock.signal()
        }.resume()
        _ = lock.wait(timeout: .now() + 5)
        return published
    }
}
