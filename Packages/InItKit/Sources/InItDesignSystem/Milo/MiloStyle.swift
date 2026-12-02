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
    /// A flat three-tone body: the main fill, a darker shade for the underside, feet and arms, and a
    /// lighter tone for the highlight. No gradients.
    public struct BodyColor: Sendable, Hashable, Identifiable {
        public let id: String
        public let name: String
        public let fill: ColorValue
        public let shade: ColorValue
        public let light: ColorValue

        /// Kept for swatches drawn before the body went flat.
        public var top: ColorValue {
            light
        }

        public var bottom: ColorValue {
            shade
        }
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
        case runner
        case bookworm
        case photographer
        case artist
        case linguist
        case founder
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
        case ember
        case podpin
        case sweatband
        case charm
        case lei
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
        case laurel
        case canopy
        case gradcap
        case frostcap
        case tulip
        case acorn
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
        case hikers
        case trailblazers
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
        case summit
        case firstlight
        case garden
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
        case fireflies
        case lanterns
        public var id: String {
            rawValue
        }
    }

    /// Ids are stable: they are stored on profiles and shared with other members' devices.
    public static let bodyColors: [BodyColor] = [
        BodyColor(
            id: "matcha", name: "Pea green",
            fill: ColorValue(hex: 0xA9D56B), shade: ColorValue(hex: 0x86BE4F), light: ColorValue(hex: 0xCDE89B)
        ),
        BodyColor(
            id: "peach",
            name: "Peach",
            fill: ColorValue(hex: 0xF5B48E),
            shade: ColorValue(hex: 0xE2926E),
            light: ColorValue(hex: 0xFBD3BC)
        ),
        BodyColor(
            id: "lilac",
            name: "Lilac",
            fill: ColorValue(hex: 0xC4B2EE),
            shade: ColorValue(hex: 0x9F8ADB),
            light: ColorValue(hex: 0xDED3F7)
        ),
        BodyColor(
            id: "sky",
            name: "Sky",
            fill: ColorValue(hex: 0x9FD3EA),
            shade: ColorValue(hex: 0x6DB3CF),
            light: ColorValue(hex: 0xC9E8F4)
        ),
        BodyColor(
            id: "butter",
            name: "Butter",
            fill: ColorValue(hex: 0xF2DA7E),
            shade: ColorValue(hex: 0xDDBE4F),
            light: ColorValue(hex: 0xF9EBB3)
        ),
        BodyColor(
            id: "berry",
            name: "Berry",
            fill: ColorValue(hex: 0xF0A0BC),
            shade: ColorValue(hex: 0xD7719A),
            light: ColorValue(hex: 0xF8C9D9)
        ),
        BodyColor(
            id: "oat",
            name: "Oat",
            fill: ColorValue(hex: 0xEBDCC3),
            shade: ColorValue(hex: 0xCDB48E),
            light: ColorValue(hex: 0xF6EEDF)
        ),
        BodyColor(
            id: "cocoa",
            name: "Cocoa",
            fill: ColorValue(hex: 0xC19A76),
            shade: ColorValue(hex: 0x96704F),
            light: ColorValue(hex: 0xDDBE9F)
        ),
    ]

    public var body: BodyColor
    public var outfit: Outfit
    public var accessory: Accessory
    public var hat: Hat
    public var shoes: Shoes
    public var backdrop: Backdrop
    public var decoration: Decoration
    /// Milo's signature leaf. A Milo drawn without an account (a friend in an illustration) has it;
    /// a new account's Milo does not until he earns it.
    public var hasHeadLeaf: Bool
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
        expressionID: String = "auto",
        headLeafID: String = "firstLeaf"
    ) {
        body = Self.bodyColors.first { $0.id == colorID } ?? Self.bodyColors[0]
        outfit = Outfit(rawValue: outfitID) ?? .classic
        accessory = Accessory(rawValue: accessoryID) ?? .none
        hat = Hat(rawValue: hatID) ?? .none
        shoes = Shoes(rawValue: shoesID) ?? .none
        backdrop = Backdrop(rawValue: backgroundID) ?? .none
        decoration = Decoration(rawValue: decorationID) ?? .none
        hasHeadLeaf = headLeafID == "firstLeaf"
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
