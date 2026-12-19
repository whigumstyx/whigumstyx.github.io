import AppKit
import Combine
import Foundation
import SwiftUI

/// One address-book entry (email + optional name/photo + basic info).
struct SavedContact: Identifiable, Codable, Hashable {
    var id: UUID
    var email: String
    var displayName: String
    /// Relative filename under Application Support/DagoMail/ContactImages.
    var imageFileName: String?
    var phone: String
    var company: String
    var jobTitle: String
    var notes: String

    init(
        id: UUID = UUID(),
        email: String,
        displayName: String = "",
        imageFileName: String? = nil,
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = ""
    ) {
        self.id = id
        self.email = SavedAddressStore.normalize(email)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.imageFileName = imageFileName
        self.phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        self.company = company.trimmingCharacters(in: .whitespacesAndNewlines)
        self.jobTitle = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, displayName, imageFileName, phone, company, jobTitle, notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        email = try c.decode(String.self, forKey: .email)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        company = try c.decodeIfPresent(String.self, forKey: .company) ?? ""
        jobTitle = try c.decodeIfPresent(String.self, forKey: .jobTitle) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }

    var label: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return email }
        return "\(name) <\(email)>"
    }

    /// "Job Title · Company" when either is set.
    var roleLine: String {
        let title = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let org = company.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (title.isEmpty, org.isEmpty) {
        case (false, false): return "\(title) · \(org)"
        case (false, true): return title
        case (true, false): return org
        case (true, true): return ""
        }
    }

    var initials: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = name.isEmpty ? email : name
        let parts = source.split(whereSeparator: { $0 == " " || $0 == "@" || $0 == "." || $0 == "<" })
        let letters = parts.prefix(2).compactMap { $0.first.map(String.init) }
        return letters.joined().uppercased()
    }
}

/// Addresses collected from compose / send, used for To autofill + contact photos.
@MainActor
final class SavedAddressStore: ObservableObject {
    static let shared = SavedAddressStore()

    @Published private(set) var contacts: [SavedContact] {
        didSet { persist() }
    }

    /// Convenience: sorted emails (for callers that only need addresses).
    var addresses: [String] {
        contacts.map(\.email).sorted()
    }

    private enum Keys {
        static let contacts = "dagomail.savedContacts"
        static let addresses = "dagomail.savedAddresses"
    }

    private init() {
        contacts = Self.loadContacts()
    }

