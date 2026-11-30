import SwiftUI

/// Mood vocabulary shared with any renderer. Mirrors `InItCore.MiloMood` by raw value so the
/// design system stays free of domain imports.
public enum MiloExpression: String, Sendable, CaseIterable {
    case happy
    case thinking
    case cheering
    case sleepy

    public var animationState: MiloAnimationState {
        switch self {
        case .happy: .happy
        case .thinking: .thinking
        case .cheering: .celebrating
        case .sleepy: .sleepy
        }
    }
}

/// Free looks for Milo. Ids are stored in the user's profile; unknown ids fall back to the default.
public struct MiloStyle: Sendable, Hashable {
    public struct BodyColor: Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
        public let top: ColorValue
        public let bottom: ColorValue
    }

    public enum Outfit: String, Sendable, CaseIterable, Identifiable {
        case classic
        case gym
        case scholar
        case programmer
        case sleepy
        case explorer
        case chef
        case gamer
        case cowboy
        case winter
        case astronaut
        case musician
        case cozy
        public var id: String {
            rawValue
        }

        public var name: String {
            self == .classic ? "Default" : rawValue.capitalized
        }
    }

    public enum Accessory: String, Sendable, CaseIterable, Identifiable {
        case none
        case bow
        case star
        case leaf
        case headphones
        case glasses
        case scarf
        case balloon
        case sunglasses
        case medal
        public var id: String {
            rawValue
        }

        public var name: String {
            self == .none ? "None" : rawValue.capitalized
        }
    }

    public enum Hat: String, Sendable, CaseIterable, Identifiable {
        case none
        case beanie
        case cap
        case flower
        case tophat
        case party
        case crown
        public var id: String {
            rawValue
        }
    }

    public enum Shoes: String, Sendable, CaseIterable, Identifiable {
        case none
        case sneakers
        case boots
        case slippers
        case rainboots
        public var id: String {
            rawValue
        }
    }

    public enum Backdrop: String, Sendable, CaseIterable, Identifiable {
        case none
        case meadow
        case sunset
        case bubbles
        case desk
        case night
        case stage
        public var id: String {
            rawValue
        }
    }

    public enum Decoration: String, Sendable, CaseIterable, Identifiable {
        case none
        case confetti
        case hearts
        case blossoms
        case sunshine
        case leaves
        case snow
        public var id: String {
            rawValue
        }
    }

    public static let bodyColors: [BodyColor] = [
        BodyColor(id: "matcha", name: "Matcha", top: ColorValue(hex: 0xA9D1A6), bottom: ColorValue(hex: 0x6FA06E)),
        BodyColor(id: "peach", name: "Peach", top: ColorValue(hex: 0xF7C4A5), bottom: ColorValue(hex: 0xE2926E)),
        BodyColor(id: "lilac", name: "Lilac", top: ColorValue(hex: 0xCFC0F0), bottom: ColorValue(hex: 0x9A84D6)),
        BodyColor(id: "sky", name: "Sky", top: ColorValue(hex: 0xA9D8E6), bottom: ColorValue(hex: 0x5FA8BE)),
        BodyColor(id: "butter", name: "Butter", top: ColorValue(hex: 0xF6E3A1), bottom: ColorValue(hex: 0xE0BE55)),
        BodyColor(id: "berry", name: "Berry", top: ColorValue(hex: 0xF0A9C0), bottom: ColorValue(hex: 0xD06A8E)),
        BodyColor(id: "oat", name: "Oat", top: ColorValue(hex: 0xF1E4CF), bottom: ColorValue(hex: 0xCDB48E)),
        BodyColor(id: "cocoa", name: "Cocoa", top: ColorValue(hex: 0xC9A27E), bottom: ColorValue(hex: 0x94694A)),
    ]

    public var body: BodyColor
    public var outfit: Outfit
    public var accessory: Accessory
    public var hat: Hat
    public var shoes: Shoes
    public var backdrop: Backdrop
    public var decoration: Decoration
    /// The face Milo wears when nothing in particular is happening. `nil` = let the app decide.
    public var resting: MiloAnimationState?

    public init(
        colorID: String = "matcha",
        outfitID: String = "classic",
        accessoryID: String = "none",
        hatID: String = "none",
        shoesID: String = "none",
        backgroundID: String = "none",
        decorationID: String = "none",
        expressionID: String = "auto"
    ) {
        body = Self.bodyColors.first { $0.id == colorID } ?? Self.bodyColors[0]
        outfit = Outfit(rawValue: outfitID) ?? .classic
        accessory = Accessory(rawValue: accessoryID) ?? .none
        hat = Hat(rawValue: hatID) ?? .none
        shoes = Shoes(rawValue: shoesID) ?? .none
        backdrop = Backdrop(rawValue: backgroundID) ?? .none
        decoration = Decoration(rawValue: decorationID) ?? .none
        resting = MiloAnimationState(rawValue: expressionID)
    }

    public static let classic = MiloStyle()
}

private struct MiloStyleKey: EnvironmentKey {
    static let defaultValue: MiloStyle = .classic
}

public extension EnvironmentValues {
    /// The signed-in user's Milo. Any `MiloAvatarView` without an explicit style wears this.
    var miloStyle: MiloStyle {
        get { self[MiloStyleKey.self] }
        set { self[MiloStyleKey.self] = newValue }
    }
}
