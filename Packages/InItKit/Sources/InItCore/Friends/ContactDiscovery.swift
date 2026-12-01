import Foundation

/// One person from the device's address book, as the person allowed the app to see them. Lives
/// only in memory on the device: it is never stored, and only its normalized emails and phone
/// numbers are sent, once, to be matched.
public struct DeviceContact: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let emails: [String]
    public let phones: [String]

    public init(id: String, name: String, emails: [String], phones: [String]) {
        self.id = id
        self.name = name
        self.emails = emails
        self.phones = phones
    }
}

/// What the system allows the app to read from Contacts.
public enum ContactsAccess: Sendable, Hashable {
    case notDetermined
    /// The person picked some contacts to share; only those are visible.
    case limited
    case authorized
    /// Refused, or turned off later in Settings.
    case denied
    case restricted
    /// No Contacts on this device or build.
    case unavailable

    public var canRead: Bool {
        self == .authorized || self == .limited
    }
}

/// The address book on the device (Contacts framework on iOS).
public protocol ContactBookReading: Sendable {
    func access() async -> ContactsAccess
    /// Asks the system. Only ever called from the person tapping "Find my friends".
    func requestAccess() async -> ContactsAccess
    /// Everyone the app is allowed to see. Empty when access isn't granted.
    func contacts() async -> [DeviceContact]
}

/// An account found from a contact. Carries the account's public profile only; never the email
/// or number that matched.
public struct ContactMatch: Identifiable, Sendable, Hashable, Codable {
    public enum Relationship: String, Sendable, Codable {
        case none
        case friends
        case outgoing
        case incoming
    }

    public let profile: FriendProfile
    public let relationship: Relationship
    /// Which of the submitted contacts this came from.
    public let contactIDs: [String]

    public init(profile: FriendProfile, relationship: Relationship, contactIDs: [String]) {
        self.profile = profile
        self.relationship = relationship
        self.contactIDs = contactIDs
    }

    public var id: UserID {
        profile.id
    }
}

public struct DiscoverySettings: Sendable, Hashable, Codable {
    public var byEmail: Bool
    public var byPhone: Bool
    public var emailVerified: Bool
    public var phoneVerified: Bool

    public init(byEmail: Bool = false, byPhone: Bool = false, emailVerified: Bool = false, phoneVerified: Bool = false) {
        self.byEmail = byEmail
        self.byPhone = byPhone
        self.emailVerified = emailVerified
        self.phoneVerified = phoneVerified
    }
}

public enum ContactDiscoveryError: Error, Sendable, Hashable, LocalizedError {
    case tooMany
    case rateLimited
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .tooMany: "That's more contacts than can be checked at once. Pick fewer and try again."
        case .rateLimited: "You've checked contacts a few times today. Try again tomorrow."
        case .unavailable: "Finding friends from contacts needs an InIt account."
        }
    }
}

/// Matching on the server (migration 0013). Authenticated; nothing sent is stored.
public protocol ContactMatching: Sendable {
    /// - Returns: one row per (list, index) the server matched: "email" or "phone", the position
    ///   in that list, the account found and where the viewer stands with them.
    func match(emails: [String], phones: [String], viewer: UserID) async throws -> [(
        list: String,
        index: Int,
        profile: FriendProfile,
        relationship: ContactMatch.Relationship
    )]
    func settings(viewer: UserID) async throws -> DiscoverySettings
    func setDiscoverable(byEmail: Bool, byPhone: Bool, viewer: UserID) async throws
}

/// Turns address-book entries into the normalized identifiers the server compares, and the
/// server's answer back into contacts. Pure, so the rules are tested.
public enum ContactNormalizer {
    /// At most this many identifiers in one request; the server enforces the same limit.
    public static let maximumIdentifiers = 500

    public static func email(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasSuffix("."), value.count <= 254 else { return nil }
        return value
    }

    /// International form, `+` and digits. A number written without a country code takes the
    /// device's: `callingCode` is the region's code, e.g. "1" for the US or "44" for the UK.
    public static func phone(_ raw: String, callingCode: String?) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        guard digits.count >= 7, digits.count <= 15 else { return nil }
        if trimmed.hasPrefix("+") {
            return "+" + digits
        }
        if trimmed.hasPrefix("00") {
            return "+" + digits.dropFirst(2)
        }
        guard let callingCode, !callingCode.isEmpty else { return nil }
        // A national number may carry a trunk prefix (0 in much of the world) that isn't dialled
        // from abroad; with a "1" country code it is a leading 1.
        var national = Substring(digits)
        if national.hasPrefix(callingCode), digits.count > 10 {
            national = national.dropFirst(callingCode.count)
        } else if national.hasPrefix("0") {
            national = national.dropFirst()
        }
        let full = "+" + callingCode + national
        return full.count <= 16 ? full : nil
    }

    /// The identifiers to send, with which contact each came from. Duplicates are sent once.
    public static func request(
        for contacts: [DeviceContact],
        callingCode: String?
    ) -> (emails: [String], phones: [String], emailOwners: [[String]], phoneOwners: [[String]]) {
        var emails: [String] = []
        var phones: [String] = []
        var emailOwners: [String: [String]] = [:]
        var phoneOwners: [String: [String]] = [:]
        for contact in contacts {
            for raw in contact.emails {
                guard let value = email(raw) else { continue }
                if emailOwners[value] == nil {
                    emails.append(value)
                }
                emailOwners[value, default: []].append(contact.id)
            }
            for raw in contact.phones {
                guard let value = phone(raw, callingCode: callingCode) else { continue }
                if phoneOwners[value] == nil {
                    phones.append(value)
                }
                phoneOwners[value, default: []].append(contact.id)
            }
        }
        // Keep within the server's limit, emails first then phones, in address-book order.
        emails = Array(emails.prefix(maximumIdentifiers))
        phones = Array(phones.prefix(max(0, maximumIdentifiers - emails.count)))
        return (emails, phones, emails.map { emailOwners[$0] ?? [] }, phones.map { phoneOwners[$0] ?? [] })
    }

    /// Groups the server's rows into one match per account, and lists the contacts nobody matched.
    public static func results(
        rows: [(list: String, index: Int, profile: FriendProfile, relationship: ContactMatch.Relationship)],
        emailOwners: [[String]],
        phoneOwners: [[String]],
        contacts: [DeviceContact],
        viewer: UserID
    ) -> (matches: [ContactMatch], unmatched: [DeviceContact]) {
        var byAccount: [UserID: (FriendProfile, ContactMatch.Relationship, Set<String>)] = [:]
        for row in rows where row.profile.id != viewer {
            let owners = row.list == "email" ? emailOwners : phoneOwners
            guard owners.indices.contains(row.index) else { continue }
            var entry = byAccount[row.profile.id] ?? (row.profile, row.relationship, [])
            entry.2.formUnion(owners[row.index])
            byAccount[row.profile.id] = entry
        }
        let matched = byAccount.values.flatMap(\.2)
        let matches = byAccount.values
            .map { ContactMatch(profile: $0.0, relationship: $0.1, contactIDs: $0.2.sorted()) }
            .sorted { $0.profile.displayName.localizedCaseInsensitiveCompare($1.profile.displayName) == .orderedAscending }
        let unmatched = contacts.filter { !matched.contains($0.id) && !($0.emails.isEmpty && $0.phones.isEmpty) }
        return (matches, unmatched)
    }
}
