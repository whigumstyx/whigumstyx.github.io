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

    var formattedSingleLine: String {
        [street, cityStateZIP, country]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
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
    /// Primary email (shown on the card / used for compose by default).
    var email: String
    /// Extra addresses on the same card (e.g. noreply@ + support@ at one company).
    var additionalEmails: [String]
    var displayName: String
    /// Relative filename under Application Support/DagoDesk/ContactImages.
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
    /// True when this card was first created from a received-mail From/Reply-To address.
    var createdFromReceivedEmail: Bool

    init(
        id: UUID = UUID(),
        email: String,
        additionalEmails: [String] = [],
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
        instantMessages: [ContactInstantMessage] = [],
        createdFromReceivedEmail: Bool = false
    ) {
        self.id = id
        self.email = SavedAddressStore.normalize(email)
        let primary = self.email
        self.additionalEmails = additionalEmails
            .map { SavedAddressStore.normalize($0) }
            .filter { SavedAddressStore.looksLikeEmail($0) && $0 != primary }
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
        self.createdFromReceivedEmail = createdFromReceivedEmail
    }

    private enum CodingKeys: String, CodingKey {
        case id, email, additionalEmails, displayName, imageFileName, phone, company, jobTitle, notes
        case isCompany, homepageURL, phones, addresses, instantMessages, createdFromReceivedEmail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        email = try c.decode(String.self, forKey: .email)
        let primary = SavedAddressStore.normalize(email)
        additionalEmails = (try c.decodeIfPresent([String].self, forKey: .additionalEmails) ?? [])
            .map { SavedAddressStore.normalize($0) }
            .filter { SavedAddressStore.looksLikeEmail($0) && $0 != primary }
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
        createdFromReceivedEmail = try c.decodeIfPresent(Bool.self, forKey: .createdFromReceivedEmail) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(email, forKey: .email)
        try c.encode(additionalEmails, forKey: .additionalEmails)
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
        try c.encode(createdFromReceivedEmail, forKey: .createdFromReceivedEmail)
    }

    /// Primary + additional, de-duplicated.
    var allEmails: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for address in [email] + additionalEmails {
            let normalized = SavedAddressStore.normalize(address)
            guard SavedAddressStore.looksLikeEmail(normalized), seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    @discardableResult
    mutating func addEmailAddress(_ raw: String) -> Bool {
        let normalized = SavedAddressStore.normalize(MailAddressParsing.extract(raw))
        guard SavedAddressStore.looksLikeEmail(normalized) else { return false }
        if email == normalized || additionalEmails.contains(normalized) { return false }
        if email.isEmpty {
            email = normalized
        } else {
            additionalEmails.append(normalized)
        }
        return true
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
        if name.isEmpty { return email.isEmpty ? primaryPhoneNumber : email }
        if email.isEmpty { return name }
        return "\(name) <\(email)>"
    }

    /// Name shown in the address book and in pickers.
    var rosterName: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if !email.isEmpty { return email }
        let number = primaryPhoneNumber
        return number.isEmpty ? "Contact" : number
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
        let source = name.isEmpty ? (email.isEmpty ? primaryPhoneNumber : email) : name
        let parts = source.split(whereSeparator: { $0 == " " || $0 == "@" || $0 == "." || $0 == "<" })
        let letters = parts.prefix(2).compactMap { $0.first.map(String.init) }
        return letters.joined().uppercased()
    }

    var searchableBlob: String {
        let phoneBits = phones.map(\.number).joined(separator: " ")
        let addressBits = addresses.map { [$0.street, $0.cityStateZIP, $0.country].joined(separator: " ") }.joined(separator: " ")
        let imBits = instantMessages.map(\.username).joined(separator: " ")
        return (allEmails + [displayName, company, jobTitle, phoneBits, homepageURL, addressBits, imBits, notes])
            .joined(separator: " ")
            .lowercased()
    }
}

/// Addresses collected from compose / send, used for To autofill + contact photos.
@MainActor
final class SavedAddressStore: ObservableObject {
    static let shared = SavedAddressStore()

    @Published private(set) var contacts: [SavedContact] {
        didSet {
            persist()
            rebuildHandleIndex()
        }
    }

