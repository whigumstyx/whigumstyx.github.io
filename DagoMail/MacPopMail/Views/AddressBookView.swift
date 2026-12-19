import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Apple Contacts–style address book: lists sidebar, alphabetical roster, detail card.
struct AddressBookView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @Environment(\.openWindow) private var openWindow

    var searchText: String = ""

    enum SidebarList: String, CaseIterable, Identifiable {
        case all = "All Contacts"
        case withPhotos = "With Photos"
        case withCompany = "Companies"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .all: return "person.crop.circle"
            case .withPhotos: return "person.crop.square"
            case .withCompany: return "building.2"
            }
        }
    }

    @State private var selectedList: SidebarList = .all
    @State private var selectedContactID: UUID?
    @State private var isEditing = false
    @State private var showAddSheet = false
    @State private var photoEditSession: ContactPhotoEditSession?

    @AppStorage(ColumnLayoutStorage.addressListsWidthKey) private var listsColumnWidthStorage = ColumnLayoutStorage.addressListsDefault
    @AppStorage(ColumnLayoutStorage.addressRosterWidthKey) private var rosterColumnWidthStorage = ColumnLayoutStorage.addressRosterDefault

    private var listsColumnWidth: CGFloat {
        get { CGFloat(listsColumnWidthStorage) }
        nonmutating set { listsColumnWidthStorage = Double(newValue) }
    }

    private var rosterColumnWidth: CGFloat {
        get { CGFloat(rosterColumnWidthStorage) }
        nonmutating set { rosterColumnWidthStorage = Double(newValue) }
    }

    /// Editable fields while in Edit mode (or add sheet).
    @State private var editName = ""
    @State private var editEmail = ""
    @State private var editPhone = ""
    @State private var editCompany = ""
    @State private var editJobTitle = ""
    @State private var editNotes = ""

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
        }
        if !needle.isEmpty {
            list = list.filter {
                $0.sortName.lowercased().contains(needle)
                    || $0.email.contains(needle)
                    || $0.company.lowercased().contains(needle)
                    || $0.jobTitle.lowercased().contains(needle)
                    || $0.phone.lowercased().contains(needle)
            }
        }
        return list.sorted {
            $0.sortName.localizedCaseInsensitiveCompare($1.sortName) == .orderedAscending
        }
    }

    private var sections: [(letter: String, contacts: [SavedContact])] {
        let grouped = Dictionary(grouping: filteredContacts) { contact -> String in
            let first = contact.sortName.first.map { String($0).uppercased() } ?? "#"
            if first.rangeOfCharacter(from: .letters) != nil { return first }
            return "#"
        }
        return grouped.keys.sorted().map { key in
            (key, grouped[key]!.sorted {
                $0.sortName.localizedCaseInsensitiveCompare($1.sortName) == .orderedAscending
            })
        }
    }

    private var selectedContact: SavedContact? {
        guard let selectedContactID else { return nil }
        return savedAddresses.contacts.first { $0.id == selectedContactID }
    }

    var body: some View {
        HStack(spacing: 0) {
            listsSidebar
                .frame(width: listsColumnWidth)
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
                .frame(width: rosterColumnWidth)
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
            ensureSelection()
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
    }

    // MARK: - Sidebar

    private var listsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("DagoMail")
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 6)

            ForEach(SidebarList.allCases) { list in
                let active = selectedList == list
                Button {
                    selectedList = list
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: list.systemImage)
                            .font(appearance.uiFont.weight(.medium))
                            .frame(width: 18)
                        Text(list.rawValue)
                            .font(appearance.uiFont.weight(active ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(count(for: list))")
                            .font(appearance.uiFontCaption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? selectionAccent : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)

            FontControlsPanel(
                appearance: appearance,
                storageKey: "dagomail.addressBook.fontControlsExpanded",
                mailboxTitle: "List font",
                headerTitle: "Name font",
                readingTitle: "Detail font"
            )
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
        }
    }

    // MARK: - Middle list

    private var contactListColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Contacts")
                    .font(appearance.uiFontHeadline)
                Spacer(minLength: 0)
                Button {
                    beginAdd()
                } label: {
                    Image(systemName: "plus")
                        .font(appearance.uiFont.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("New Contact")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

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
                List(selection: $selectedContactID) {
                    ForEach(sections, id: \.letter) { section in
                        Section(section.letter) {
                            ForEach(section.contacts) { contact in
                                contactRow(contact)
                                    .tag(contact.id)
                                    .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                                    .listRowBackground(Color.clear)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func contactRow(_ contact: SavedContact) -> some View {
        let active = selectedContactID == contact.id
        return HStack(spacing: 10) {
            ContactAvatarView(
                contact: contact,
                emailFallback: contact.email,
                size: 34,
                showsContactMenu: false
            )
            .environmentObject(savedAddresses)

            VStack(alignment: .leading, spacing: 2) {
                Text(contact.sortName)
                    .font(appearance.headerFont.weight(active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .lineLimit(1)
                if !contact.roleLine.isEmpty {
                    Text(contact.roleLine)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(active ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? selectionAccent : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedContactID = contact.id
        }
    }

    // MARK: - Detail

    private var detailCanvas: some View {
        LinearGradient(
            colors: [
                appearance.themeTemplate.listBackground,
                appearance.themeTemplate.listBackground.opacity(0.92),
                selectionAccent.opacity(0.12)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private var detailPane: some View {
        if let contact = selectedContact {
            ScrollView {
                VStack(spacing: 18) {
                    detailToolbar(for: contact)
                    detailCard(for: contact)
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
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
                TextField("Name", text: $editName)
                    .textFieldStyle(.roundedBorder)
                    .font(appearance.headerFontFrom)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            } else {
                Text(contact.sortName)
                    .font(appearance.headerFontFrom)
                    .multilineTextAlignment(.center)
            }

            if !isEditing {
                actionButtons(for: contact)
            }

            VStack(spacing: 10) {
                if isEditing {
                    editField(label: "email", text: $editEmail, icon: "envelope")
                    editField(label: "phone", text: $editPhone, icon: "phone")
                    editField(label: "company", text: $editCompany, icon: "building.2")
                    editField(label: "title", text: $editJobTitle, icon: "briefcase")
                    editNotesField
                } else {
                    infoRow(label: "email", value: contact.email, icon: "envelope")
                    if !contact.phone.isEmpty {
                        infoRow(label: "phone", value: contact.phone, icon: "phone")
                    }
                    if !contact.company.isEmpty {
                        infoRow(label: "company", value: contact.company, icon: "building.2")
                    }
                    if !contact.jobTitle.isEmpty {
                        infoRow(label: "title", value: contact.jobTitle, icon: "briefcase")
                    }
                    if !contact.notes.isEmpty {
                        infoRow(label: "notes", value: contact.notes, icon: "note.text")
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )

            if !isEditing {
                Button {
                    emailContact(contact)
                } label: {
                    Label("Send Message", systemImage: "envelope.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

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
            circularAction(title: "Mail", systemImage: "envelope.fill") {
                emailContact(contact)
            }
            circularAction(title: "Copy", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(contact.email, forType: .string)
            }
            if !contact.phone.isEmpty {
                circularAction(title: "Call", systemImage: "phone.fill") {
                    let digits = contact.phone.filter { $0.isNumber || $0 == "+" }
                    if let url = URL(string: "tel:\(digits)") {
                        NSWorkspace.shared.open(url)
                    }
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

    private func infoRow(label: String, value: String, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(selectionAccent.opacity(0.9))
                Text(value)
                    .font(appearance.bodyFont)
                    .textSelection(.enabled)
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(appearance.uiFont.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func editField(label: String, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(selectionAccent.opacity(0.9))
                TextField(label.capitalized, text: text)
                    .textFieldStyle(.plain)
                    .font(appearance.bodyFont)
            }
            Image(systemName: icon)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var editNotesField: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("notes")
                .font(appearance.uiFontCaption)
                .foregroundStyle(selectionAccent.opacity(0.9))
            TextEditor(text: $editNotes)
                .font(appearance.bodyFont)
                .frame(minHeight: 72, maxHeight: 120)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Add sheet

    private var addContactSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Contact")
                .font(.title2.weight(.semibold))
            TextField("Name", text: $editName)
                .textFieldStyle(.roundedBorder)
            TextField("Email", text: $editEmail)
                .textFieldStyle(.roundedBorder)
            TextField("Phone", text: $editPhone)
                .textFieldStyle(.roundedBorder)
            TextField("Company", text: $editCompany)
                .textFieldStyle(.roundedBorder)
            TextField("Job title", text: $editJobTitle)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $editNotes)
                .font(.body)
                .frame(height: 80)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.35))
                )
            HStack {
                Spacer(minLength: 0)
                Button("Cancel") { showAddSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    commitNewContact()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!SavedAddressStore.looksLikeEmail(SavedAddressStore.normalize(editEmail)))
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    // MARK: - Actions

    private func ensureSelection() {
        if selectedContactID == nil {
            selectedContactID = filteredContacts.first?.id
        }
        loadEditFields()
    }

    private func loadEditFields() {
        guard let contact = selectedContact else {
            editName = ""
            editEmail = ""
            editPhone = ""
            editCompany = ""
            editJobTitle = ""
            editNotes = ""
            return
        }
        editName = contact.displayName
        editEmail = contact.email
        editPhone = contact.phone
        editCompany = contact.company
        editJobTitle = contact.jobTitle
        editNotes = contact.notes
    }

    private func beginAdd() {
        editName = ""
        editEmail = ""
        editPhone = ""
        editCompany = ""
        editJobTitle = ""
        editNotes = ""
        showAddSheet = true
    }

    private func commitNewContact() {
        let email = editEmail
        savedAddresses.add(
            email,
            displayName: editName,
            phone: editPhone,
            company: editCompany,
            jobTitle: editJobTitle,
            notes: editNotes
        )
        showAddSheet = false
        let normalized = SavedAddressStore.normalize(MailAddressParsing.extract(email))
        selectedContactID = savedAddresses.contacts.first { $0.email == normalized }?.id
    }

    private func saveEdits(for contact: SavedContact) {
        savedAddresses.update(
            id: contact.id,
            email: editEmail,
            displayName: editName,
            phone: editPhone,
            company: editCompany,
            jobTitle: editJobTitle,
            notes: editNotes
        )
        isEditing = false
        let normalized = SavedAddressStore.normalize(MailAddressParsing.extract(editEmail))
        selectedContactID = savedAddresses.contacts.first { $0.email == normalized }?.id ?? contact.id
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
        openWindow(id: "compose", value: sessionID)
    }

    private func pickPhoto(for contact: SavedContact) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url) else { return }
        let label = contact.displayName.isEmpty ? contact.email : contact.displayName
        photoEditSession = ContactPhotoEditSession(
            contactID: contact.id,
            image: image,
            title: "Photo · \(label)"
        )
    }

    private func adjustPhoto(for contact: SavedContact) {
        guard let image = savedAddresses.loadImage(for: contact) else { return }
        let label = contact.displayName.isEmpty ? contact.email : contact.displayName
        photoEditSession = ContactPhotoEditSession(
            contactID: contact.id,
            image: image,
            title: "Photo · \(label)"
        )
    }
}

private extension SavedContact {
    /// Display name if set, otherwise email local-part / address.
    var sortName: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return email
    }
}