    private static func loadContacts() -> [SavedContact] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.contacts),
           let decoded = try? JSONDecoder().decode([SavedContact].self, from: data) {
            return decoded.sorted { $0.email < $1.email }
        }
        // Migrate legacy string list.
        if let data = defaults.data(forKey: Keys.addresses),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            return normalizedList(decoded).map { SavedContact(email: $0) }
        }
        if let legacy = defaults.stringArray(forKey: Keys.addresses) {
            return normalizedList(legacy).map { SavedContact(email: $0) }
        }
        return []
    }

    func contact(forEmail raw: String) -> SavedContact? {
        let email = Self.normalize(MailAddressParsing.extract(raw))
        guard !email.isEmpty else { return nil }
        return contacts.first { $0.email == email }
    }

    func image(forEmail raw: String) -> NSImage? {
        guard let contact = contact(forEmail: raw) else { return nil }
        return loadImage(for: contact)
    }

    /// Suggestions for the token currently being typed (after the last comma).
    func suggestions(matching query: String, limit: Int = 8) -> [SavedContact] {
        let needle = Self.normalize(query)
        let sorted = contacts.sorted { $0.email < $1.email }
        guard !needle.isEmpty else {
            return Array(sorted.prefix(limit))
        }
        return sorted
            .filter {
                $0.email.contains(needle)
                    || $0.displayName.lowercased().contains(needle)
                    || $0.company.lowercased().contains(needle)
                    || $0.jobTitle.lowercased().contains(needle)
                    || $0.phone.lowercased().contains(needle)
            }
            .prefix(limit)
            .map { $0 }
    }

    func remember(from header: String) {
        let parts = MailAddressParsing.split(header)
        guard !parts.isEmpty else { return }
        var next = contacts
        for part in parts {
            let email = Self.normalize(MailAddressParsing.extract(part))
            guard Self.looksLikeEmail(email) else { continue }
            if let index = next.firstIndex(where: { $0.email == email }) {
                if next[index].displayName.isEmpty,
                   let name = MailAddressParsing.displayName(from: part) {
                    next[index].displayName = name
                }
            } else {
                let name = MailAddressParsing.displayName(from: part) ?? ""
                next.append(SavedContact(email: email, displayName: name))
            }
        }
        contacts = next.sorted { $0.email < $1.email }
    }

    func update(
        id: UUID,
        email newRaw: String,
        displayName: String,
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = ""
    ) {
        guard let index = contacts.firstIndex(where: { $0.id == id }) else { return }
        let newEmail = Self.normalize(MailAddressParsing.extract(newRaw))
        guard Self.looksLikeEmail(newEmail) else { return }
        // Prevent colliding with another contact's email.
        if contacts.contains(where: { $0.id != id && $0.email == newEmail }) {
            return
        }
        contacts[index].email = newEmail
        contacts[index].displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].company = company.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].jobTitle = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts = contacts.sorted { $0.email < $1.email }
    }

    /// Adds a contact with basic info fields (or fills empty fields on an existing email).
    func add(
        _ raw: String,
        displayName: String = "",
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = ""
    ) {
        let email = Self.normalize(MailAddressParsing.extract(raw))
        guard Self.looksLikeEmail(email) else { return }
        if let index = contacts.firstIndex(where: { $0.email == email }) {
            if !displayName.isEmpty, contacts[index].displayName.isEmpty {
                contacts[index].displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !phone.isEmpty, contacts[index].phone.isEmpty {
                contacts[index].phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !company.isEmpty, contacts[index].company.isEmpty {
                contacts[index].company = company.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !jobTitle.isEmpty, contacts[index].jobTitle.isEmpty {
                contacts[index].jobTitle = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !notes.isEmpty, contacts[index].notes.isEmpty {
                contacts[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            contacts = contacts
            return
        }
        contacts = (
            contacts + [
                SavedContact(
                    email: email,
                    displayName: displayName,
                    phone: phone,
                    company: company,
                    jobTitle: jobTitle,
                    notes: notes
                )
            ]
        )
        .sorted { $0.email < $1.email }
    }

    /// Legacy API used by Settings email-only edit.
    func update(from old: String, to newRaw: String) {
        let oldEmail = Self.normalize(old)
        guard let contact = contacts.first(where: { $0.email == oldEmail }) else {
            add(newRaw)
            return
        }
        update(id: contact.id, email: newRaw, displayName: contact.displayName)
    }

    func remove(_ email: String) {
        let target = Self.normalize(email)
        guard let contact = contacts.first(where: { $0.email == target }) else { return }
        removeContact(id: contact.id)
    }

    func removeContact(id: UUID) {
        guard let contact = contacts.first(where: { $0.id == id }) else { return }
        deleteImageFile(named: contact.imageFileName)
        contacts = contacts.filter { $0.id != id }
    }

    @discardableResult
    func setImage(for id: UUID, image: NSImage?) -> Bool {
        guard let index = contacts.firstIndex(where: { $0.id == id }) else { return false }
        deleteImageFile(named: contacts[index].imageFileName)
        contacts[index].imageFileName = nil
        guard let image else {
            contacts = contacts // trigger persist
            return true
        }
        guard let data = Self.jpegData(from: image, maxDimension: 256) else { return false }
        let fileName = "\(id.uuidString).jpg"
        do {
            try Self.ensureImagesDirectory()
            let url = Self.imagesDirectory().appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            contacts[index].imageFileName = fileName
            contacts = contacts
            return true
        } catch {
            return false
        }
    }

    func loadImage(for contact: SavedContact) -> NSImage? {
        guard let name = contact.imageFileName else { return nil }
        let url = Self.imagesDirectory().appendingPathComponent(name)
        return NSImage(contentsOf: url)
    }

    /// First-run helper: learn recipients from sent mail and senders from inbox.
    func seedIfEmpty(from messages: [MailMessage]) {
        guard contacts.isEmpty else { return }
        for message in messages {
            switch message.folder {
            case .sent, .drafts:
                remember(from: message.to)
                remember(from: message.cc)
            case .inbox, .spam, .trash, .custom:
                remember(from: message.from)
                remember(from: message.replyTo)
            }
        }
    }

    /// Learn senders from newly downloaded mail so address-book photos can match inbox rows.
    func rememberSenders(from messages: [MailMessage]) {
        for message in messages {
            remember(from: message.from)
            remember(from: message.replyTo)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(contacts) {
            UserDefaults.standard.set(data, forKey: Keys.contacts)
        }
        // Keep legacy key in sync for older code paths / recovery.
        let emails = contacts.map(\.email)
        if let data = try? JSONEncoder().encode(emails) {
            UserDefaults.standard.set(data, forKey: Keys.addresses)
        }
    }

    private func deleteImageFile(named name: String?) {
        guard let name, !name.isEmpty else { return }
        let url = Self.imagesDirectory().appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
    }

    nonisolated static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    nonisolated static func looksLikeEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty,
              parts[1].contains(".") else { return false }
        return true
    }

    nonisolated private static func normalizedList(_ values: [String]) -> [String] {
        Array(Set(values.map { normalize(MailAddressParsing.extract($0)) }.filter(looksLikeEmail))).sorted()
    }

    nonisolated private static func imagesDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("DagoMail/ContactImages", isDirectory: true)
    }

    nonisolated private static func ensureImagesDirectory() throws {
        try FileManager.default.createDirectory(at: imagesDirectory(), withIntermediateDirectories: true)
    }

    nonisolated static func jpegData(from image: NSImage, maxDimension: CGFloat) -> Data? {
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            guard let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
        }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let targetWidth = max(1, Int((width * scale).rounded()))
        let targetHeight = max(1, Int((height * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetWidth,
            pixelsHigh: targetHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: cgImage, size: NSSize(width: targetWidth, height: targetHeight))
            .draw(in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}

/// Squircle (continuous rounded-square) contact avatar — photo, initials, or silhouette.
struct ContactAvatarView: View {
    let contact: SavedContact?
    var emailFallback: String = ""
    var size: CGFloat = 28
    /// When false, skips the contact-card context menu (e.g. nested in another Menu).
    var showsContactMenu: Bool = true
    /// When true and a saved contact is resolved, Finder images can be dropped to replace the photo.
    var allowsPhotoDrop: Bool = false
    /// Optional left-click (inbox row selection, etc.).
    var onTap: (() -> Void)? = nil

    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @State private var showContactCard = false
    @State private var photoDropTargeted = false
    @State private var photoEditSession: ContactPhotoEditSession?

    /// Apple-icon-like continuous corner radius (~22% of side).
    private var cornerRadius: CGFloat { size * 0.22 }

    private var avatarShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var resolved: SavedContact? {
        if let contact { return contact }
        return savedAddresses.contact(forEmail: emailFallback)
    }

    private var cardEmail: String {
        if let email = resolved?.email, !email.isEmpty { return email }
        return SavedAddressStore.normalize(MailAddressParsing.extract(emailFallback))
    }

    private var cardNameHint: String {
        if let name = resolved?.displayName, !name.isEmpty { return name }
        return MailAddressParsing.displayName(from: emailFallback) ?? ""
    }

    private var canOpenCard: Bool {
        showsContactMenu && !cardEmail.isEmpty
    }

    private var canAcceptPhotoDrop: Bool {
        allowsPhotoDrop && resolved != nil
    }

    private var photo: NSImage? {
        if let contact = resolved {
            return savedAddresses.loadImage(for: contact)
        }
        return savedAddresses.image(forEmail: emailFallback)
    }

    var body: some View {
        let contact = resolved
        let photo = self.photo
        avatarGlyph(contact: contact, photo: photo)
            .frame(width: size, height: size)
            .clipShape(avatarShape)
            .overlay(avatarShape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .overlay {
                if photoDropTargeted && canAcceptPhotoDrop {
                    avatarShape
                        .strokeBorder(Color.accentColor, lineWidth: 2.5)
                        .background(avatarShape.fill(Color.accentColor.opacity(0.18)))
                }
            }
            .contentShape(avatarShape)
            .id("avatar-\(contact?.id.uuidString ?? emailFallback)-\(contact?.imageFileName ?? "none")")
            .accessibilityLabel(accessibilityName)
            .accessibilityAddTraits(.isButton)
            .onTapGesture {
                onTap?()
            }
            .contextMenu {
                if canOpenCard {
                    Button("View Contact Card") {
                        showContactCard = true
                    }
                }
            }
            .onDrop(
                of: ContactImageDrop.contentTypes,
                isTargeted: canAcceptPhotoDrop
                    ? $photoDropTargeted
                    : .constant(false)
            ) { providers in
                guard let contact = resolved, canAcceptPhotoDrop else { return false }
                ContactImageDrop.loadImage(from: providers) { image in
                    guard let image else { return }
                    let label = contact.displayName.isEmpty ? contact.email : contact.displayName
                    photoEditSession = ContactPhotoEditSession(
                        contactID: contact.id,
                        image: image,
                        title: "Photo · \(label)"
                    )
                }
                return true
            }
            .sheet(isPresented: $showContactCard) {
                ContactCardView(email: cardEmail, initialDisplayName: cardNameHint)
                    .environmentObject(savedAddresses)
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
            .help(avatarHelp)
    }

    private var avatarHelp: String {
        if canAcceptPhotoDrop {
            return "Drop an image to replace the photo, then resize into the rounded square"
        }
        if canOpenCard {
            return "Right-click for contact card"
        }
        return ""
    }

    private var accessibilityName: String {
        if let name = resolved?.displayName, !name.isEmpty { return name }
        if !cardEmail.isEmpty { return cardEmail }
        return "Contact"
    }

    @ViewBuilder
    private func avatarGlyph(contact: SavedContact?, photo: NSImage?) -> some View {
        ZStack {
            avatarShape
                .fill(Color.primary.opacity(0.12))
            if let photo, photo.isValid {
                Image(nsImage: photo)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else if let initials = contact?.initials, !initials.isEmpty {
                Text(initials)
                    .font(.system(size: max(10, size * 0.34), weight: .semibold))
                    .foregroundStyle(.secondary)
            } else if !cardEmail.isEmpty {
                Text(fallbackInitials(from: cardEmail))
                    .font(.system(size: max(10, size * 0.34), weight: .semibold))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: max(12, size * 0.42), weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.85))
            }
        }
    }

    private func fallbackInitials(from email: String) -> String {
        let local = email.split(separator: "@").first.map(String.init) ?? email
        let parts = local.split { $0 == "." || $0 == "_" || $0 == "-" || $0 == " " }
        let letters = parts.prefix(2).compactMap { $0.first.map(String.init) }
        return letters.joined().uppercased()
    }
}