    /// Email and phone keys rebuilt whenever `contacts` changes.
    private var handleIndex = HandleIndex()

    /// Contact the Address Book should select the next time it is shown.
    @Published var contactToReveal: UUID?

    func revealInAddressBook(_ contactID: UUID) {
        contactToReveal = contactID
        NotificationCenter.default.post(name: .dagoDeskOpenContact, object: nil)
    }

    /// Convenience: sorted emails (for callers that only need addresses).
    var addresses: [String] {
        Array(Set(contacts.flatMap(\.allEmails))).sorted()
    }

    private enum Keys {
        static let contacts = "dagomail.savedContacts"
        static let addresses = "dagomail.savedAddresses"
    }

    private init() {
        var loaded = Self.loadContacts()
        if Self.consolidateOrganizationContacts(in: &loaded) {
            contacts = loaded.sorted { $0.email < $1.email }
        } else {
            contacts = loaded
        }
        rebuildHandleIndex()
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
        return contacts.first { $0.allEmails.contains(email) }
    }

    /// Match a Messages handle: an email address, or a phone number on the contact.
    /// Group-chat identifiers and phone digit counts outside 7...15 are left unmatched.
    func contact(forHandle raw: String) -> SavedContact? {
        guard let handle = Self.contactHandle(from: raw) else { return nil }
        if handle.contains("@") {
            guard let id = handleIndex.contactIDByEmail[handle] else { return nil }
            return handleIndex.contactsByID[id]
        }
        let digits = Self.phoneDigits(handle)
        return phoneContact(forDigits: digits)
    }

    static func phoneDigits(_ raw: String) -> String {
        raw.filter(\.isNumber)
    }

    /// A Messages handle that can be stored on a contact: an email, or a phone number.
    /// Group-chat identifiers are left out.
    static func contactHandle(from raw: String) -> String? {
        let handle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !handle.isEmpty else { return nil }
        if handle.lowercased().hasPrefix("chat") { return nil }
        if handle.contains("@") {
            let email = normalize(MailAddressParsing.extract(handle))
            return looksLikeEmail(email) ? email : nil
        }
        let digits = phoneDigits(handle)
        guard digits.count >= 7, digits.count <= 15 else { return nil }
        return handle
    }

    /// True when this contact can be saved: it has an email, or it has a phone number.
    static func canStoreContact(email: String, phones: [ContactPhoneEntry], phone: String = "") -> Bool {
        let normalized = normalize(MailAddressParsing.extract(email))
        if looksLikeEmail(normalized) { return true }
        guard normalized.isEmpty else { return false }
        if phones.contains(where: { phoneDigits($0.number).count >= 7 }) { return true }
        return phoneDigits(phone).count >= 7
    }

    /// Same number, including a stored number that omits or adds a country code.
    private static func phoneNumbersMatch(_ stored: String, _ incomingDigits: String) -> Bool {
        let storedDigits = phoneDigits(stored)
        guard storedDigits.count >= 7 else { return false }
        if storedDigits == incomingDigits { return true }
        let storedTail = String(storedDigits.suffix(10))
        let incomingTail = String(incomingDigits.suffix(10))
        return storedTail.count >= 7 && storedTail == incomingTail
    }

    private func phoneContact(forDigits digits: String) -> SavedContact? {
        var bestOrder: Int?
        var bestID: UUID?
        func consider(_ id: UUID?) {
            guard let id, let order = handleIndex.contactOrder[id] else { return }
            if let current = bestOrder, current <= order { return }
            bestOrder = order
            bestID = id
        }
        consider(handleIndex.contactIDByPhoneDigits[digits])
        let tail = String(digits.suffix(10))
        if tail.count >= 7 {
            consider(handleIndex.contactIDByPhoneTail[tail])
        }
        guard let bestID else { return nil }
        return handleIndex.contactsByID[bestID]
    }

