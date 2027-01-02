import SwiftUI

struct AudioEditorEffectsPanel: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: AudioEditorSession
    @State private var category: AudioEditorEffectCategory = .all

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Effects")
                .font(appearance.uiFontHeadline)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)
            Text("AUDIO")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(AudioEditorEffectCategory.browserCategories) { item in
                        Button {
                            category = item
                        } label: {
                            Text(item.rawValue)
                                .font(appearance.uiFont)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(category == item ? appearance.mailboxIconColor.opacity(0.22) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.rawValue)
                    }

                    Divider().padding(.vertical, 8)

                    ForEach(AudioEditorEffectKind.kinds(in: category)) { kind in
                        Button {
                            session.applyEffect(kind)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.rawValue)
                                    .font(appearance.uiFont)
                                Text(kind.category.rawValue)
                                    .font(appearance.uiFontCaption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onDrag {
                            NSItemProvider(object: AudioEffectDrag.payload(kind) as NSString)
                        }
                        .accessibilityLabel(kind.rawValue)
                        .help("Click to add \(kind.rawValue) to the selected track, or drag it onto a track, clip, or audio file")
                    }

                    if !session.selectedAppliedEffects.isEmpty {
                        Divider().padding(.vertical, 8)
                        Text("Applied")
                            .font(appearance.uiFontCaption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                        ForEach(session.selectedAppliedEffects) { effect in
                            HStack(spacing: 6) {
                                Toggle(isOn: Binding(
                                    get: { effect.isEnabled },
                                    set: { session.setEffectEnabled(effect.id, enabled: $0) }
                                )) {
                                    Text(effect.kind.rawValue)
                                        .font(appearance.uiFontCaption)
                                }
                                .toggleStyle(.checkbox)
                                Button {
                                    session.removeEffect(effect.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .buttonStyle(.plain)
                                .help("Remove \(effect.kind.rawValue)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .frame(width: 196)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Audio effects")
        .accessibilityIdentifier("Audio effects")
    }
}
