import SwiftUI
import UniformTypeIdentifiers

/// Left-column browser of titles and generators DagoDesk draws itself.
struct VideoTitleGeneratorBrowser: View {
    @ObservedObject var session: VideoEditorSession
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Titles and Generators")
                    .font(appearance.sidebarTitleFont(.videoProjectBin, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(appearance.themeTemplate.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    sectionHeader("Titles", symbol: "textformat")
                    ForEach(VideoTitleGeneratorCatalog.titleCategories) { category in
                        categoryBlock(category, symbol: "t.square")
                    }
                    sectionHeader("Generators", symbol: "circle.circle")
                    ForEach(VideoTitleGeneratorCatalog.generatorCategories) { category in
                        categoryBlock(category, symbol: "2.circle")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
        .background(appearance.themeTemplate.listBackground)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Titles and Generators")
    }

    private func sectionHeader(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(appearance.sidebarListFont(.videoProjectBin, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private func categoryBlock(_ category: VideoLibraryCategory, symbol: String) -> some View {
        let open = expanded.contains(category.id)
        return VStack(alignment: .leading, spacing: 1) {
            Button {
                if open {
                    expanded.remove(category.id)
                } else {
                    expanded.insert(category.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 10)
                    Image(systemName: symbol)
                        .foregroundStyle(appearance.mailboxIconColor)
                    Text(category.name)
                        .font(appearance.sidebarListFont(.videoProjectBin))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show \(category.name)")
            .accessibilityLabel(category.name)

            if open {
                ForEach(category.items) { item in
                    libraryRow(item)
                }
            }
        }
    }

    private func libraryRow(_ item: VideoLibraryItem) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: VideoTitleGeneratorRender.thumbnail(for: item, size: CGSize(width: 48, height: 27)))
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 27)
                .clipped()
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(item.name)
                .font(appearance.sidebarListFont(.videoProjectBin))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .sidebarRowHover()
        .help("Drag onto the timeline, preview, or a Project Bin file")
        .accessibilityLabel(item.name)
        .onDrag {
            NSItemProvider(object: item.dragPayload as NSString)
        }
        .onTapGesture(count: 2) {
            session.addGeneratedItem(item.id)
        }
        .contextMenu {
            Button("Add to Timeline") {
                session.addGeneratedItem(item.id)
            }
        }
    }
}
