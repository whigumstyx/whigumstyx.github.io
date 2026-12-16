import AppKit
import SwiftUI

/// Collapsible right-side **Links** column for Atari games from GameWeaver / Grok Build.
struct GameWeaverGamesRail: View {
    private let iconSize: CGFloat = 74
    private let collapsedWidth: CGFloat = 36
    private let expandedWidth: CGFloat = 196
    private let games = GameWeaverGame.atariCatalog

    @AppStorage("dagomail.linksColumnExpanded") private var isExpanded = true
    @State private var selectedID: String?

    var body: some View {
        Group {
            if isExpanded {
                expandedColumn
            } else {
                collapsedStrip
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isExpanded)
    }

    private var collapsedStrip: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                isExpanded = true
            }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)

                Text("Links")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    // Vertical label reading top → bottom along the strip.
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 14, height: 48)

                Spacer(minLength: 0)
            }
            .frame(width: collapsedWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Links")
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
        }
    }

    private var expandedColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Links")
                    .font(.headline)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Links")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)

            Text("Atari · GameWeaver")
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
        .frame(minWidth: expandedWidth, idealWidth: expandedWidth, maxWidth: 220)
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
