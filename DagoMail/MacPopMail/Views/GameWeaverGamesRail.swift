import AppKit
import SwiftUI

/// Vertical right-side menu of Atari games GameWeaver worked on in Grok Build.
struct GameWeaverGamesRail: View {
    private let iconSize: CGFloat = 74
    private let games = GameWeaverGame.atariCatalog

    @State private var selectedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Atari")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 4)

            Text("GameWeaver · Grok Build")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(games) { game in
                        gameRow(game)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
        }
        .frame(minWidth: 196, idealWidth: 196, maxWidth: 220)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
        }
    }

    @ViewBuilder
    private func gameRow(_ game: GameWeaverGame) -> some View {
        let isSelected = selectedID == game.id

        Button {
            selectedID = game.id
            if let url = game.siteURL {
                NSWorkspace.shared.open(url)
            }
        } label: {
            VStack(alignment: .center, spacing: 6) {
                Image(game.iconName)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)

                Text(game.title)
                    .font(.system(size: 12, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(game.workSummary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(game.workSummary)
    }
}
