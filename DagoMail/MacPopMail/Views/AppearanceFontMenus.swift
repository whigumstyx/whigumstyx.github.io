import SwiftUI

/// Shared Body Font / UI Font menus used by the toolbar, View menu, and Settings.
enum AppearanceFontMenus {
    @ViewBuilder
    static func bodyFontMenu(appearance: AppearanceSettings) -> some View {
        Section("Message body font") {
            ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                Button {
                    appearance.bodyFontName = name
                } label: {
                    checkLabel(name, selected: appearance.bodyFontName == name)
                }
            }
        }
        Divider()
        Section("Body size") {
            ForEach(AppearanceSettings.bodySizes, id: \.self) { size in
                Button {
                    appearance.bodyFontSize = size
                } label: {
                    checkLabel(
                        "\(Int(size)) pt",
                        selected: abs(appearance.bodyFontSize - size) < 0.1
                    )
                }
            }
        }
        Divider()
        Button("Smaller Body Text") {
            appearance.bumpBodySize(-1)
        }
        .keyboardShortcut("-", modifiers: [.command, .option])
        Button("Larger Body Text") {
            appearance.bumpBodySize(1)
        }
        .keyboardShortcut("=", modifiers: [.command, .option])
    }

    @ViewBuilder
    static func uiFontMenu(appearance: AppearanceSettings) -> some View {
        Section("Menu & mailbox font") {
            ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                Button {
                    appearance.uiFontName = name
                } label: {
                    checkLabel(name, selected: appearance.uiFontName == name)
                }
            }
        }
        Divider()
        Section("Menu & mailbox size") {
            ForEach(AppearanceSettings.uiSizes, id: \.self) { size in
                Button {
                    appearance.uiFontSize = size
                } label: {
                    checkLabel(
                        "\(Int(size)) pt",
                        selected: abs(appearance.uiFontSize - size) < 0.1
                    )
                }
            }
        }
        Divider()
        Button("Smaller Menu Text") {
            appearance.bumpUISize(-1)
        }
        Button("Larger Menu Text") {
            appearance.bumpUISize(1)
        }
    }

    @ViewBuilder
    static func themeMenu(appearance: AppearanceSettings) -> some View {
        ForEach(AppThemeTemplate.allCases) { theme in
            Button {
                appearance.themeTemplate = theme
            } label: {
                checkLabel(theme.rawValue, selected: appearance.themeTemplate == theme)
            }
        }
    }

    @ViewBuilder
    private static func checkLabel(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            if selected {
                Image(systemName: "checkmark")
            }
        }
    }
}
