import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var store: MailStore
    @Binding var selection: MailFolder
    let counts: [MailFolder: Int]
    var onDropMessage: ([UUID], MailFolder) -> Bool

    @State private var mailboxesExpanded = true
    @State private var foldersExpanded = true
    @State private var expandedAccountIDs: Set<UUID> = []
    @State private var expandedCustomIDs: Set<UUID> = []
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var newFolderParentID: UUID?
    @State private var renameTarget: CustomMailFolder?
    @State private var renameText = ""
    @State private var folderError: String?
    @State private var dropTargetedFolder: MailFolder?
    @State private var hoveredFolder: MailFolder?
    @State private var contentsRequest: MailboxContentsRequest?
    @State private var folderReorderHighlight: MailFolderReorderHighlight?

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            List(selection: listSelection) {
                outlineHeader("Mailboxes", isExpanded: $mailboxesExpanded)
                if mailboxesExpanded {
                    ForEach(store.accounts.filter(\.isConfigured)) { account in
                        accountHeader(account)
                        if expandedAccountIDs.contains(account.id) {
                            ForEach(MailFolder.systemCases.map { MailFolder.accountMailbox(account.id, $0) }) { mailbox in
                                folderRow(mailbox, depth: 2)
                            }
                        }
                    }
                }

                outlineHeader("Folders", isExpanded: $foldersExpanded)
                    .mailFolderTopLevelDrop(
                        store: store,
                        highlight: $folderReorderHighlight,
                        tint: appearance.mailboxIconColor,
                        onMoved: noteFolderTreeChanged
                    )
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
                            .font(appearance.sidebarListFont(.mail))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(appearance.mailboxIconColor)
                    .padding(.leading, 12)
                    .sidebarRowHover()
                    .selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            .font(appearance.sidebarListFont(.mail))
            .scrollContentBackground(.hidden)
            .background(appearance.sidebarBackground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            SidebarColumnFontControls(appearance: appearance, column: .mail)
        }
        .navigationTitle("")
        .onAppear {
            expandConfiguredAccounts()
            revealSelectedFolder()
        }
        .onChange(of: selection) { _, _ in revealSelectedFolder() }
        .onChange(of: store.accounts) { _, _ in
            expandConfiguredAccounts()
        }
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
        .mailboxContentsConfirmation($contentsRequest)
    }

    /// Large flag-colored DagoDesk wordmark above the mailbox folders (no small word / icons).
    /// Live text so Settings and the Fonts panel can change the family and size.
    private var brandHeader: some View {
        HStack(spacing: 0) {
            Text("Dag")
                .foregroundStyle(AppThemeTemplate.italianGreen)
            Text("o")
                .foregroundStyle(.white)
            Text("Mail")
                .foregroundStyle(AppThemeTemplate.italianRed)
        }
        .font(appearance.sidebarTitleFont(.mail))
        .lineLimit(1)
        .minimumScaleFactor(0.35)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DagoMail")
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(appearance.sidebarBackground)
        .overlay(alignment: .bottom) { Divider() }
        .lineShadow()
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
                    .font(appearance.sidebarListFont(.mail, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
            }
            .contentShape(Rectangle())
            .sidebarRowHover()
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 4, trailing: 8))
        // Section headers are not mailbox destinations — keep List selection on folders only.
        .selectionDisabled()
    }

    @ViewBuilder
    private func customFolderRow(_ row: CustomFolderRow) -> some View {
        let folder = row.folder.asFolder
        HStack(spacing: 6) {
            if row.hasChildren {
                Button {
                    toggleCustomFolderExpanded(row.folder.id)
                } label: {
                    mailFolderStateIcon(isOpen: row.isExpanded, showsDisclosure: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(row.isExpanded ? "Collapse" : "Expand")
            } else {
                // Leaf folders keep the folder artwork and the arrow's space, with the arrow hidden.
                mailFolderStateIcon(isOpen: false, showsDisclosure: false)
            }

            HStack(spacing: 0) {
                Text(sidebarTitle(for: folder))
                    .font(appearance.sidebarListFont(.mail))
                    .lineLimit(1)
                Spacer(minLength: 0)
                unreadCountLabel(for: folder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Double-click opens (select + expand); single-click selects.
            .onTapGesture(count: 2) {
                openCustomFolder(row)
            }
            .onTapGesture(count: 1) {
                selection = folder
            }
        }
        .padding(.leading, CGFloat(row.depth) * 10)
        .onHover { setFolderHovered(folder, $0) }
        .tag(folder)
        .listRowBackground(folderRowBackground(for: folder))
        .mailboxDropTarget(folder, store: store, targeted: $dropTargetedFolder, onMove: onDropMessage)
        .onDrag {
            MailFolderDrag.begin(folderID: row.folder.id)
        }
        .mailFolderReorderDrop(
            row.folder.id,
            store: store,
            highlight: $folderReorderHighlight,
            onMoved: noteFolderTreeChanged
        )
        .contextMenu { customFolderMenu(row.folder) }
    }

    /// Select the folder and expand it so its children (and open icon) appear.
    private func openCustomFolder(_ row: CustomFolderRow) {
        selection = row.folder.asFolder
        guard row.hasChildren else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            _ = expandedCustomIDs.insert(row.folder.id)
        }
    }

    private func toggleCustomFolderExpanded(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if expandedCustomIDs.contains(id) {
                _ = expandedCustomIDs.remove(id)
            } else {
                _ = expandedCustomIDs.insert(id)
            }
        }
    }

    /// Blue open/closed folder images for custom mail folders.
    /// The disclosure arrow is part of the artwork; hide it when the folder has no subfolders.
    private func mailFolderStateIcon(isOpen: Bool, showsDisclosure: Bool) -> some View {
        Image(isOpen ? "MailFolderOpen" : "MailFolderClosed")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(height: 16)
            .mask(alignment: .leading) {
                MailFolderArrowMask(showsDisclosure: showsDisclosure)
            }
            .frame(minWidth: 36, alignment: .leading)
    }

    /// Account name sits above that account’s Inbox, Sent, Drafts, Spam, and Trash.
    private func accountHeader(_ account: AccountSettings) -> some View {
        let expanded = expandedAccountIDs.contains(account.id)
        return HStack(spacing: 6) {
            Button {
                toggleAccountExpanded(account.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse" : "Expand")

            folderLabel(.account(account.id))
            Spacer(minLength: 0)
            unreadCountLabel(for: .account(account.id))
        }
        .padding(.leading, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .sidebarRowHover()
        .onTapGesture(count: 2) {
            NotificationCenter.default.post(
                name: .dagoMailOpenSettingsTab,
                object: nil,
                userInfo: [
                    "tab": "accounts",
                    "accountID": account.id.uuidString
                ]
            )
        }
        .onTapGesture(count: 1) {
            selectAccountInbox(account)
        }
        .overlay {
            ImmediateTabClick(stackOrder: 1) {
                selectAccountInbox(account)
            }
        }
        .selectionDisabled()
        .help("Click to open this account’s Inbox. Double-click to open this account’s settings")
    }

    /// Clicking the account name shows the same mail as clicking that account’s Inbox.
    private func selectAccountInbox(_ account: AccountSettings) {
        selection = MailFolder.accountMailbox(account.id, .inbox)
        expandedAccountIDs.insert(account.id)
    }

    private func toggleAccountExpanded(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if expandedAccountIDs.contains(id) {
                _ = expandedAccountIDs.remove(id)
            } else {
                _ = expandedAccountIDs.insert(id)
            }
        }
    }

    /// The List can write back an earlier selection that has no row, such as the shared Inbox
    /// before any account exists. Only folders the sidebar can show are accepted from it.
    private var listSelection: Binding<MailFolder> {
        Binding(
            get: { selection },
            set: { folder in
                guard store.allFolders.contains(folder) else { return }
                selection = folder
            }
        )
    }

    /// Opens the parents of a selected custom folder so its row is visible.
    private func revealSelectedFolder() {
        guard case .custom(var id) = selection else { return }
        foldersExpanded = true
        var visited: Set<UUID> = [id]
        while let parent = store.customFolders.first(where: { $0.id == id })?.parentID,
              visited.insert(parent).inserted {
            expandedCustomIDs.insert(parent)
            id = parent
        }
    }

    private func expandConfiguredAccounts() {
        for account in store.accounts where account.isConfigured {
            expandedAccountIDs.insert(account.id)
        }
    }

    @ViewBuilder
    private func folderRow(_ folder: MailFolder, depth: Int) -> some View {
        HStack(spacing: 0) {
            folderLabel(folder)
            Spacer(minLength: 0)
            unreadCountLabel(for: folder)
        }
        .padding(.leading, CGFloat(depth) * 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { setFolderHovered(folder, $0) }
        .onTapGesture(count: 2) {
            selection = folder
        }
        .onTapGesture(count: 1) {
            selection = folder
        }
        .tag(folder)
        .listRowBackground(folderRowBackground(for: folder))
        .mailboxDropTarget(folder, store: store, targeted: $dropTargetedFolder, onMove: onDropMessage)
        .contextMenu {
            MailboxContentsMenuItem(folder: folder, store: store, request: $contentsRequest)
        }
    }

    /// Trailing unread count (avoids List `.badge`, which can steal sidebar row clicks on macOS).
    @ViewBuilder
    private func unreadCountLabel(for folder: MailFolder) -> some View {
        if let count = counts[folder], count > 0 {
            Text("\(count)")
                .font(appearance.sidebarListFont(.mail, delta: -2))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.12)))
        }
    }

    private func setFolderHovered(_ folder: MailFolder, _ hovering: Bool) {
        if hovering {
            hoveredFolder = folder
        } else if hoveredFolder == folder {
            hoveredFolder = nil
        }
    }

    /// Hover and the clicked folder use the same rounded highlight.
    @ViewBuilder
    private func folderRowBackground(for folder: MailFolder) -> some View {
        ZStack {
            Color.clear
            SuppressListSelectionHighlight()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if dropTargetedFolder == folder || folderReorderHighlight == .nest(folder) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(appearance.mailboxIconColor.opacity(0.35))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                    }
            } else if hoveredFolder == folder {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(appearance.mailboxIconColor.opacity(0.16))
            } else if selection == folder {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.16))
            }
            if case .custom(let id) = folder {
                if folderReorderHighlight == .before(id) {
                    folderInsertLine(alignment: .top)
                } else if folderReorderHighlight == .after(id) {
                    folderInsertLine(alignment: .bottom)
                }
            }
        }
    }

    private func folderInsertLine(alignment: Alignment) -> some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(appearance.mailboxIconColor)
            .frame(height: 3)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    /// Refresh disclosure arrows and keep the moved folder visible after a tree change.
    private func noteFolderTreeChanged(_ movedID: UUID) {
        if case .custom(let selectedID) = selection, selectedID == movedID {
            revealSelectedFolder()
        } else if let parent = store.customFolders.first(where: { $0.id == movedID })?.parentID {
            expandedCustomIDs.insert(parent)
            foldersExpanded = true
        }
        selection = .custom(movedID)
        revealSelectedFolder()
    }

    /// Sidebar rows show the short mailbox name. Move menus keep the account name.
    private func sidebarTitle(for folder: MailFolder) -> String {
        if case .account = folder {
            return store.displayName(for: folder)
        }
        return folder.displayName(customFolders: store.customFolders)
    }

    @ViewBuilder
    private func folderLabel(_ folder: MailFolder) -> some View {
        Label {
            Text(sidebarTitle(for: folder))
                .font(appearance.sidebarListFont(.mail))
                .lineLimit(1)
        } icon: {
            Image(systemName: folder.systemImage)
                // Italian / TRON: themed mailbox + folder icons; MacMail custom folders use secondary.
                .foregroundStyle(
                    appearance.themeTemplate.tintsMailboxIcons || folder.isCustom
                        ? appearance.mailboxIconColor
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
        MailboxContentsMenuItem(folder: folder.asFolder, store: store, request: $contentsRequest)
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

private enum MailFolderReorderHighlight: Equatable {
    case nest(MailFolder)
    case before(UUID)
    case after(UUID)
    case topLevel
}

private extension View {
    func mailFolderReorderDrop(
        _ folderID: UUID,
        store: MailStore,
        highlight: Binding<MailFolderReorderHighlight?>,
        onMoved: @escaping (UUID) -> Void
    ) -> some View {
        overlay {
            MailFolderDropCatcher(
                accepts: { pasteboard in
                    guard let dragged = MailFolderDrag.folderID(from: pasteboard) else { return false }
                    return dragged != folderID && store.customFolders.contains(where: { $0.id == dragged })
                },
                onTargeted: { isOver, zone in
                    guard isOver, let dragged = MailFolderDrag.activeFolderID else {
                        if highlight.wrappedValue == .nest(.custom(folderID))
                            || highlight.wrappedValue == .before(folderID)
                            || highlight.wrappedValue == .after(folderID) {
                            highlight.wrappedValue = nil
                        }
                        return
                    }
                    switch zone {
                    case .into:
                        highlight.wrappedValue = store.canPlaceFolder(dragged, under: folderID) ? .nest(.custom(folderID)) : nil
                    case .before:
                        let parent = store.customFolders.first(where: { $0.id == folderID })?.parentID
                        highlight.wrappedValue = store.canPlaceFolder(dragged, under: parent) ? .before(folderID) : nil
                    case .after:
                        let parent = store.customFolders.first(where: { $0.id == folderID })?.parentID
                        highlight.wrappedValue = store.canPlaceFolder(dragged, under: parent) ? .after(folderID) : nil
                    }
                },
                onDrop: { pasteboard, zone in
                    highlight.wrappedValue = nil
                    guard let dragged = MailFolderDrag.folderID(from: pasteboard) else { return false }
                    let placement: MailFolderPlacement
                    switch zone {
                    case .into: placement = .into(folderID)
                    case .before: placement = .before(folderID)
                    case .after: placement = .after(folderID)
                    }
                    guard store.moveFolder(dragged, to: placement) else { return false }
                    onMoved(dragged)
                    return true
                }
            )
            .padding(.vertical, -4)
            .padding(.horizontal, -8)
        }
    }

    func mailFolderTopLevelDrop(
        store: MailStore,
        highlight: Binding<MailFolderReorderHighlight?>,
        tint: Color,
        onMoved: @escaping (UUID) -> Void
    ) -> some View {
        listRowBackground(
            ZStack {
                Color.clear
                if highlight.wrappedValue == .topLevel {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tint.opacity(0.35))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(tint, lineWidth: 2)
                        }
                }
            }
        )
        .overlay {
            MailFolderDropCatcher(
                accepts: { pasteboard in
                    guard let dragged = MailFolderDrag.folderID(from: pasteboard) else { return false }
                    return store.canPlaceFolder(dragged, under: nil)
                },
                onTargeted: { isOver, _ in
                    if isOver {
                        highlight.wrappedValue = .topLevel
                    } else if highlight.wrappedValue == .topLevel {
                        highlight.wrappedValue = nil
                    }
                },
                onDrop: { pasteboard, _ in
                    highlight.wrappedValue = nil
                    guard let dragged = MailFolderDrag.folderID(from: pasteboard) else { return false }
                    guard store.moveFolder(dragged, to: .topLevel) else { return false }
                    onMoved(dragged)
                    return true
                }
            )
        }
    }
}

private struct CustomFolderRow: Identifiable, Hashable {
    var id: UUID { folder.id }
    let folder: CustomMailFolder
    let depth: Int
    let hasChildren: Bool
    let isExpanded: Bool
}

/// Covers the leading disclosure arrow in the mail-folder artwork and leaves the folder glyph.
private struct MailFolderArrowMask: View {
    let showsDisclosure: Bool

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Rectangle()
                    .fill(showsDisclosure ? Color.black : Color.clear)
                    .frame(width: geo.size.width * Self.arrowFraction)
                Rectangle()
                    .fill(Color.black)
            }
        }
    }

    /// Closed and open artwork both keep the arrow in the leading quarter of the image.
    private static let arrowFraction: CGFloat = 0.28
}
