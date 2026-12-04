import Foundation

/// Something Milo may remember. Nothing becomes a memory silently: a memory is proposed, and only
/// memories the person approves are ever used. People can read, edit and delete every one.
///
/// Layers (docs/ai/memory-system.md):
/// 1. short-term conversation: the last few turns, sent with a request and kept on this device;
/// 2. `.preference`: something the person told Milo and chose to keep;
/// 3. `.pattern`: derived on the device from their own history (never by a model);
/// 4. `.goalContext`: about a current goal;
/// 5. `.longTerm`: anything else they chose to keep.
public struct MiloMemory: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case preference
        case pattern
        case goalContext = "goal_context"
        case longTerm = "long_term"
    }

    public enum Source: String, Codable, Sendable {
        case userStated = "user_stated"
        case userEdited = "user_edited"
        case derivedOnDevice = "derived_on_device"
    }

    public enum Consent: String, Codable, Sendable {
        case proposed
        case approved
    }

    public let id: UUID
    public let ownerID: UserID
    public var kind: Kind
    public var content: String
    public var source: Source
    public var confidence: Double?
    public var consent: Consent
    public let createdAt: Date
    public var updatedAt: Date
    public var expiresAt: Date?

    public static let maxLength = 160

    public init(
        id: UUID = UUID(), ownerID: UserID, kind: Kind, content: String, source: Source, confidence: Double? = nil,
        consent: Consent = .proposed, createdAt: Date, updatedAt: Date? = nil, expiresAt: Date? = nil
    ) {
        self.id = id
        self.ownerID = ownerID
        self.kind = kind
        self.content = String(content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        self.source = source
        self.confidence = confidence.map { min(1, max(0, $0)) }
        self.consent = consent
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.expiresAt = expiresAt
    }

    public func isUsable(at now: Date) -> Bool {
        consent == .approved && (expiresAt.map { $0 > now } ?? true) && !content.isEmpty
    }
}

public enum MiloMemoryError: Error, Sendable, Equatable {
    case notOwner
    case sensitive
    case empty
}

/// The person's memories. Every method is scoped to an owner; implementations must refuse to read
/// or change anyone else's (the server enforces it with row-level security as well).
public protocol MiloMemoryRepository: Sendable {
    func memories(ownedBy owner: UserID) async throws -> [MiloMemory]
    func save(_ memory: MiloMemory, by owner: UserID) async throws
    func delete(_ id: UUID, by owner: UserID) async throws
    func deleteAll(ownedBy owner: UserID) async throws
}

/// What may be proposed as a memory at all.
public enum MiloMemoryPolicy {
    /// Topics that are never saved automatically, even as a proposal: health conditions, medication,
    /// mental health, substances, sexuality, religion, politics, money trouble, other people.
    private static let sensitive = [
        #"\b(diagnos|depress|anxiety|adhd|bipolar|ocd|ptsd|therap|medicat|pill|dose|pregnan|cancer|diabet|disorder)"#,
        #"\b(suicid|self[- ]?harm|trauma|abuse|addict|relapse|rehab|alcohol|drunk|drug|weed|vap|smok|nicotine)"#,
        #"\b(gay|lesbian|bisexual|trans|queer|religio|church|mosque|pray|politic|vote|debt|bankrupt|salary)"#,
        #"\b(my (wife|husband|partner|boyfriend|girlfriend|mom|dad|mother|father|sister|brother|friend|boss))"#,
        #"\b\d{3}[-. ]?\d{3}[-. ]?\d{4}\b"#, #"@[a-z0-9.-]+\.[a-z]{2,}"#,
    ]

    public static func isSensitive(_ text: String) -> Bool {
        sensitive.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// A memory proposal from an explicit request ("remember that I prefer evening workouts"), or nil.
    /// Never from ordinary conversation, and never for sensitive topics.
    public static func proposal(fromMessage message: String, owner: UserID, now: Date) -> MiloMemory? {
        let pattern = #"^\s*(?:please\s+)?(?:remember|note|keep in mind)\s+(?:that\s+)?(.{3,160})$"#
        guard let range = message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let matched = String(message[range])
        let content = matched
            .replacingOccurrences(
                of: #"^\s*(?:please\s+)?(?:remember|note|keep in mind)\s+(?:that\s+)?"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard content.count >= 3, !isSensitive(content) else { return nil }
        let sentence = content.prefix(1).uppercased() + content.dropFirst()
        return MiloMemory(ownerID: owner, kind: .preference, content: sentence, source: .userStated, consent: .proposed, createdAt: now)
    }
}
