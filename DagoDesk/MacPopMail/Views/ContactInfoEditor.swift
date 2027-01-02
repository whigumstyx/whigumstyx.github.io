import AppKit
import SwiftUI

/// Editable draft of Contacts-style fields (shared by Address Book, card, Settings).
struct ContactInfoDraft {
    var displayName: String = ""
    var email: String = ""
    /// Extra addresses on the card, one per line (or comma-separated).
    var additionalEmailsText: String = ""
    var isCompany: Bool = false
    var company: String = ""
    var jobTitle: String = ""
    var phones: [ContactPhoneEntry] = [ContactPhoneEntry(label: .home), ContactPhoneEntry(label: .mobile), ContactPhoneEntry(label: .work)]
    var homepageURL: String = ""
    var instantMessages: [ContactInstantMessage] = [ContactInstantMessage()]
    var addresses: [ContactPostalAddress] = [
        ContactPostalAddress(label: .home),
        ContactPostalAddress(label: .work)
    ]
    var notes: String = ""

    static func from(_ contact: SavedContact) -> ContactInfoDraft {
        var phones = contact.phones.filter { !$0.isBlank }
        if phones.isEmpty, !contact.primaryPhoneNumber.isEmpty {
            phones = [ContactPhoneEntry(label: .mobile, number: contact.primaryPhoneNumber)]
        }
        // Ensure empty slots for home / mobile / work like Apple Contacts edit mode.
        for label in [ContactPhoneLabel.home, .mobile, .work] where !phones.contains(where: { $0.label == label }) {
            phones.append(ContactPhoneEntry(label: label))
        }

        var addresses = contact.addresses
        if !addresses.contains(where: { $0.label == .home }) {
            addresses.insert(ContactPostalAddress(label: .home), at: 0)
        }
        if !addresses.contains(where: { $0.label == .work }) {
            addresses.append(ContactPostalAddress(label: .work))
        }
        if addresses.isEmpty {
            addresses = [ContactPostalAddress(label: .home), ContactPostalAddress(label: .work)]
        }

        var ims = contact.instantMessages
        if ims.isEmpty { ims = [ContactInstantMessage()] }

        return ContactInfoDraft(
            displayName: contact.displayName,
            email: contact.email,
            additionalEmailsText: contact.additionalEmails.joined(separator: "\n"),
            isCompany: contact.isCompany,
            company: contact.company,
            jobTitle: contact.jobTitle,
            phones: phones,
            homepageURL: contact.homepageURL,
            instantMessages: ims,
            addresses: addresses,
            notes: contact.notes
        )
    }

    static func blank() -> ContactInfoDraft {
        ContactInfoDraft()
    }

    /// Compact for persistence (drop blank phone/address/IM rows).
    func compactedPhones() -> [ContactPhoneEntry] {
        phones.filter { !$0.isBlank }.map {
            ContactPhoneEntry(id: $0.id, label: $0.label, number: $0.number)
        }
    }

    func compactedAddresses() -> [ContactPostalAddress] {
        addresses.filter { !$0.isBlank }.map {
            ContactPostalAddress(
                id: $0.id,
                label: $0.label,
                street: $0.street,
                cityStateZIP: $0.cityStateZIP,
                country: $0.country
            )
        }
    }

    func compactedIMs() -> [ContactInstantMessage] {
        instantMessages.filter { !$0.isBlank }.map {
            ContactInstantMessage(id: $0.id, username: $0.username, service: $0.service)
        }
    }

    func applying(to contact: SavedContact) -> SavedContact {
        var next = contact
        next.displayName = displayName
        next.email = SavedAddressStore.normalize(MailAddressParsing.extract(email))
        let primary = next.email
        next.additionalEmails = additionalEmailsText
            .split(whereSeparator: { $0.isNewline || $0 == "," || $0 == ";" })
            .map { SavedAddressStore.normalize(MailAddressParsing.extract(String($0))) }
            .filter { SavedAddressStore.looksLikeEmail($0) && $0 != primary }
        next.isCompany = isCompany
        next.company = company
        next.jobTitle = jobTitle
        next.homepageURL = homepageURL
        next.phones = compactedPhones()
        next.addresses = compactedAddresses()
        next.instantMessages = compactedIMs()
        next.notes = notes
        next.syncLegacyPhone()
        return next
    }
}

/// Apple Contacts–style labeled field stack for edit + read modes.
struct ContactInfoFieldsView: View {
    @Binding var draft: ContactInfoDraft
    var isEditing: Bool
    var accent: Color = .accentColor
    /// When false, hide the email row (e.g. card already shows email in the header).
    var showsEmailField: Bool = true
    var showsNameField: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsNameField {
                if isEditing {
                    labeledStatic(label: "name") {
                        TextField("Name", text: $draft.displayName)
                            .textFieldStyle(.plain)
                    }
                }
            }

            companyBlock