    private func rebuildHandleIndex() {
        var next = HandleIndex()
        next.contactsByID.reserveCapacity(contacts.count)
        next.contactOrder.reserveCapacity(contacts.count)
        for (order, contact) in contacts.enumerated() {
            next.contactsByID[contact.id] = contact
            next.contactOrder[contact.id] = order
            for email in contact.allEmails where next.contactIDByEmail[email] == nil {
                next.contactIDByEmail[email] = contact.id
            }
            let numbers = contact.phones.map(\.number) + [contact.phone]
            for number in numbers {
                let digits = Self.phoneDigits(number)
                guard digits.count >= 7 else { continue }
                if next.contactIDByPhoneDigits[digits] == nil {
                    next.contactIDByPhoneDigits[digits] = contact.id
                }
                let tail = String(digits.suffix(10))
                if tail.count >= 7, next.contactIDByPhoneTail[tail] == nil {
                    next.contactIDByPhoneTail[tail] = contact.id
                }
            }
        }
        handleIndex = next
    }

    private struct HandleIndex {
        var contactsByID: [UUID: SavedContact] = [:]
        var contactOrder: [UUID: Int] = [:]
        var contactIDByEmail: [String: UUID] = [:]
        var contactIDByPhoneDigits: [String: UUID] = [:]
        var contactIDByPhoneTail: [String: UUID] = [:]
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
        guard ingest(header: header, into: &next, fromReceivedEmail: false) else { return }
        contacts = next.sorted { $0.email < $1.email }
    }

    /// Mutates `contacts` in place; returns whether anything changed.
    @discardableResult
    private func ingest(
        header: String,
        into contacts: inout [SavedContact],
        fromReceivedEmail: Bool
    ) -> Bool {
        let parts = MailAddressParsing.split(header)
        guard !parts.isEmpty else { return false }
        var changed = false
        for part in parts {
            let email = Self.normalize(MailAddressParsing.extract(part))
            guard Self.looksLikeEmail(email) else { continue }
            let name = MailAddressParsing.displayName(from: part) ?? ""
            if Self.mergeAddress(
                email,
                displayName: name,
                into: &contacts,
                fromReceivedEmail: fromReceivedEmail
            ) {
                changed = true
            }
        }
        return changed
    }

    /// Adds `email` to an existing card when possible (same person / same org domain),
    /// otherwise creates a new contact. Returns whether `contacts` changed.
    @discardableResult
    private static func mergeAddress(
        _ email: String,
        displayName name: String,
        into contacts: inout [SavedContact],
        fromReceivedEmail: Bool
    ) -> Bool {
        if let index = contacts.firstIndex(where: { $0.allEmails.contains(email) }) {
            if contacts[index].displayName.isEmpty, !name.isEmpty {
                contacts[index].displayName = name
                return true
            }
            return false
        }

        let domain = emailDomain(email)
        let personName = personLikeDisplayName(name)
        let roleAddress = isOrganizationalLocalPart(email)

        // Same person name at the same company domain → one card with multiple emails.
        if let personName, let domain, !isPublicMailDomain(domain) {
            if let index = contacts.firstIndex(where: {
                !$0.isCompany
                    && personLikeDisplayName($0.displayName) == personName
                    && $0.allEmails.contains(where: { emailDomain($0) == domain })
            }) {
                return contacts[index].addEmailAddress(email)
            }
        }

        // Role / unlabeled corporate senders (noreply@, support@, “Acme” <info@…>) → one org card.
        if let domain, !isPublicMailDomain(domain), roleAddress || personName == nil {
            if let index = contacts.firstIndex(where: { isOrganizationContact($0, domain: domain) }) {
                var changed = contacts[index].addEmailAddress(email)
                if contacts[index].displayName.isEmpty, !name.isEmpty {
                    contacts[index].displayName = name
                    changed = true
                }
                if contacts[index].company.isEmpty {
                    contacts[index].company = prettyOrganizationName(domain)
                    changed = true
                }
                contacts[index].isCompany = true
                return changed
            }
            contacts.append(
                SavedContact(
                    email: email,
                    displayName: name.isEmpty ? prettyOrganizationName(domain) : name,
                    company: prettyOrganizationName(domain),
                    isCompany: true,
                    createdFromReceivedEmail: fromReceivedEmail
                )
            )
            return true
        }

        // Free-mail or a named person → their own contact.
        contacts.append(
            SavedContact(
                email: email,
                displayName: name,
                company: (domain != nil && !isPublicMailDomain(domain)) ? prettyOrganizationName(domain!) : "",
                createdFromReceivedEmail: fromReceivedEmail
            )
        )
        return true
    }

