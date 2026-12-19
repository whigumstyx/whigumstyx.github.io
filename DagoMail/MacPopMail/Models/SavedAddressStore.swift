import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - Contacts-style field types (Apple Contacts layout)

enum ContactPhoneLabel: String, Codable, CaseIterable, Identifiable, Hashable {
    case home, mobile, work, main, homeFax, workFax, pager, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "home"
        case .mobile: return "mobile"
        case .work: return "work"
        case .main: return "main"
        case .homeFax: return "home fax"
        case .workFax: return "work fax"
        case .pager: return "pager"
        case .other: return "other"
        }
    }
}

struct ContactPhoneEntry: Identifiable, Codable, Hashable {
    var id: UUID
    var label: ContactPhoneLabel
    var number: String

    init(id: UUID = UUID(), label: ContactPhoneLabel = .mobile, number: String = "") {
        self.id = id
        self.label = label
        self.number = number.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decodeIfPresent(ContactPhoneLabel.self, forKey: .label) ?? .other
        number = (try c.decodeIfPresent(String.self, forKey: .number) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey { case id, label, number }

    var isBlank: Bool { number.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum ContactAddressLabel: String, Codable, CaseIterable, Identifiable, Hashable {
    case home, work, other

    var id: String { rawValue }
    var title: String { rawValue }
}

struct ContactPostalAddress: Identifiable, Codable, Hashable {
    var id: UUID
    var label: ContactAddressLabel
    var street: String
    /// Combined “City State ZIP” line (Apple Contacts style).
    var cityStateZIP: String
    var country: String

    init(
        id: UUID = UUID(),
        label: ContactAddressLabel = .home,
        street: String = "",
        cityStateZIP: String = "",
        country: String = ""
    ) {
        self.id = id
        self.label = label
        self.street = street.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cityStateZIP = cityStateZIP.trimmingCharacters(in: .whitespacesAndNewlines)
        self.country = country.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decodeIfPresent(ContactAddressLabel.self, forKey: .label) ?? .other
        street = (try c.decodeIfPresent(String.self, forKey: .street) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        cityStateZIP = (try c.decodeIfPresent(String.self, forKey: .cityStateZIP) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        country = (try c.decodeIfPresent(String.self, forKey: .country) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, street, cityStateZIP, country
    }

    var isBlank: Bool {
        street.isEmpty && cityStateZIP.isEmpty && country.isEmpty
    }

    var formattedMultiline: String {
        [street, cityStateZIP, country].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum ContactIMService: String, Codable, CaseIterable, Identifiable, Hashable {
    case jabber = "Jabber"
    case aim = "AIM"
    case icq = "ICQ"
    case msn = "MSN"
    case yahoo = "Yahoo"
    case skype = "Skype"
    case facebook = "Facebook"
    case gaduGadu = "Gadu-Gadu"
    case googleTalk = "Google Talk"
    case qq = "QQ"
    case other = "Other"

    var id: String { rawValue }
}

struct ContactInstantMessage: Identifiable, Codable, Hashable {
    var id: UUID
    var username: String
    var service: ContactIMService

    init(id: UUID = UUID(), username: String = "", service: ContactIMService = .jabber) {
        self.id = id
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.service = service
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        username = (try c.decodeIfPresent(String.self, forKey: .username) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        service = try c.decodeIfPresent(ContactIMService.self, forKey: .service) ?? .other
    }

    private enum CodingKeys: String, CodingKey { case id, username, service }

    var isBlank: Bool { username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// One address-book entry (email + optional name/photo + Contacts-style info).
struct SavedContact: Identifiable, Codable, Hashable {
    var id: UUID
    var email: String
    var displayName: String
    /// Relative filename under Application Support/DagoMail/ContactImages.
    var imageFileName: String?
    /// Legacy single phone (kept in sync with `phones` for older data / callers).
    var phone: String
    var company: String
    var jobTitle: String
    var notes: String
    /// When true, the card is treated as a company (Apple Contacts “Company” checkbox).
    var isCompany: Bool
    var homepageURL: String
    var phones: [ContactPhoneEntry]
    var addresses: [ContactPostalAddress]
    var instantMessages: [ContactInstantMessage]

    init(
        id: UUID = UUID(),
        email: String,
        displayName: String = "",
        imageFileName: String? = nil,
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = "",
        isCompany: Bool = false,
        homepageURL: String = "",
        phones: [ContactPhoneEntry] = [],
        addresses: [ContactPostalAddress] = [],
        instantMessages: [ContactInstantMessage] = []
    ) {
        self.id = id
        self.email = SavedAddressStore.normalize(email)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.imageFileName = imageFileName
        self.company = company.trimmingCharacters(in: .whitespacesAndNewlines)
        self.jobTitle = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isCompany = isCompany
        self.homepageURL = homepageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var nextPhones = phones
        let legacyPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if nextPhones.isEmpty, !legacyPhone.isEmpty {
            nextPhones = [ContactPhoneEntry(label: .mobile, number: legacyPhone)]
        }
        self.phones = nextPhones
        self.addresses = addresses
        self.instantMessages = instantMessages
        self.phone = nextPhones.first(where: { !$0.isBlank })?.number ?? legacyPhone
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, displayName, imageFileName, phone, company, jobTitle, notes
        case isCompany, homepageURL, phones, addresses, instantMessages
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        email = try c.decode(String.self, forKey: .email)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        let legacyPhone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        company = try c.decodeIfPresent(String.self, forKey: .company) ?? ""
        jobTitle = try c.decodeIfPresent(String.self, forKey: .jobTitle) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isCompany = try c.decodeIfPresent(Bool.self, forKey: .isCompany) ?? false
        homepageURL = try c.decodeIfPresent(String.self, forKey: .homepageURL) ?? ""
        var decodedPhones = try c.decodeIfPresent([ContactPhoneEntry].self, forKey: .phones) ?? []
        if decodedPhones.isEmpty, !legacyPhone.isEmpty {
            decodedPhones = [ContactPhoneEntry(label: .mobile, number: legacyPhone)]
        }
        phones = decodedPhones
        phone = decodedPhones.first(where: { !$0.isBlank })?.number ?? legacyPhone
        addresses = try c.decodeIfPresent([ContactPostalAddress].self, forKey: .addresses) ?? []
        instantMessages = try c.decodeIfPresent([ContactInstantMessage].self, forKey: .instantMessages) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(email, forKey: .email)
        try c.encode(displayName, forKey: .displayName)
        try c.encodeIfPresent(imageFileName, forKey: .imageFileName)
        try c.encode(primaryPhoneNumber, forKey: .phone)
        try c.encode(company, forKey: .company)
        try c.encode(jobTitle, forKey: .jobTitle)
        try c.encode(notes, forKey: .notes)
        try c.encode(isCompany, forKey: .isCompany)
        try c.encode(homepageURL, forKey: .homepageURL)
        try c.encode(phones, forKey: .phones)
        try c.encode(addresses, forKey: .addresses)
        try c.encode(instantMessages, forKey: .instantMessages)
    }

    /// First non-empty phone number (Call button / legacy `phone`).
    var primaryPhoneNumber: String {
        phones.first(where: { !$0.isBlank })?.number
            ?? phone.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func syncLegacyPhone() {
        phone = primaryPhoneNumber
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

    var searchableBlob: String {
        let phoneBits = phones.map(\.number).joined(separator: " ")
        let addressBits = addresses.map { [$0.street, $0.cityStateZIP, $0.country].joined(separator: " ") }.joined(separator: " ")
        let imBits = instantMessages.map(\.username).joined(separator: " ")
        return [email, displayName, company, jobTitle, phoneBits, homepageURL, addressBits, imBits, notes]
            .joined(separator: " ")
            .lowercased()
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
            .filter { $0.searchableBlob.contains(needle) }
            .prefix(limit)
            .map { $0 }
    }

    func remember(from header: String) {
        var next = contacts
        guard ingest(header: header, into: &next) else { return }
        contacts = next.sorted { $0.email < $1.email }
    }

    /// Mutates `contacts` in place; returns whether anything changed.
    @discardableResult
    private func ingest(header: String, into contacts: inout [SavedContact]) -> Bool {
        let parts = MailAddressParsing.split(header)
        guard !parts.isEmpty else { return false }
        var changed = false
        for part in parts {
            let email = Self.normalize(MailAddressParsing.extract(part))
            guard Self.looksLikeEmail(email) else { continue }
            if let index = contacts.firstIndex(where: { $0.email == email }) {
                if contacts[index].displayName.isEmpty,
                   let name = MailAddressParsing.displayName(from: part) {
                    contacts[index].displayName = name
                    changed = true
                }
            } else {
                let name = MailAddressParsing.displayName(from: part) ?? ""
                contacts.append(SavedContact(email: email, displayName: name))
                changed = true
            }
        }
        return changed
    }

    func update(
        id: UUID,
        email newRaw: String,
        displayName: String,
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = "",
        isCompany: Bool? = nil,
        homepageURL: String? = nil,
        phones: [ContactPhoneEntry]? = nil,
        addresses: [ContactPostalAddress]? = nil,
        instantMessages: [ContactInstantMessage]? = nil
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
        contacts[index].company = company.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].jobTitle = jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        contacts[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let isCompany { contacts[index].isCompany = isCompany }
        if let homepageURL {
            contacts[index].homepageURL = homepageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let phones {
            contacts[index].phones = phones
        } else {
            let trimmedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPhone.isEmpty {
                if contacts[index].phones.isEmpty {
                    contacts[index].phones = [ContactPhoneEntry(label: .mobile, number: trimmedPhone)]
                } else if let phoneIndex = contacts[index].phones.indices.first {
                    contacts[index].phones[phoneIndex].number = trimmedPhone
                }
            }
        }
        if let addresses { contacts[index].addresses = addresses }
        if let instantMessages { contacts[index].instantMessages = instantMessages }
        contacts[index].syncLegacyPhone()
        contacts = contacts.sorted { $0.email < $1.email }
    }

    /// Replace a contact with a full Contacts-style record (keeps image file name).
    func replace(_ contact: SavedContact) {
        guard let index = contacts.firstIndex(where: { $0.id == contact.id }) else { return }
        let newEmail = Self.normalize(MailAddressParsing.extract(contact.email))
        guard Self.looksLikeEmail(newEmail) else { return }
        if contacts.contains(where: { $0.id != contact.id && $0.email == newEmail }) {
            return
        }
        var next = contact
        next.email = newEmail
        next.imageFileName = contacts[index].imageFileName
        next.syncLegacyPhone()
        contacts[index] = next
        contacts = contacts.sorted { $0.email < $1.email }
    }

    /// Adds a contact with basic info fields (or fills empty fields on an existing email).
    func add(
        _ raw: String,
        displayName: String = "",
        phone: String = "",
        company: String = "",
        jobTitle: String = "",
        notes: String = "",
        isCompany: Bool = false,
        homepageURL: String = "",
        phones: [ContactPhoneEntry] = [],
        addresses: [ContactPostalAddress] = [],
        instantMessages: [ContactInstantMessage] = []
    ) {
        let email = Self.normalize(MailAddressParsing.extract(raw))
        guard Self.looksLikeEmail(email) else { return }
        if let index = contacts.firstIndex(where: { $0.email == email }) {
            if !displayName.isEmpty, contacts[index].displayName.isEmpty {
                contacts[index].displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let trimmedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            if contacts[index].phones.allSatisfy(\.isBlank) {
                if !phones.isEmpty {
                    contacts[index].phones = phones
                } else if !trimmedPhone.isEmpty {
                    contacts[index].phones = [ContactPhoneEntry(label: .mobile, number: trimmedPhone)]
                }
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
            if !homepageURL.isEmpty, contacts[index].homepageURL.isEmpty {
                contacts[index].homepageURL = homepageURL.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if contacts[index].addresses.allSatisfy(\.isBlank), !addresses.isEmpty {
                contacts[index].addresses = addresses
            }
            if contacts[index].instantMessages.allSatisfy(\.isBlank), !instantMessages.isEmpty {
                contacts[index].instantMessages = instantMessages
            }
            contacts[index].isCompany = contacts[index].isCompany || isCompany
            contacts[index].syncLegacyPhone()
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
                    notes: notes,
                    isCompany: isCompany,
                    homepageURL: homepageURL,
                    phones: phones,
                    addresses: addresses,
                    instantMessages: instantMessages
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
    /// Batches into one sort + one UserDefaults write (per-message remember hung launch).
    func seedIfEmpty(from messages: [MailMessage]) {
        guard contacts.isEmpty, !messages.isEmpty else { return }
        var next: [SavedContact] = []
        for message in messages {
            switch message.folder {
            case .sent, .drafts:
                ingest(header: message.to, into: &next)
                ingest(header: message.cc, into: &next)
            case .inbox, .spam, .trash, .custom:
                ingest(header: message.from, into: &next)
                ingest(header: message.replyTo, into: &next)
            }
        }
        guard !next.isEmpty else { return }
        contacts = next.sorted { $0.email < $1.email }
    }

    /// Learn senders from newly downloaded mail so address-book photos can match inbox rows.
    func rememberSenders(from messages: [MailMessage]) {
        guard !messages.isEmpty else { return }
        var next = contacts
        var changed = false
        for message in messages {
            if ingest(header: message.from, into: &next) { changed = true }
            if ingest(header: message.replyTo, into: &next) { changed = true }
        }
        guard changed else { return }
        contacts = next.sorted { $0.email < $1.email }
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
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        NSImage(cgImage: cgImage, size: NSSize(width: targetWidth, height: targetHeight))
            .draw(in: NSRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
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
            // Always use the same Binding — swapping `$photoDropTargeted` for
            // `.constant(false)` when `allowsPhotoDrop` flips (e.g. after Add to
            // Address Book) can nil-unwrap inside SwiftUI’s drop machinery.
            .onDrop(
                of: ContactImageDrop.contentTypes,
                isTargeted: $photoDropTargeted
            ) { providers in
                guard canAcceptPhotoDrop, let contact = resolved else {
                    photoDropTargeted = false
                    return false
                }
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
