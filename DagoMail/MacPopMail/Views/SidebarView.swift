import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var store: MailStore
    @Binding var selection: MailFolder
    let counts: [MailFolder: Int]
    var onDropMessage: ([UUID], MailFolder) -> Bool

    @State private var mailboxesExpanded = true
    @State private var foldersExpanded = true
    @State private var expandedCustomIDs: Set<UUID> = []
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var newFolderParentID: UUID?
    @State private var renameTarget: CustomMailFolder?
    @State private var renameText = ""
    @State private var folderError: String?
    @State private var dropTargetedFolder: MailFolder?
    @AppStorage("dagomail.fontControlsExpanded") private var fontControlsExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            List(selection: $selection) {
                outlineHeader("Mailboxes", isExpanded: $mailboxesExpanded)
                if mailboxesExpanded {
                    ForEach(MailFolder.systemCases) { folder in
                        folderRow(folder, depth: 1)
                    }
                }

                outlineHeader("Folders", isExpanded: $foldersExpanded)
                if foldersExpanded {
                    ForEach(visibleCustomRows) { row in
                        customFolderRow(row)
                    }

                    Button {
                        newFolderParentID = nil
                        newFolderName = ""
                        showNewFolderSheet = true
                    } label: {
                        Label("New Folder…", systemImage: "folder.badge.plus")
                            .font(appearance.uiFont)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(
                        appearance.themeTemplate.tintsMailboxIcons
                            ? appearance.secondaryAccent
                            : appearance.accentColor
                    )
                    .padding(.leading, 12)
                    .selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            .font(appearance.uiFont)
            .scrollContentBackground(.hidden)
            .background(appearance.sidebarBackground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            fontControls
        }
        .navigationTitle("")
        .sheet(isPresented: $showNewFolderSheet) {
            folderNameSheet(
                title: newFolderParentID == nil ? "New Folder" : "New Subfolder",
                name: $newFolderName,
                onCancel: { showNewFolderSheet = false },
                onSave: createFolderFromSheet
            )
        }
        .sheet(item: $renameTarget) { folder in
            folderNameSheet(
                title: "Rename Folder",
                name: $renameText,
                onCancel: { renameTarget = nil },
                onSave: {
                    do {
                        try store.renameFolder(folder.id, to: renameText)
                        renameTarget = nil
                    } catch {
                        folderError = error.localizedDescription
                    }
                }
            )
        }
        .alert("Folder", isPresented: Binding(
            get: { folderError != nil },
            set: { if !$0 { folderError = nil } }
        )) {
            Button("OK", role: .cancel) { folderError = nil }
        } message: {
            Text(folderError ?? "")
        }
    }

    /// Large flag-colored DagoMail wordmark above the mailbox folders (no small word / icons).
    private var brandHeader: some View {
        Image("DagoMailFlagWordmark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            // ~1.2× prior 44pt height.
            .frame(height: 53)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("DagoMail")
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .center)
            .background(appearance.sidebarBackground)
            .overlay(alignment: .bottom) { Divider() }
    }

    private var fontControls: some View {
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
                        fontPickerBlock(
                            title: "Mailbox font",
                            family: $appearance.uiFontName,
                            size: $appearance.uiFontSize,
                            sizes: AppearanceSettings.uiSizes
                        )
                        fontPickerBlock(
                            title: "Header font",
                            family: $appearance.headerFontName,
                            size: $appearance.headerFontSize,
                            sizes: AppearanceSettings.headerSizes
                        )
                        fontPickerBlock(
                            title: "Reading font",
                            family: $appearance.bodyFontName,
                            size: $appearance.bodyFontSize,
                            sizes: AppearanceSettings.bodySizes
                        )
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 280)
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

    private func fontPickerBlock(
        title: String,
        family: Binding<String>,
        size: Binding<Double>,
        sizes: [Double]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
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

    /// Flattened visible custom folders — avoids recursive `some View` opaque types.
    private var visibleCustomRows: [CustomFolderRow] {
        var rows: [CustomFolderRow] = []
        func walk(_ folder: CustomMailFolder, depth: Int) {
            let children = store.childFolders(of: folder.id)
            let isExpanded = expandedCustomIDs.contains(folder.id)
            rows.append(
                CustomFolderRow(
                    folder: folder,
                    depth: depth,
                    hasChildren: !children.isEmpty,
                    isExpanded: isExpanded
                )
            )
            if isExpanded {
                for child in children {
                    walk(child, depth: depth + 1)
                }
            }
        }
        for root in store.childFolders(of: nil) {
            walk(root, depth: 1)
        }
        return rows
    }

    @ViewBuilder
    private func outlineHeader(_ title: String, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text(title)
                    .font(appearance.uiFontHeadline)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 4, trailing: 8))
        // Section headers are not mailbox destinations — keep List selection on folders only.
        .selectionDisabled()
    }

    @ViewBuilder
    private func customFolderRow(_ row: CustomFolderRow) -> some View {
        let folder = row.folder.asFolder
        HStack(spacing: 4) {
            if row.hasChildren {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if row.isExpanded {
                            expandedCustomIDs.remove(row.folder.id)
                        } else {
                            expandedCustomIDs.insert(row.folder.id)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 16)
            }

            Button {
                selection = folder
            } label: {
                HStack(spacing: 0) {
                    folderLabel(folder)
                    Spacer(minLength: 0)
                    unreadCountLabel(for: folder)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(row.depth) * 10)
        .tag(folder)
        .listRowBackground(folderDropBackground(for: folder))
        .dropDestination(for: MailDragPayload.self) { payloads, _ in
            let ids = payloads.flatMap(\.messageIDs)
            guard !ids.isEmpty else { return false }
            return onDropMessage(ids, folder)
        } isTargeted: { targeted in
            dropTargetedFolder = targeted ? folder : (
                dropTargetedFolder == folder ? nil : dropTargetedFolder
            )
        }
        .contextMenu { customFolderMenu(row.folder) }
    }

    @ViewBuilder
    private func folderRow(_ folder: MailFolder, depth: Int) -> some View {
        Button {
            selection = folder
        } label: {
            HStack(spacing: 0) {
                folderLabel(folder)
                Spacer(minLength: 0)
                unreadCountLabel(for: folder)
            }
            .padding(.leading, CGFloat(depth) * 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tag(folder)
        .listRowBackground(folderDropBackground(for: folder))
        .dropDestination(for: MailDragPayload.self) { payloads, _ in
            let ids = payloads.flatMap(\.messageIDs)
            guard !ids.isEmpty else { return false }
            return onDropMessage(ids, folder)
        } isTargeted: { targeted in
            dropTargetedFolder = targeted ? folder : (
                dropTargetedFolder == folder ? nil : dropTargetedFolder
            )
        }
    }

    /// Trailing unread count (avoids List `.badge`, which can steal sidebar row clicks on macOS).
    @ViewBuilder
    private func unreadCountLabel(for folder: MailFolder) -> some View {
        if let count = counts[folder], count > 0 {
            Text("\(count)")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.12)))
        }
    }

    @ViewBuilder
    private func folderDropBackground(for folder: MailFolder) -> some View {
        if dropTargetedFolder == folder {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appearance.themeTemplate.listRowSelection.opacity(0.85))
                .padding(.horizontal, 2)
                .padding(.vertical, 1)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func folderLabel(_ folder: MailFolder) -> some View {
        Label {
            Text(store.displayName(for: folder))
                .font(appearance.uiFont)
                .lineLimit(1)
        } icon: {
            Image(systemName: folder.systemImage)
                // Italian / TRON: themed mailbox + folder icons; MacMail custom folders use secondary.
                .foregroundStyle(
                    appearance.themeTemplate.tintsMailboxIcons || folder.isCustom
                        ? appearance.secondaryAccent
                        : appearance.accentColor
                )
        }
    }

    @ViewBuilder
    private func customFolderMenu(_ folder: CustomMailFolder) -> some View {
        Button("New Subfolder…") {
            newFolderParentID = folder.id
            newFolderName = ""
            showNewFolderSheet = true
        }
        Button("Rename…") {
            renameText = folder.name
            renameTarget = folder
        }
        Divider()
        Button("Delete Folder", role: .destructive) {
            do {
                try store.deleteFolder(folder.id)
            } catch {
                folderError = error.localizedDescription
            }
        }
    }

    private func createFolderFromSheet() {
        do {
            let created = try store.createFolder(named: newFolderName, parentID: newFolderParentID)
            if let parent = newFolderParentID {
                expandedCustomIDs.insert(parent)
            }
            foldersExpanded = true
            selection = created.asFolder
            showNewFolderSheet = false
        } catch {
            folderError = error.localizedDescription
        }
    }

    private func folderNameSheet(
        title: String,
        name: Binding<String>,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)
            TextField("Folder name", text: name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(onSave)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accentColor)
                    .disabled(name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

private struct CustomFolderRow: Identifiable, Hashable {
    var id: UUID { folder.id }
    let folder: CustomMailFolder
    let depth: Int
    let hasChildren: Bool
    let isExpanded: Bool
}