    private static func isOrganizationContact(_ contact: SavedContact, domain: String) -> Bool {
        let emails = contact.allEmails
        guard emails.contains(where: { emailDomain($0) == domain }) else { return false }
        if contact.isCompany { return true }
        if let companyDomain = emailDomain(contact.email), companyDomain == domain, contact.company.isEmpty {
            // Single-domain card with only role-like addresses → treat as org.
            return emails.allSatisfy { isOrganizationalLocalPart($0) || personLikeDisplayName(contact.displayName) == nil }
        }
        let company = contact.company.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pretty = prettyOrganizationName(domain).lowercased()
        return company == domain || company == pretty || company.contains(pretty)
    }

    /// Collapse existing one-email-per-role duplicates into org cards (and same-name people).
    @discardableResult
    private static func consolidateOrganizationContacts(in contacts: inout [SavedContact]) -> Bool {
        guard contacts.count > 1 else { return false }
        var changed = false
        var i = 0
        while i < contacts.count {
            let current = contacts[i]
            guard let domain = emailDomain(current.email), !isPublicMailDomain(domain) else {
                i += 1
                continue
            }
            let currentIsOrg = current.isCompany
                || isOrganizationalLocalPart(current.email)
                || personLikeDisplayName(current.displayName) == nil
            let currentPerson = personLikeDisplayName(current.displayName)

            var j = i + 1
            while j < contacts.count {
                let other = contacts[j]
                guard other.allEmails.contains(where: { emailDomain($0) == domain }) else {
                    j += 1
                    continue
                }
                let otherPerson = personLikeDisplayName(other.displayName)
                let otherIsOrg = other.isCompany
                    || other.allEmails.allSatisfy { isOrganizationalLocalPart($0) }
                    || otherPerson == nil

                let mergePeople = currentPerson != nil && currentPerson == otherPerson
                let mergeOrgs = currentIsOrg && otherIsOrg
                guard mergePeople || mergeOrgs else {
                    j += 1
                    continue
                }

                for address in other.allEmails {
                    _ = contacts[i].addEmailAddress(address)
                }
                if contacts[i].displayName.isEmpty, !other.displayName.isEmpty {
                    contacts[i].displayName = other.displayName
                }
                if contacts[i].company.isEmpty {
                    contacts[i].company = other.company.isEmpty ? prettyOrganizationName(domain) : other.company
                }
                if contacts[i].jobTitle.isEmpty { contacts[i].jobTitle = other.jobTitle }
                if contacts[i].notes.isEmpty { contacts[i].notes = other.notes }
                if contacts[i].imageFileName == nil { contacts[i].imageFileName = other.imageFileName }
                if other.isCompany || mergeOrgs { contacts[i].isCompany = true }
                if contacts[i].phones.allSatisfy(\.isBlank) { contacts[i].phones = other.phones }
                if contacts[i].addresses.allSatisfy(\.isBlank) { contacts[i].addresses = other.addresses }
                contacts.remove(at: j)
                changed = true
            }
            i += 1
        }
        return changed
    }

    nonisolated private static func emailDomain(_ email: String) -> String? {
        let normalized = normalize(email)
        guard let at = normalized.firstIndex(of: "@") else { return nil }
        let domain = String(normalized[normalized.index(after: at)...])
        return domain.isEmpty ? nil : domain
    }

    /// Gmail / Yahoo / etc. — never collapse into one “organization” card.
    nonisolated private static func isPublicMailDomain(_ domain: String?) -> Bool {
        guard let domain else { return true }
        let publicDomains: Set<String> = [
            "gmail.com", "googlemail.com", "yahoo.com", "ymail.com", "yahoo.co.uk",
            "hotmail.com", "outlook.com", "live.com", "msn.com", "icloud.com", "me.com", "mac.com",
            "aol.com", "protonmail.com", "proton.me", "pm.me", "fastmail.com", "gmx.com", "gmx.net",
            "mail.com", "zoho.com", "yandex.com", "yandex.ru", "qq.com", "163.com", "126.com",
            "hey.com", "tutanota.com", "tutamail.com", "mailfence.com"
        ]
        return publicDomains.contains(domain)
    }

