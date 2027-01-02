import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// How the address book roster and A–Z index are ordered.
enum AddressBookRosterSort: String, CaseIterable, Identifiable {
    case lastName
    case firstName

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .lastName: return "Last Name"
        case .firstName: return "First Name"
        }
    }
}

/// Apple Contacts–style address book: lists sidebar, alphabetical roster, detail card.
struct AddressBookView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.hostedComposeOpen) private var hostedComposeOpen
    @ObservedObject private var messagesStore = MessagesStore.shared
    @ObservedObject private var sidebarLayout = ButtonBarLayout.shared

    @Binding var searchText: String
    var isWorkspaceVisible: Bool = true

    enum SidebarList: String, CaseIterable, Identifiable {
        case all = "All Contacts"
        case withPhotos = "With Photos"
        case withCompany = "Companies"
        case fromReceivedEmail = "From Email"
        case notFromEmail = "Not From Email"
        case notCompanies = "Not Companies"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .all: return "person.crop.circle"
            case .withPhotos: return "person.crop.square"
            case .withCompany: return "building.2"
            case .fromReceivedEmail: return "envelope.fill"
            case .notFromEmail: return "person.3"
            case .notCompanies: return "person"
            }
        }
    }

    @State private var selectedList: SidebarList = .all
    @State private var selectedContactID: UUID?
    @State private var revealedContactID: UUID?
    @State private var isEditing = false
    @State private var showAddSheet = false
    @State private var photoEditSession: ContactPhotoEditSession?
    @State private var messageDialog: ContactMessageDialog?
    @State private var messagesChatBeforeDialog: Int64?
    /// Most recent matching Messages conversation for each contact, rebuilt once per list update.
    @State private var messageChatByContactID: [UUID: MessageChat] = [:]

    @AppStorage(ColumnLayoutStorage.addressListsWidthKey) private var listsColumnWidthStorage = ColumnLayoutStorage.addressListsDefault
    @AppStorage(ColumnLayoutStorage.addressRosterWidthKey) private var rosterColumnWidthStorage = ColumnLayoutStorage.addressRosterDefault
    @AppStorage(Self.rosterSortKey) private var rosterSortRaw = AddressBookRosterSort.lastName.rawValue

    private static let rosterSortKey = "addressBook.rosterSort"

    private var rosterSort: AddressBookRosterSort {
        get { AddressBookRosterSort(rawValue: rosterSortRaw) ?? .lastName }
        nonmutating set { rosterSortRaw = newValue.rawValue }
    }

    private var rosterSortBinding: Binding<AddressBookRosterSort> {
        Binding(
            get: { AddressBookRosterSort(rawValue: rosterSortRaw) ?? .lastName },
            set: { rosterSortRaw = $0.rawValue }
        )
    }

    private var listsColumnWidth: CGFloat {
        get { CGFloat(listsColumnWidthStorage) }
        nonmutating set { listsColumnWidthStorage = Double(newValue) }
    }

    private var rosterColumnWidth: CGFloat {
        get { CGFloat(rosterColumnWidthStorage) }
        nonmutating set { rosterColumnWidthStorage = Double(newValue) }
    }

    @Environment(\.workspacePaneWidth) private var paneWidth

    private var fittedAddressColumns: (lists: CGFloat, roster: CGFloat) {
        let lists = ColumnLayoutStorage.sanitizedWidth(
            listsColumnWidthStorage,
            min: ColumnLayoutStorage.addressListsMin,
            max: ColumnLayoutStorage.addressListsMax,
            default: ColumnLayoutStorage.addressListsDefault
        )
        let roster = ColumnLayoutStorage.sanitizedWidth(
            rosterColumnWidthStorage,
            min: ColumnLayoutStorage.addressRosterMin,
            max: ColumnLayoutStorage.addressRosterMax,
            default: ColumnLayoutStorage.addressRosterDefault
        )
        let widths = ColumnFit.fittedWidths(
            available: paneWidth,
            preferred: [lists, roster],
            minimum: [ColumnLayoutStorage.addressListsMin, ColumnLayoutStorage.addressRosterMin],
            reserved: ColumnFit.handle * 2 + 200
        )
        return (widths[0], widths[1])
    }

    /// Editable Contacts-style draft while in Edit mode (or add sheet).
    @State private var editDraft = ContactInfoDraft.blank()

    private var selectionAccent: Color {
        appearance.themeTemplate.listRowSelection
    }

    private var filteredContacts: [SavedContact] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = savedAddresses.contacts
        switch selectedList {
        case .all:
            break
        case .withPhotos:
            list = list.filter { $0.imageFileName != nil }
        case .withCompany:
            list = list.filter {
                !$0.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        case .fromReceivedEmail:
            list = list.filter(\.createdFromReceivedEmail)
        case .notFromEmail:
            list = list.filter { !$0.createdFromReceivedEmail }
        case .notCompanies:
            list = list.filter {
                $0.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        if !needle.isEmpty {
            list = list.filter {
                $0.sortName.lowercased().contains(needle) || $0.searchableBlob.contains(needle)
            }
        }
        let order = rosterSort
        return list.sorted {
            $0.rosterSortKey(order: order).localizedCaseInsensitiveCompare($1.rosterSortKey(order: order)) == .orderedAscending
        }
    }

    private var sections: [(letter: String, contacts: [SavedContact])] {
        let order = rosterSort
        let grouped = Dictionary(grouping: filteredContacts) { $0.rosterSectionLetter(order: order) }
        return grouped.keys.sorted().compactMap { key in
            guard let contacts = grouped[key] else { return nil }
            return (key, contacts.sorted {
                $0.rosterSortKey(order: order).localizedCaseInsensitiveCompare($1.rosterSortKey(order: order)) == .orderedAscending
            })
        }
    }

    private var selectedContact: SavedContact? {
        guard let selectedContactID else { return nil }
        return savedAddresses.contacts.first { $0.id == selectedContactID }
    }

    var body: some View {
        WorkspacePaneReader {
            addressColumns
        }
    }

    private var addressColumns: some View {
        HStack(spacing: 0) {
            listsSidebar
                .frame(width: fittedAddressColumns.lists)
                .frame(maxHeight: .infinity)
                .background(appearance.sidebarBackground)

            ColumnResizeHandle(
                width: Binding(
                    get: { listsColumnWidth },
                    set: { listsColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.addressListsMin,
                maxWidth: ColumnLayoutStorage.addressListsMax,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize lists"
            )

            contactListColumn
                .frame(width: fittedAddressColumns.roster)
                .frame(maxHeight: .infinity)
                .background(appearance.themeTemplate.listBackground)

            ColumnResizeHandle(
                width: Binding(
                    get: { rosterColumnWidth },
                    set: { rosterColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.addressRosterMin,
                maxWidth: ColumnLayoutStorage.addressRosterMax,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize contacts"
            )

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(detailCanvas)
        }
        .onAppear {
            revealRequestedContact()
            ensureSelection()
            messagesStore.refresh()
            refreshMessageChatIndex()
        }
        .onChange(of: savedAddresses.contactToReveal) { _, _ in
            DispatchQueue.main.async {
                revealRequestedContact()
            }
        }
        .onChange(of: savedAddresses.contacts) { _, _ in
            refreshMessageChatIndex()
        }
        .onChange(of: messagesStore.chats) { _, _ in
            refreshMessageChatIndex()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            if visible { messagesStore.refresh() }
        }
        .task(id: isWorkspaceVisible) {
            guard isWorkspaceVisible else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                if NSApp.isActive { messagesStore.refresh() }
            }
        }
        .onChange(of: filteredContacts.map(\.id)) { _, ids in
            if let selectedContactID, !ids.contains(selectedContactID) {
                self.selectedContactID = ids.first
                isEditing = false
            } else if selectedContactID == nil {
                selectedContactID = ids.first
            }
        }
        .onChange(of: selectedContactID) { _, _ in
            isEditing = false
            loadEditFields()
        }
        .sheet(isPresented: $showAddSheet) {
            addContactSheet
        }
        .sheet(item: $photoEditSession) { session in
            ContactPhotoEditorView(
                sourceImage: session.image,
                title: session.title,
                onSave: { cropped in
                    _ = savedAddresses.setImage(for: session.contactID, image: cropped)
                    photoEditSession = nil
                },
                onCancel: { photoEditSession = nil }
            )
        }
        .sheet(item: $messageDialog, onDismiss: restoreMessagesChatAfterDialog) { dialog in
            ContactMessageDialogView(contactName: dialog.contactName, store: messagesStore) {
                messageDialog = nil
            }
            .environmentObject(appearance)
        }
    }

    // MARK: - Sidebar

    private static let sidebarOrderKey = "addressBook.lists"
    private static let sidebarEntries = SidebarList.allCases.map {
        ButtonBarEntry(id: $0.rawValue, title: $0.rawValue)
    }

    private var orderedSidebarLists: [SidebarList] {
        sidebarLayout.orderedEntries(bar: Self.sidebarOrderKey, entries: Self.sidebarEntries)
            .compactMap { SidebarList(rawValue: $0.id) }
    }

    private var listsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("DagoDesk")
                .font(appearance.sidebarTitleFont(.addressBookLists, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 6)

            ForEach(orderedSidebarLists) { list in
                let active = selectedList == list
                Button {
                    selectedList = list
                } label: {
                    HStack(spacing: 8) {
                        Group {
                            if list == .notFromEmail {
                                Image(systemName: list.systemImage)
                                    .resizable()
                                    .fontWeight(.medium)
                                    .scaledToFit()
                                    .frame(width: 18, height: appearance.sidebarFonts(.addressBookLists).listSize)
                            } else {
                                Image(systemName: list.systemImage)
                                    .font(appearance.sidebarListFont(.addressBookLists, weight: .medium))
                            }
                        }
                        .foregroundStyle(
                            active
                                ? Color.white
                                : (list == .fromReceivedEmail
                                    ? appearance.mailboxIconColor
                                    : Color.primary)
                        )
                        .frame(width: 18)
                        Text(list.rawValue)
                            .font(appearance.sidebarListFont(.addressBookLists, weight: active ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(count(for: list))")
                            .font(appearance.sidebarListFont(.addressBookLists, delta: -2))
                            .foregroundStyle(active ? Color.white.opacity(0.85) : Color.secondary)
                    }
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? selectionAccent : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .sidebarRowHover(cornerRadius: 8)
                }
                .buttonStyle(.plain)
                .buttonBarDragReorder(bar: Self.sidebarOrderKey, id: list.rawValue, entries: Self.sidebarEntries)
                .help("\(list.rawValue). Drag to rearrange.")
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)

            SidebarColumnFontControls(appearance: appearance, column: .addressBookLists)
        }
    }

    private func count(for list: SidebarList) -> Int {
        switch list {
        case .all:
            return savedAddresses.contacts.count
        case .withPhotos:
            return savedAddresses.contacts.filter { $0.imageFileName != nil }.count
        case .withCompany:
            return savedAddresses.contacts.filter {
                !$0.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
        case .fromReceivedEmail:
            return savedAddresses.contacts.filter(\.createdFromReceivedEmail).count
        case .notFromEmail:
            return savedAddresses.contacts.filter { !$0.createdFromReceivedEmail }.count
        case .notCompanies:
            return savedAddresses.contacts.filter {
                $0.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
        }
    }

    // MARK: - Middle list

    private var contactListColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Contacts")
                    .font(appearance.sidebarTitleFont(.addressBookContacts, weight: .semibold))
                Spacer(minLength: 0)
                Menu {
                    Picker("Sort", selection: rosterSortBinding) {
                        ForEach(AddressBookRosterSort.allCases) { order in
                            Text(order.menuTitle).tag(order)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(appearance.uiFont.weight(.semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort by last name or first name")
                Button {
                    beginAdd()
                } label: {
                    Image(systemName: "plus")
                        .font(appearance.uiFont.weight(.semibold))
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .help("New Contact")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                TextField("Search contacts", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(appearance.sidebarListFont(.addressBookContacts))
                    .searchClearButton($searchText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .help("Search contacts")

            Divider().lineShadow()

            if filteredContacts.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "No Contacts" : "No Results",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text(
                        searchText.isEmpty
                            ? "Add people from mail or with the + button."
                            : "Try a different search."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selectedContactID) {
                        ForEach(sections, id: \.letter) { section in
                            Section {
                                ForEach(section.contacts) { contact in
                                    let active = selectedContactID == contact.id
                                    contactRow(contact, active: active)
                                        .sidebarRowHover(cornerRadius: 8)
                                        .tag(contact.id)
                                        .id(contact.id)
                                        .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                                        .listRowSeparator(.hidden)
                                        .listRowBackground(
                                            ZStack {
                                                // Kill the system opaque selection rectangle behind our blue pill.
                                                Color.clear
                                                SuppressListSelectionHighlight()
                                                    .frame(width: 0, height: 0)
                                                    .allowsHitTesting(false)
                                                    .accessibilityHidden(true)
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(active ? selectionAccent : Color.clear)
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                            }
                                        )
                                }
                            } header: {
                                Text(section.letter)
                                    .font(sectionIndexFont)
                                    .foregroundStyle(.secondary)
                                    .textCase(nil)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)
                            }
                            .listSectionSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    // Avoid the system list selection wash; the row’s blue pill is the highlight.
                    .tint(selectionAccent)
                    .onAppear {
                        if let id = revealedContactID {
                            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                    .onChange(of: revealedContactID) { _, id in
                        if let id {
                            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            }

            SidebarColumnFontControls(appearance: appearance, column: .addressBookContacts)
        }
    }

    /// Alphabet index letters — 2.5× the contact list font size.
    private var sectionIndexFont: Font {
        let fonts = appearance.sidebarFonts(.addressBookContacts)
        let size = fonts.listSize * 2.5
        return appearance.font(named: fonts.listName, size: size, weight: .semibold)
    }

    private func contactRow(_ contact: SavedContact, active: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                ContactAvatarView(
                    contact: contact,
                    emailFallback: contact.email,
                    size: 34,
                    showsContactMenu: false,
                    onDelete: { deleteContact(contact) }
                )
                .environmentObject(savedAddresses)

                if contact.createdFromReceivedEmail {
                    Image(systemName: "envelope.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(appearance.mailboxIconColor)
                        .padding(2)
                        .background(
                            Circle()
                                .fill(active ? selectionAccent : appearance.themeTemplate.listBackground)
                        )
                        .offset(x: 3, y: 3)
                        .accessibilityLabel("Created from received email")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(contact.rosterName)
                    .font(appearance.sidebarListFont(.addressBookContacts, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .lineLimit(1)
                if !contact.roleLine.isEmpty {
                    Text(contact.roleLine)
                        .font(appearance.sidebarListFont(.addressBookContacts, delta: -2))
                        .foregroundStyle(active ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let chat = messageChatByContactID[contact.id] {
                Button("Message") {
                    openMessageDialog(for: contact, chat: chat)
                }
                .buttonStyle(.plain)
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(active ? Color.white : Color.blue)
                .underline()
                .help("Open the Messages editor for this conversation")
                .accessibilityLabel("Message \(contact.rosterName)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedContactID = contact.id
        }
        .contextMenu {
            Button("Delete", role: .destructive) {
                deleteContact(contact)
            }
        }
    }

    private func deleteContact(_ contact: SavedContact) {
        savedAddresses.removeContact(id: contact.id)
        if selectedContactID == contact.id {
            selectedContactID = filteredContacts.first?.id
        }
    }

    /// Most recent Messages conversation for each contact. Built once per list update.
    private func refreshMessageChatIndex() {
        var next: [UUID: MessageChat] = [:]
        next.reserveCapacity(min(savedAddresses.contacts.count, messagesStore.chats.count))
        for chat in messagesStore.chats {
            guard let contactID = savedAddresses.contact(forHandle: chat.handle)?.id else { continue }
            if next[contactID] == nil {
                next[contactID] = chat
            }
        }
        if messageChatByContactID != next {
            messageChatByContactID = next
        }
    }

    private func openMessageDialog(for contact: SavedContact, chat: MessageChat) {
        messagesChatBeforeDialog = messagesStore.selectedChatID
        messagesStore.selectChat(chat.id)
        messageDialog = ContactMessageDialog(chatID: chat.id, contactName: contact.rosterName)
    }

    private func restoreMessagesChatAfterDialog() {
        let previous = messagesChatBeforeDialog
        messagesChatBeforeDialog = nil
        if messagesStore.selectedChatID != previous {
            messagesStore.selectChat(previous)
        }
    }

    // MARK: - Detail

    private var detailCanvas: some View {
        appearance.themeTemplate.listBackground
    }

    @ViewBuilder
    private var detailPane: some View {
        if let contact = selectedContact {
            GeometryReader { geo in
                let margin: CGFloat = 20
                let toolbarReserve: CGFloat = 44
                ScrollView {
                    VStack(spacing: 16) {
                        detailToolbar(for: contact)
                        detailCard(for: contact)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: max(320, geo.size.height - (margin * 2) - toolbarReserve),
                                alignment: .top
                            )
                    }
                    .padding(margin)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                }
            }
        } else {
            ContentUnavailableView(
                "Select a Contact",
                systemImage: "person.crop.circle",
                description: Text("Choose someone from the list to see their card.")
            )
        }
    }

    private func detailToolbar(for contact: SavedContact) -> some View {
        HStack {
            if isEditing {
                Button("Cancel") {
                    isEditing = false
                    loadEditFields()
                }
                Button("Done") {
                    saveEdits(for: contact)
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Edit") {
                    loadEditFields()
                    isEditing = true
                }
            }
            Spacer(minLength: 0)
            Button {
                beginAdd()
            } label: {
                Image(systemName: "plus")
            }
            .help("New Contact")
        }
        .font(appearance.uiFont)
    }

    private func detailCard(for contact: SavedContact) -> some View {
        VStack(spacing: 18) {
            ContactAvatarView(
                contact: contact,
                emailFallback: contact.email,
                size: 108,
                showsContactMenu: false,
                allowsPhotoDrop: true
            )
            .environmentObject(savedAddresses)
            .overlay(alignment: .bottomTrailing) {
                Menu {
                    Button("Choose Photo…") { pickPhoto(for: contact) }
                    if contact.imageFileName != nil {
                        Button("Adjust Photo…") { adjustPhoto(for: contact) }
                        Button("Remove Photo", role: .destructive) {
                            _ = savedAddresses.setImage(for: contact.id, image: nil)
                        }
                    }
                } label: {
                    Image(systemName: "camera.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                }
                .help("Contact photo")
                .offset(x: 4, y: 4)
            }

            if isEditing {
                TextField("Name", text: $editDraft.displayName)
                    .textFieldStyle(.roundedBorder)
                    .font(appearance.headerFontFrom)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            } else {
                Text(contact.rosterName)
                    .font(appearance.headerFontFrom)
                    .multilineTextAlignment(.center)
            }

            if !isEditing {
                actionButtons(for: contact)
            }

            ContactInfoFieldsView(
                draft: $editDraft,
                isEditing: isEditing,
                accent: selectionAccent,
                showsEmailField: true,
                showsNameField: false
            )
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .onAppear {
                if !isEditing {
                    editDraft = ContactInfoDraft.from(contact)
                }
            }
            .onChange(of: contact.id) { _, _ in
                if !isEditing {
                    editDraft = ContactInfoDraft.from(contact)
                }
            }
            .onChange(of: isEditing) { _, editing in
                if !editing {
                    editDraft = ContactInfoDraft.from(contact)
                }
            }

            if !isEditing {
                if !contact.email.isEmpty {
                    Button {
                        emailContact(contact)
                    } label: {
                        Label("Send Message", systemImage: "envelope.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                Button("Delete Contact", role: .destructive) {
                    savedAddresses.removeContact(id: contact.id)
                    selectedContactID = filteredContacts.first?.id
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        )
    }

    private func actionButtons(for contact: SavedContact) -> some View {
        HStack(spacing: 18) {
            if !contact.email.isEmpty {
                circularAction(title: "Mail", systemImage: "envelope.fill") {
                    emailContact(contact)
                }
            }
            circularAction(title: "Copy", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                let copied = contact.email.isEmpty ? contact.primaryPhoneNumber : contact.email
                NSPasteboard.general.setString(copied, forType: .string)
            }
            if !contact.primaryPhoneNumber.isEmpty {
                circularAction(title: "Call", systemImage: "phone.fill") {
                    let digits = contact.primaryPhoneNumber.filter { $0.isNumber || $0 == "+" }
                    if let url = URL(string: "tel:\(digits)") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if let postal = contact.addresses.first(where: { !$0.isBlank }) {
                circularAction(title: "Map", systemImage: "map.fill") {
                    MapSessionController.shared.revealAddress(postal.formattedSingleLine)
                }
            }
        }
        .padding(.top, 4)
    }

    private func circularAction(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.primary.opacity(0.22)))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Add sheet

    private var addContactSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Contact")
                    .font(.title2.weight(.semibold))
                TextField("Name", text: $editDraft.displayName)
                    .textFieldStyle(.roundedBorder)
                ContactInfoFieldsView(
                    draft: $editDraft,
                    isEditing: true,
                    accent: selectionAccent,
                    showsEmailField: true,
                    showsNameField: false
                )
                HStack {
                    Spacer(minLength: 0)
                    Button("Cancel") { showAddSheet = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Add") {
                        commitNewContact()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!SavedAddressStore.looksLikeEmail(SavedAddressStore.normalize(editDraft.email)))
                }
            }
            .padding(22)
        }
        .frame(width: 480, height: 560)
    }

    // MARK: - Actions

    private func revealRequestedContact() {
        guard let id = savedAddresses.contactToReveal else { return }
        savedAddresses.contactToReveal = nil
        guard savedAddresses.contacts.contains(where: { $0.id == id }) else { return }
        selectedList = .all
        selectedContactID = id
        revealedContactID = id
        isEditing = false
        loadEditFields()
    }

    private func ensureSelection() {
        if selectedContactID == nil {
            selectedContactID = filteredContacts.first?.id
        }
        loadEditFields()
    }

    private func loadEditFields() {
        guard let contact = selectedContact else {
            editDraft = ContactInfoDraft.blank()
            return
        }
        editDraft = ContactInfoDraft.from(contact)
    }

    private func beginAdd() {
        editDraft = ContactInfoDraft.blank()
        showAddSheet = true
    }

    private func commitNewContact() {
        let email = editDraft.email
        savedAddresses.add(
            email,
            displayName: editDraft.displayName,
            company: editDraft.company,
            jobTitle: editDraft.jobTitle,
            notes: editDraft.notes,
            isCompany: editDraft.isCompany,
            homepageURL: editDraft.homepageURL,
            phones: editDraft.compactedPhones(),
            addresses: editDraft.compactedAddresses(),
            instantMessages: editDraft.compactedIMs()
        )
        showAddSheet = false
        let normalized = SavedAddressStore.normalize(MailAddressParsing.extract(email))
        selectedContactID = savedAddresses.contacts.first { $0.email == normalized }?.id
    }

    private func saveEdits(for contact: SavedContact) {
        let next = editDraft.applying(to: contact)
        savedAddresses.replace(next)
        isEditing = false
        let normalized = SavedAddressStore.normalize(MailAddressParsing.extract(editDraft.email))
        if SavedAddressStore.looksLikeEmail(normalized) {
            selectedContactID = savedAddresses.contacts.first { $0.email == normalized }?.id ?? contact.id
        } else {
            selectedContactID = contact.id
        }
    }

    private func emailContact(_ contact: SavedContact) {
        let draft = MailMessage(
            folder: .drafts,
            from: "",
            to: contact.email,
            subject: "",
            body: ""
        )
        let sessionID = ComposeSessionStore.shared.register(.draft(draft))
        if let hostedComposeOpen {
            hostedComposeOpen(sessionID)
        } else {
            openWindow(id: "compose", value: sessionID)
        }
    }

    private func pickPhoto(for contact: SavedContact) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url) else { return }
        let label = contact.rosterName
        photoEditSession = ContactPhotoEditSession(
            contactID: contact.id,
            image: image,
            title: "Photo · \(label)"
        )
    }

    private func adjustPhoto(for contact: SavedContact) {
        guard let image = savedAddresses.loadImage(for: contact) else { return }
        let label = contact.rosterName
        photoEditSession = ContactPhotoEditSession(
            contactID: contact.id,
            image: image,
            title: "Photo · \(label)"
        )
    }
}

private extension SavedContact {
    /// Display name if set, otherwise the email or phone number (unchanged for search).
    var sortName: String { rosterName }

    /// Sort key for roster ordering and A–Z sections (not the displayed name).
    func rosterSortKey(order: AddressBookRosterSort) -> String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return rosterName }
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1 else { return trimmed }
        switch order {
        case .lastName:
            let last = words[words.count - 1]
            let rest = words.dropLast().joined(separator: " ")
            return "\(last) \(rest)"
        case .firstName:
            let first = words[0]
            let rest = words.dropFirst().joined(separator: " ")
            return "\(first) \(rest)"
        }
    }

    func rosterSectionLetter(order: AddressBookRosterSort) -> String {
        let key = rosterSortKey(order: order)
        let first = key.first.map { String($0).uppercased() } ?? "#"
        if first.rangeOfCharacter(from: .letters) != nil { return first }
        return "#"
    }
}

private struct ContactMessageDialog: Identifiable {
    var chatID: Int64
    var contactName: String
    var id: Int64 { chatID }
}

/// Dialog with the Messages editor for a contact who already has a conversation.
private struct ContactMessageDialogView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    var contactName: String
    @ObservedObject var store: MessagesStore
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(contactName)
                    .font(appearance.headerFont.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Close", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().lineShadow()

            if store.selectedChat == nil {
                Text("That Messages conversation is not available right now.")
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                MessagesEditorView(store: store)
            }

            if let status = store.status, !status.isEmpty {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
        .frame(minWidth: 460, minHeight: 280)
        .background(appearance.themeTemplate.listBackground)
    }
}
