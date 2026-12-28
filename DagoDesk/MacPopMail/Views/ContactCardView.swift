import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pop-up contact card for a person (from an avatar right-click).
struct ContactCardView: View {
    let email: String
    var initialDisplayName: String = ""
    var contactID: UUID? = nil

    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ContactInfoDraft.blank()
    @State private var photoEditSession: ContactPhotoEditSession?
    @State private var didLoadFields = false

    private var normalizedEmail: String {
        SavedAddressStore.normalize(MailAddressParsing.extract(email))
    }

    private var contact: SavedContact? {
        if let contactID, let match = savedAddresses.contacts.first(where: { $0.id == contactID }) {
            return match
        }
        return savedAddresses.contact(forEmail: normalizedEmail)
    }

    private var headerDetail: String {
        if !normalizedEmail.isEmpty { return normalizedEmail }
        return contact?.primaryPhoneNumber ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                ContactAvatarView(
                    contact: contact,
                    emailFallback: normalizedEmail,
                    size: 72,
                    showsContactMenu: false,
                    allowsPhotoDrop: contact != nil
                )
                .environmentObject(savedAddresses)

                VStack(alignment: .leading, spacing: 6) {
                    TextField("Display name", text: $draft.displayName)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.weight(.semibold))
                    Text(headerDetail)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if contact == nil {
                        Text("Not in address book yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                if let contact {
                    Button("Choose Photo…") {
                        pickPhoto(for: contact)
                    }
                    if contact.imageFileName != nil {
                        Button("Adjust Photo…") {
                            adjustPhoto(for: contact)
                        }
                        Button("Remove Photo", role: .destructive) {
                            _ = savedAddresses.setImage(for: contact.id, image: nil)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            Divider().lineShadow()

            ScrollView {
                ContactInfoFieldsView(
                    draft: $draft,
                    isEditing: true,
                    showsEmailField: false,
                    showsNameField: false
                )
            }
            .frame(maxHeight: 420)

            Divider().lineShadow()

            HStack {
                if contact == nil {
                    Button("Add to Address Book") {
                        draft.email = normalizedEmail
                        savedAddresses.add(
                            normalizedEmail,
                            displayName: draft.displayName,
                            company: draft.company,
                            jobTitle: draft.jobTitle,
                            notes: draft.notes,
                            isCompany: draft.isCompany,
                            homepageURL: draft.homepageURL,
                            phones: draft.compactedPhones(),
                            addresses: draft.compactedAddresses(),
                            instantMessages: draft.compactedIMs()
                        )
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Save") {
                        if let contact {
                            if !contact.email.isEmpty {
                                draft.email = contact.email
                            }
                            savedAddresses.replace(draft.applying(to: contact))
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
                Spacer(minLength: 0)
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(minWidth: 440, idealWidth: 480)
        .onAppear {
            loadFieldsIfNeeded()
        }
        .sheet(item: $photoEditSession) { session in
            ContactPhotoEditorView(
                sourceImage: session.image,
                title: session.title,
                onSave: { image in
                    _ = savedAddresses.setImage(for: session.contactID, image: image)
                    photoEditSession = nil
                },
                onCancel: {
                    photoEditSession = nil
                }
            )
        }
    }

    private func loadFieldsIfNeeded() {
        guard !didLoadFields else { return }
        didLoadFields = true
        if let contact {
            draft = ContactInfoDraft.from(contact)
        } else {
            draft = ContactInfoDraft.blank()
            draft.email = normalizedEmail
            if !initialDisplayName.isEmpty {
                draft.displayName = initialDisplayName
            } else if let parsed = MailAddressParsing.displayName(from: email) {
                draft.displayName = parsed
            }
        }
    }

    private func pickPhoto(for contact: SavedContact) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Choose Photo"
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