            if isEditing {
                phonesEditor
                if showsEmailField {
                    labeledStatic(label: "email") {
                        TextField("Email", text: $draft.email)
                            .textFieldStyle(.plain)
                    }
                    labeledStatic(label: "also") {
                        TextField("Other emails (one per line)", text: $draft.additionalEmailsText, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(2...6)
                    }
                }
                labeledStatic(label: "home page") {
                    TextField("URL", text: $draft.homepageURL)
                        .textFieldStyle(.plain)
                }
                imEditor
                addressesEditor
                labeledStatic(label: "note") {
                    TextEditor(text: $draft.notes)
                        .font(.body)
                        .frame(minHeight: 72, maxHeight: 140)
                }
            } else {
                phonesReader
                if showsEmailField, !draft.email.isEmpty {
                    labeledStatic(label: "email") {
                        Text(draft.email).textSelection(.enabled)
                    }
                }
                if showsEmailField, !draft.additionalEmailsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    labeledStatic(label: "also") {
                        Text(draft.additionalEmailsText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !draft.homepageURL.isEmpty {
                    labeledStatic(label: "home page") {
                        Text(draft.homepageURL).textSelection(.enabled)
                    }
                }
                imReader
                addressesReader
                if !draft.notes.isEmpty {
                    labeledStatic(label: "note") {
                        Text(draft.notes)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - Company

    @ViewBuilder
    private var companyBlock: some View {
        if isEditing {
            labeledStatic(label: "company") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $draft.isCompany) {
                        Text("Company")
                    }
                    .toggleStyle(.checkbox)
                    TextField("Company", text: $draft.company)
                        .textFieldStyle(.plain)
                    TextField("Job title", text: $draft.jobTitle)
                        .textFieldStyle(.plain)
                }
            }
        } else {
            if draft.isCompany {
                labeledStatic(label: "company") {
                    Text("Company").foregroundStyle(.secondary)
                }
            }
            if !draft.company.isEmpty {
                labeledStatic(label: "company") {
                    Text(draft.company).textSelection(.enabled)
                }
            }
            if !draft.jobTitle.isEmpty {
                labeledStatic(label: "title") {
                    Text(draft.jobTitle).textSelection(.enabled)
                }
            }
        }
    }

    // MARK: - Phones

    private var phonesEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($draft.phones) { $phone in
                HStack(alignment: .center, spacing: 8) {
                    removeButton {
                        if draft.phones.count > 1 {
                            draft.phones.removeAll { $0.id == phone.id }
                        } else {
                            phone.number = ""
                        }
                    }
                    labelMenu(ContactPhoneLabel.allCases.map(\.self), selection: $phone.label) { $0.title }
                    TextField("Phone", text: $phone.number)
                        .textFieldStyle(.plain)
                }
            }
            Button {
                let used = Set(draft.phones.map(\.label))
                let next = ContactPhoneLabel.allCases.first { !used.contains($0) } ?? .other
                draft.phones.append(ContactPhoneEntry(label: next))
            } label: {
                Label("Add Phone", systemImage: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .padding(.leading, 28)
        }
    }

    private var phonesReader: some View {
        ForEach(draft.phones.filter { !$0.isBlank }) { phone in
            labeledStatic(label: phone.label.title) {
                Text(phone.number).textSelection(.enabled)
            }
        }
    }

    // MARK: - IM

    private var imEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($draft.instantMessages) { $im in
                HStack(alignment: .center, spacing: 8) {
                    removeButton {
                        if draft.instantMessages.count > 1 {
                            draft.instantMessages.removeAll { $0.id == im.id }
                        } else {
                            im.username = ""
                        }
                    }
                    Text("IM")
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .trailing)
                    TextField("User Name", text: $im.username)
                        .textFieldStyle(.plain)
                    Picker("", selection: $im.service) {
                        ForEach(ContactIMService.allCases) { service in
                            Text(service.rawValue).tag(service)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
            Button {
                draft.instantMessages.append(ContactInstantMessage())
            } label: {
                Label("Add IM", systemImage: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .padding(.leading, 28)
        }
    }

    private var imReader: some View {
        ForEach(draft.instantMessages.filter { !$0.isBlank }) { im in
            labeledStatic(label: "IM") {
                Text("\(im.username) · \(im.service.rawValue)").textSelection(.enabled)
            }
        }
    }

    // MARK: - Addresses

    private var addressesEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach($draft.addresses) { $address in
                HStack(alignment: .top, spacing: 8) {
                    removeButton {
                        if draft.addresses.count > 1 {
                            draft.addresses.removeAll { $0.id == address.id }
                        } else {
                            address.street = ""
                            address.cityStateZIP = ""
                            address.country = ""
                        }
                    }
                    .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        labelMenu(ContactAddressLabel.allCases.map(\.self), selection: $address.label) { $0.title }
                        TextField("Street", text: $address.street)
                            .textFieldStyle(.plain)
                        TextField("City State ZIP", text: $address.cityStateZIP)
                            .textFieldStyle(.plain)
                        TextField("Country or Region", text: $address.country)
                            .textFieldStyle(.plain)
                    }
                }
            }
            Button {
                let used = Set(draft.addresses.map(\.label))
                let next = ContactAddressLabel.allCases.first { !used.contains($0) } ?? .other
                draft.addresses.append(ContactPostalAddress(label: next))
            } label: {
                Label("Add Address", systemImage: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .padding(.leading, 28)
        }
    }

    private var addressesReader: some View {
        ForEach(draft.addresses.filter { !$0.isBlank }) { address in
            labeledStatic(label: address.label.title) {
                Button {
                    let query = address.formattedSingleLine
                    guard !query.isEmpty else { return }
                    MapSessionController.shared.revealAddress(query)
                } label: {
                    Text(address.formattedMultiline)
                        .foregroundStyle(accent)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show on Map")
                .contextMenu {
                    Button("Show on Map") {
                        MapSessionController.shared.revealAddress(address.formattedSingleLine)
                    }
                    Button("Copy Address") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address.formattedSingleLine, forType: .string)
                    }
                }
            }
        }
    }

    // MARK: - Chrome

    private func labeledStatic(label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .trailing)
            value()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func labelMenu<T: Hashable>(
        _ options: [T],
        selection: Binding<T>,
        title: @escaping (T) -> String
    ) -> some View {
        Picker("", selection: selection) {
            ForEach(options, id: \.self) { option in
                Text(title(option)).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 100, alignment: .trailing)
        .tint(accent)
    }

    private func removeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .font(.system(size: 16))
        }
        .buttonStyle(.plain)
        .help("Remove")
    }
}
