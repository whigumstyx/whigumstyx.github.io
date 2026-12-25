import SwiftUI

/// Collapsible Fonts strip used under the Email mailbox sidebar and Address Book lists.
struct FontControlsPanel: View {
    @ObservedObject var appearance: AppearanceSettings
    var storageKey: String = "dagomail.fontControlsExpanded"
    var mailboxTitle: String = "Mailbox font"
    var headerTitle: String = "Header font"
    var readingTitle: String = "Reading font"
    var topTabsTitle: String = "Top tabs font"
    var selectedDateTitle: String = "Selected date font"
    /// When false, the third (reading/body) picker is omitted — e.g. Calendar where events use Month font.
    var showsReadingFont: Bool = true
    /// When false, hide Email / Address Book / Calendar / Browser tab font controls.
    var showsTopTabsFont: Bool = true
    /// Calendar chrome selected-day title (family / size / color).
    var showsSelectedDateFont: Bool = false
    /// Mailbox sidebar — family and size of the large DagoMail wordmark.
    var showsBrandFont: Bool = false

    @AppStorage private var fontControlsExpanded: Bool

    init(
        appearance: AppearanceSettings,
        storageKey: String = "dagomail.fontControlsExpanded",
        mailboxTitle: String = "Mailbox font",
        headerTitle: String = "Header font",
        readingTitle: String = "Reading font",
        topTabsTitle: String = "Top tabs font",
        selectedDateTitle: String = "Selected date font",
        showsReadingFont: Bool = true,
        showsTopTabsFont: Bool = true,
        showsSelectedDateFont: Bool = false,
        showsBrandFont: Bool = false,
        defaultExpanded: Bool = true
    ) {
        self.appearance = appearance
        self.storageKey = storageKey
        self.mailboxTitle = mailboxTitle
        self.headerTitle = headerTitle
        self.readingTitle = readingTitle
        self.topTabsTitle = topTabsTitle
        self.selectedDateTitle = selectedDateTitle
        self.showsReadingFont = showsReadingFont
        self.showsTopTabsFont = showsTopTabsFont
        self.showsSelectedDateFont = showsSelectedDateFont
        self.showsBrandFont = showsBrandFont
        _fontControlsExpanded = AppStorage(wrappedValue: defaultExpanded, storageKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    fontControlsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(fontControlsExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text("Fonts")
                        .font(appearance.uiFontHeadline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(fontControlsExpanded ? "Collapse font settings" : "Expand font settings")

            if fontControlsExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if showsBrandFont {
                            fontPickerBlock(
                                title: "DagoMail font",
                                family: $appearance.brandFontName,
                                size: $appearance.brandFontSize,
                                sizes: AppearanceSettings.brandSizes
                            )
                        }
                        if showsTopTabsFont {
                            fontPickerBlock(
                                title: topTabsTitle,
                                family: $appearance.workspaceTabFontName,
                                size: $appearance.workspaceTabFontSize,
                                sizes: AppearanceSettings.workspaceTabSizes
                            )
                        }
                        fontPickerBlock(
                            title: mailboxTitle,
                            family: $appearance.uiFontName,
                            size: $appearance.uiFontSize,
                            sizes: AppearanceSettings.uiSizes
                        )
                        fontPickerBlock(
                            title: headerTitle,
                            family: $appearance.headerFontName,
                            size: $appearance.headerFontSize,
                            sizes: AppearanceSettings.headerSizes
                        )
                        if showsSelectedDateFont {
                            selectedDateFontBlock
                        }
                        if showsReadingFont {
                            fontPickerBlock(
                                title: readingTitle,
                                family: $appearance.bodyFontName,
                                size: $appearance.bodyFontSize,
                                sizes: AppearanceSettings.bodySizes
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: fontControlsMaxHeight)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appearance.sidebarBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .animation(.easeInOut(duration: 0.18), value: fontControlsExpanded)
    }

    private var fontControlsMaxHeight: CGFloat {
        var height: CGFloat = 320
        if showsSelectedDateFont { height = 420 }
        if showsBrandFont { height += 100 }
        return height
    }

    private func fontPickerBlock(
        title: String,
        family: Binding<String>,
        size: Binding<Double>,
        sizes: [Double]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                // Heading previews the face chosen for this control (caption size).
                .font(appearance.font(named: family.wrappedValue, size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            Picker(title + " family", selection: family) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            Picker(title + " size", selection: size) {
                ForEach(sizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var selectedDateFontBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(selectedDateTitle)
                .font(appearance.font(
                    named: appearance.calendarSelectedDateFontName,
                    size: 12,
                    weight: .semibold
                ))
                .foregroundStyle(.secondary)

            Picker(selectedDateTitle + " family", selection: $appearance.calendarSelectedDateFontName) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            Picker(selectedDateTitle + " size", selection: $appearance.calendarSelectedDateFontSize) {
                ForEach(AppearanceSettings.calendarSelectedDateSizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            HStack(spacing: 8) {
                Text("Color")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { appearance.calendarSelectedDateColor },
                        set: { appearance.setCalendarSelectedDateColor($0) }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(maxWidth: 44)

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(appearance.calendarSelectedDateColor)
                    .frame(width: 28, height: 18)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1)
                    }
                    .help(String(format: "#%06X", appearance.calendarSelectedDateColorRGB))

                Spacer(minLength: 0)
            }
        }
    }
}