    nonisolated private static func isOrganizationalLocalPart(_ email: String) -> Bool {
        guard let at = email.firstIndex(of: "@") else { return false }
        let local = String(email[..<at])
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
        let roles: Set<String> = [
            "noreply", "donotreply", "nodreply", "noresponse", "automated", "mailerdaemon",
            "postmaster", "support", "help", "helpdesk", "info", "contact", "hello", "hi",
            "sales", "marketing", "newsletter", "news", "notify", "notifications", "notification",
            "alerts", "alert", "billing", "invoice", "invoices", "accounts", "account",
            "admin", "administrator", "office", "team", "service", "services", "customerservice",
            "custserv", "welcome", "updates", "update", "orders", "order", "shipping",
            "feedback", "survey", "security", "privacy", "legal", "hr", "jobs", "careers",
            "press", "media", "webmaster", "hostmaster", "abuse", "root"
        ]
        if roles.contains(local) { return true }
        return local.hasPrefix("noreply") || local.hasPrefix("donotreply")
    }

    /// "Ada Lovelace" / "Ada L." → person; "Acme Inc" / empty → not.
    nonisolated private static func personLikeDisplayName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let lower = name.lowercased()
        let companyHints = ["inc", "llc", "ltd", "corp", "company", "team", "support", "mail", "noreply"]
        if companyHints.contains(where: { lower == $0 || lower.hasSuffix(" \($0)") || lower.hasSuffix(" \($0).") }) {
            return nil
        }
        let parts = name.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count >= 2 else { return nil }
        // Require at least two capitalized-looking tokens (First Last).
        let alphaParts = parts.filter { $0.first?.isLetter == true }
        guard alphaParts.count >= 2 else { return nil }
        return parts.map { $0.lowercased() }.joined(separator: " ")
    }

    nonisolated private static func prettyOrganizationName(_ domain: String) -> String {
        let host = domain.split(separator: ".").first.map(String.init) ?? domain
        guard let first = host.first else { return domain }
        return String(first).uppercased() + host.dropFirst()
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
        let nextPhones = phones ?? contacts[index].phones
        guard Self.canStoreContact(email: newEmail, phones: nextPhones, phone: phone) else { return }
        // Prevent colliding with another contact's email.
        if Self.looksLikeEmail(newEmail),
           contacts.contains(where: { $0.id != id && $0.allEmails.contains(newEmail) }) {
            return
        }
        contacts[index].email = Self.looksLikeEmail(newEmail) ? newEmail : ""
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
        guard Self.canStoreContact(email: newEmail, phones: contact.phones, phone: contact.phone) else { return }
        if Self.looksLikeEmail(newEmail),
           contacts.contains(where: { $0.id != contact.id && $0.allEmails.contains(newEmail) }) {
            return
        }
        var next = contact
        next.email = Self.looksLikeEmail(newEmail) ? newEmail : ""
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
        if let index = contacts.firstIndex(where: { $0.allEmails.contains(email) }) {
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

    /// Creates a contact from a Messages phone number or email. An optional email can be filled in on the new card.
    @discardableResult
    func addContact(fromHandle raw: String, displayName: String, email: String = "") -> SavedContact? {
        guard let handle = Self.contactHandle(from: raw) else { return nil }
        if let existing = contact(forHandle: handle) { return existing }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedEmail = Self.normalize(MailAddressParsing.extract(email))
        if handle.contains("@") {
            add(handle, displayName: name)
            return contact(forEmail: handle)
        }
        if Self.looksLikeEmail(typedEmail), let existing = contact(forEmail: typedEmail) {
            _ = addHandle(handle, toContactID: existing.id)
            if !name.isEmpty, let index = contacts.firstIndex(where: { $0.id == existing.id }),
               contacts[index].displayName.isEmpty {
                contacts[index].displayName = name
            }
            return contact(forHandle: handle)
        }
        let storedEmail = Self.looksLikeEmail(typedEmail) ? typedEmail : ""
        let created = SavedContact(
            email: storedEmail,
            displayName: name,
            phone: handle,
            phones: [ContactPhoneEntry(label: .mobile, number: handle)]
        )
        contacts = (contacts + [created]).sorted { $0.email < $1.email }
        return created
    }

    /// Adds a Messages phone number or email to an existing contact.
    @discardableResult
    func addHandle(_ raw: String, toContactID id: UUID) -> Bool {
        guard let handle = Self.contactHandle(from: raw),
              let index = contacts.firstIndex(where: { $0.id == id }) else { return false }
        if handle.contains("@") {
            let added = contacts[index].addEmailAddress(handle)
            if added {
                contacts = contacts.sorted { $0.email < $1.email }
            }
            return contact(forHandle: handle)?.id == id
        }
        let digits = Self.phoneDigits(handle)
        let numbers = contacts[index].phones.map(\.number) + [contacts[index].phone]
        if numbers.contains(where: { Self.phoneNumbersMatch($0, digits) }) {
            return true
        }
        contacts[index].phones.append(ContactPhoneEntry(label: .mobile, number: handle))
        contacts[index].syncLegacyPhone()
        contacts = contacts
        return true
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
        guard let contact = contacts.first(where: { $0.allEmails.contains(target) }) else { return }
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
                ingest(header: message.to, into: &next, fromReceivedEmail: false)
                ingest(header: message.cc, into: &next, fromReceivedEmail: false)
            case .inbox, .spam, .trash, .custom, .favorite, .account, .accountBox:
                ingest(header: message.from, into: &next, fromReceivedEmail: true)
                ingest(header: message.replyTo, into: &next, fromReceivedEmail: true)
            }
        }
        guard !next.isEmpty else { return }
        _ = Self.consolidateOrganizationContacts(in: &next)
        contacts = next.sorted { $0.email < $1.email }
    }

    /// Learn senders from newly downloaded mail so address-book photos can match inbox rows.
    func rememberSenders(from messages: [MailMessage]) {
        guard !messages.isEmpty else { return }
        var next = contacts
        var changed = false
        for message in messages {
            if ingest(header: message.from, into: &next, fromReceivedEmail: true) { changed = true }
            if ingest(header: message.replyTo, into: &next, fromReceivedEmail: true) { changed = true }
        }
        if Self.consolidateOrganizationContacts(in: &next) { changed = true }
        guard changed else { return }
        contacts = next.sorted { $0.email < $1.email }
    }

    /// One-shot: mark existing contacts that match received-mail senders (legacy data lacked the flag).
    func backfillReceivedEmailOriginsIfNeeded(from messages: [MailMessage]) {
        let key = "dagomail.contacts.backfillReceivedOrigin.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !messages.isEmpty, !contacts.isEmpty else { return }

        var senderEmails = Set<String>()
        for message in messages {
            switch message.folder {
            case .sent, .drafts:
                continue
            case .inbox, .spam, .trash, .custom, .favorite, .account, .accountBox:
                for part in MailAddressParsing.split(message.from)
                    + MailAddressParsing.split(message.replyTo) {
                    let email = Self.normalize(MailAddressParsing.extract(part))
                    if Self.looksLikeEmail(email) {
                        senderEmails.insert(email)
                    }
                }
            }
        }
        guard !senderEmails.isEmpty else { return }

        var next = contacts
        var changed = false
        for index in next.indices where !next[index].createdFromReceivedEmail {
            if next[index].allEmails.contains(where: { senderEmails.contains($0) }) {
                next[index].createdFromReceivedEmail = true
                changed = true
            }
        }
        guard changed else { return }
        contacts = next
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(contacts) {
            UserDefaults.standard.set(data, forKey: Keys.contacts)
        }
        // Keep legacy key in sync for older code paths / recovery.
        let emails = Array(Set(contacts.flatMap(\.allEmails))).sorted()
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
        DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("ContactImages", isDirectory: true)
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
    /// Optional Delete item on the avatar’s right-click menu.
    var onDelete: (() -> Void)? = nil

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
        showsContactMenu && (resolved != nil || !cardEmail.isEmpty)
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
                if let onDelete {
                    Button("Delete", role: .destructive, action: onDelete)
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
                ContactCardView(
                    email: cardEmail,
                    initialDisplayName: cardNameHint,
                    contactID: resolved?.id
                )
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
