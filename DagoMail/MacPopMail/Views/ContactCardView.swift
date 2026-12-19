import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pop-up contact card for a person (from an avatar right-click).
struct ContactCardView: View {
    let email: String
    var initialDisplayName: String = ""

    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String = ""
    @State private var phone: String = ""
    @State private var company: String = ""
    @State private var jobTitle: String = ""
    @State private var notes: String = ""
    @State private var photoEditSession: ContactPhotoEditSession?
    @State private var didLoadFields = false

    private var normalizedEmail: String {
        SavedAddressStore.normalize(MailAddressParsing.extract(email))
    }

    private var contact: SavedContact? {
        savedAddresses.contact(forEmail: normalizedEmail)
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
                    TextField("Display name", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.weight(.semibold))
                    Text(normalizedEmail)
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

            Divider()

            basicInfoFields

            Divider()

            HStack {
                if contact == nil {
                    Button("Add to Address Book") {
                        savedAddresses.add(
                            normalizedEmail,
                            displayName: displayName,
                            phone: phone,
                            company: company,
                            jobTitle: jobTitle,
                            notes: notes
                        )
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Save") {
                        if let contact {
                            savedAddresses.update(
                                id: contact.id,
                                email: contact.email,
                                displayName: displayName,
                                phone: phone,
                                company: company,
                                jobTitle: jobTitle,
                                notes: notes
                            )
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
        .frame(minWidth: 400, idealWidth: 440)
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

    private var basicInfoFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Basic Information")
                .font(.headline)

            labeledField("Phone", text: $phone, prompt: "Phone number")
            labeledField("Company", text: $company, prompt: "Company or organization")
            labeledField("Job Title", text: $jobTitle, prompt: "Job title")

            VStack(alignment: .leading, spacing: 4) {
                Text("Notes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Notes", text: $notes, prompt: Text("Notes"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(3...6)
            }
        }
    }

    private func labeledField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(prompt, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func loadFieldsIfNeeded() {
        guard !didLoadFields else { return }
        didLoadFields = true
        if let contact {
            displayName = contact.displayName
            phone = contact.phone
            company = contact.company
            jobTitle = contact.jobTitle
            notes = contact.notes
        } else if !initialDisplayName.isEmpty {
            displayName = initialDisplayName
        } else if let parsed = MailAddressParsing.displayName(from: email) {
            displayName = parsed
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
