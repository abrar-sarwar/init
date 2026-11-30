import Foundation

/// A strongly typed identifier. `Identifier<Goal>` and `Identifier<Circle>` are distinct types,
/// so they can never be mixed up at a call site.
public struct Identifier<Entity>: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(UUID.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String {
        rawValue.uuidString
    }
}

/// Phantom tag for user identifiers (a user is the authenticated account; `UserProfile` is its public face).
public enum UserTag: Sendable {}
public typealias UserID = Identifier<UserTag>
