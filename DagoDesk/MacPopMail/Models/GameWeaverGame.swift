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
}
