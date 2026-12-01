import CoreGraphics
import Foundation

/// What the onboarding garden shows, as one value.
///
/// The garden is a picture of where someone is in onboarding, so it is computed from what they
/// have actually done (the interests they picked, the goal they saved, the step they're on) and
/// never animated on its own. Going back a step, resuming tomorrow or reopening the app gives the
/// same picture for the same answers; there is no separate animation state to fall out of step.
public struct GardenState: Sendable, Hashable {
    /// One leaf per thing the person wants to grow. `id` keeps a leaf the same leaf when others
    /// come and go, so removing one interest takes away that leaf and no other.
    public struct Leaf: Sendable, Hashable, Identifiable {
        public let id: String
        /// Which of the garden's leaf colours to use. Stable for an interest.
        public let tone: Int
        /// The interest's own accent, drawn as the leaf's vein.
        public let accent: GardenPalette.Accent

        public init(id: String, tone: Int, accent: GardenPalette.Accent) {
            self.id = id
            self.tone = tone
            self.accent = accent
        }
    }

    /// The seed is in the soil.
    public var isPlanted: Bool
    /// How far the stem has grown, 0 (nothing above ground) to 1 (full height).
    public var growth: Double
    public var leaves: [Leaf]
    /// A bud at the top: the first goal exists.
    public var hasBud: Bool
    /// A cane and twine for the vine to climb: the person chose how often they'll show up.
    public var hasSupport: Bool
    /// Other peas sitting nearby: the social part of onboarding. 0...3.
    public var companions: Int
    /// The companions have come together in a pod with Milo.
    public var companionsTogether: Bool
    /// A pea pod on the vine: the very end.
    public var hasPod: Bool

    public init(
        isPlanted: Bool = false,
        growth: Double = 0,
        leaves: [Leaf] = [],
        hasBud: Bool = false,
        hasSupport: Bool = false,
        companions: Int = 0,
        companionsTogether: Bool = false,
        hasPod: Bool = false
    ) {
        self.isPlanted = isPlanted
        self.growth = min(1, max(0, growth))
        self.leaves = leaves
        self.hasBud = hasBud
        self.hasSupport = hasSupport
        self.companions = min(3, max(0, companions))
        self.companionsTogether = companionsTogether
        self.hasPod = hasPod
    }

    /// Bare soil: before anything is planted.
    public static let empty = GardenState()

    /// Where along the stem (0 at the soil, 1 at the top) leaf `index` of `count` sits. Leaves
    /// alternate sides and spread over what has grown, so a few leaves are not crowded at the
    /// bottom and many still fit.
    public static func leafPosition(index: Int, count: Int, growth: Double) -> Double {
        guard count > 0 else { return 0 }
        let top = max(0.3, growth - 0.08)
        let bottom = 0.2
        let step = count == 1 ? 0 : (top - bottom) / Double(count - 1)
        return count == 1 ? min(top, 0.42) : bottom + step * Double(index)
    }

    /// How tall the stem is for a number of leaves before anything else adds to it.
    public static func growth(forLeaves count: Int) -> Double {
        count == 0 ? 0.16 : min(0.82, 0.3 + 0.045 * Double(count))
    }
}

/// The garden's colours. A small, fixed palette: soil, two paper creams, a few greens and the
/// accents interest illustrations share. Nothing here follows the app theme, because the garden
/// is an illustration, the same in every theme.
public enum GardenPalette {
    public enum Accent: Int, Sendable, Hashable, CaseIterable {
        case tomato
        case mustard
        case sky
        case plum
        case terracotta
        case sage

        public var color: ColorValue {
            switch self {
            case .tomato: ColorValue(hex: 0xD9634C)
            case .mustard: ColorValue(hex: 0xE0A93B)
            case .sky: ColorValue(hex: 0x6FA6C9)
            case .plum: ColorValue(hex: 0x8A6BA8)
            case .terracotta: ColorValue(hex: 0xC27C52)
            case .sage: ColorValue(hex: 0x86A879)
            }
        }
    }

    /// Outlines and line work across every illustration: a deep green-brown, never black.
    public static let ink = ColorValue(hex: 0x2E3A26)
    public static let paper = ColorValue(hex: 0xFBF6E9)
    public static let paperShade = ColorValue(hex: 0xEFE6CF)
    public static let soil = ColorValue(hex: 0x8C6A4A)
    public static let soilDark = ColorValue(hex: 0x6E5139)
    public static let soilLight = ColorValue(hex: 0xA88563)
    public static let stem = ColorValue(hex: 0x4F7A33)
    public static let leaves: [ColorValue] = [
        ColorValue(hex: 0x7DB24A),
        ColorValue(hex: 0x5E9A3F),
        ColorValue(hex: 0x95C062),
        ColorValue(hex: 0x6AA24E),
    ]
    public static let pod = ColorValue(hex: 0x8CBF57)
    public static let podShade = ColorValue(hex: 0x6C9C40)
    public static let bud = ColorValue(hex: 0xC9B3E6)
    public static let budShade = ColorValue(hex: 0x9C83C2)
    public static let cane = ColorValue(hex: 0xC9A66B)
    public static let twine = ColorValue(hex: 0x9A7B4F)
}
