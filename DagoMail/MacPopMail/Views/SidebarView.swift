import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var store: MailStore
    @Binding var selection: MailFolder
    let counts: [MailFolder: Int]
    var onDropMessage: (UUID, MailFolder) -> Bool

    @State private var mailboxesExpanded = true
    @State private var foldersExpanded = true
    @State private var expandedCustomIDs: Set<UUID> = []
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var newFolderParentID: UUID?
    @State private var renameTarget: CustomMailFolder?
    @State private var renameText = ""
    @State private var folderError: String?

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
                    .foregroundStyle(appearance.accentColor)
                    .padding(.leading, 12)
                }
            }
            .listStyle(.sidebar)
            .font(appearance.uiFont)
            .scrollContentBackground(.hidden)
            .background(appearance.sidebarBackground)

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

    /// Mouse mascot + ring logo + Italian-striped title, above the mailbox list.
    private var brandHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            Image("DagoMailMascot")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 44, height: 52)
                .accessibilityLabel("DagoMail mascot")

            Image("DagoMailRing")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 40, height: 40)
                .accessibilityLabel("DagoMail mark")

            Text("DagoMail")
                .font(.system(size: 17, weight: .semibold, design: .default))
                .foregroundStyle(italianStripeGradient)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appearance.sidebarBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var italianStripeGradient: LinearGradient {
        LinearGradient(
            colors: [
                AppThemeTemplate.italianGreen,
                Color.white,
                AppThemeTemplate.italianRed,
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var fontControls: some View {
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
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 280)
        .background(appearance.sidebarBackground)
        .overlay(alignment: .top) { Divider() }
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
                        .frame(width: 12)
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 12)
            }

            folderLabel(row.folder.asFolder)
        }
        .padding(.leading, CGFloat(row.depth) * 10)
        .tag(row.folder.asFolder)
        .dropDestination(for: MailDragPayload.self) { payloads, _ in
            guard let id = payloads.first?.messageID else { return false }
            return onDropMessage(id, row.folder.asFolder)
        } isTargeted: { _ in }
        .contextMenu { customFolderMenu(row.folder) }
    }

    @ViewBuilder
    private func folderRow(_ folder: MailFolder, depth: Int) -> some View {
        folderLabel(folder)
            .padding(.leading, CGFloat(depth) * 10)
            .tag(folder)
            .dropDestination(for: MailDragPayload.self) { payloads, _ in
                guard let id = payloads.first?.messageID else { return false }
                return onDropMessage(id, folder)
            } isTargeted: { _ in }
    }

    @ViewBuilder
    private func folderLabel(_ folder: MailFolder) -> some View {
        Label {
            HStack {
                Text(store.displayName(for: folder))
                    .font(appearance.uiFont)
                Spacer()
                if let count = counts[folder], count > 0 {
                    Text("\(count)")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } icon: {
            Image(systemName: folder.systemImage)
                .foregroundStyle(folder.isCustom ? appearance.secondaryAccent : appearance.accentColor)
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
