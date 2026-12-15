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
            if appearance.themeTemplate.showsItalianStripe {
                appearance.themeTemplate.stripeGradient
                    .frame(height: 3)
                    .accessibilityHidden(true)
            }

            List(selection: $selection) {
                outlineHeader("Mailboxes", isExpanded: $mailboxesExpanded)
                if mailboxesExpanded {
                    ForEach(MailFolder.systemCases) { folder in
                        folderRow(folder, depth: 1)
                    }
                }

                outlineHeader("Folders", isExpanded: $foldersExpanded)
                if foldersExpanded {
                    ForEach(store.childFolders(of: nil)) { custom in
                        customFolderTree(custom, depth: 1)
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
        }
        .navigationTitle("DagoMail")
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
    }

    @ViewBuilder
    private func customFolderTree(_ folder: CustomMailFolder, depth: Int) -> some View {
        let children = store.childFolders(of: folder.id)
        let isExpanded = expandedCustomIDs.contains(folder.id)

        HStack(spacing: 4) {
            if children.isEmpty {
                Color.clear.frame(width: 12)
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if isExpanded {
                            expandedCustomIDs.remove(folder.id)
                        } else {
                            expandedCustomIDs.insert(folder.id)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                }
                .buttonStyle(.plain)
            }

            folderLabel(folder.asFolder)
        }
        .padding(.leading, CGFloat(depth) * 10)
        .tag(folder.asFolder)
        .dropDestination(for: MailDragPayload.self) { payloads, _ in
            guard let id = payloads.first?.messageID else { return false }
            return onDropMessage(id, folder.asFolder)
        } isTargeted: { _ in }
        .contextMenu { customFolderMenu(folder) }

        if isExpanded {
            ForEach(children) { child in
                customFolderTree(child, depth: depth + 1)
            }
        }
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
