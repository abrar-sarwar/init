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
        /// The fixed place on the stem this leaf grows from (its height, and which side). A leaf
        /// keeps its slot for as long as it exists, so other leaves coming and going never move
        /// it. Negative means "not assigned yet": `GardenState` gives it the lowest free slot.
        public let slot: Int

        public init(id: String, tone: Int, accent: GardenPalette.Accent, slot: Int = -1) {
            self.id = id
            self.tone = tone
            self.accent = accent
            self.slot = slot
        }
    }

    /// One pea per commitment. Like a leaf it has an `id` (the goal's) and a fixed `slot`, so removing
    /// one commitment never moves another's pea.
    public struct Pea: Sendable, Hashable, Identifiable {
        public let id: String
        /// The slot of the leaf (the interest) this pea hangs beside, or `nil` when it belongs to none.
        public let anchorSlot: Int?
        /// Its place among the peas of that interest: stable until it is removed.
        public let index: Int
        public let accent: GardenPalette.Accent

        public init(id: String, anchorSlot: Int?, index: Int, accent: GardenPalette.Accent) {
            self.id = id
            self.anchorSlot = anchorSlot
            self.index = index
            self.accent = accent
        }
    }

    /// The seed is in the soil.
    public var isPlanted: Bool
    /// How far the stem has grown, 0 (nothing above ground) to 1 (full height).
    public var growth: Double
    public var leaves: [Leaf]
    /// Commitments, as peas in pods on the vine.
    public var peas: [Pea]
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

    /// Who else is in the garden, following how the person wants to grow: nobody yet, Milo tending
    /// the plant on his own, two friends who walk in with plants of their own, or a small community.
    public enum Gathering: Sendable, Hashable {
        case none
        case alone
        case friends
        case circle
    }

    public var gathering: Gathering

    public init(
        isPlanted: Bool = false,
        growth: Double = 0,
        leaves: [Leaf] = [],
        peas: [Pea] = [],
        hasBud: Bool = false,
        hasSupport: Bool = false,
        companions: Int = 0,
        companionsTogether: Bool = false,
        hasPod: Bool = false,
        gathering: Gathering = .none
    ) {
        self.isPlanted = isPlanted
        self.growth = min(1, max(0, growth))
        self.leaves = Self.assignSlots(leaves)
        self.peas = peas
        self.hasBud = hasBud
        self.hasSupport = hasSupport
        self.companions = min(3, max(0, companions))
        self.companionsTogether = companionsTogether
        self.hasPod = hasPod
        self.gathering = gathering
    }

    /// Bare soil: before anything is planted.
    public static let empty = GardenState()

    /// Gives every leaf without a slot the lowest slot nobody else holds. Leaves that already have
    /// one are untouched, which is what keeps a leaf where it grew.
    static func assignSlots(_ leaves: [Leaf]) -> [Leaf] {
        var taken = Set(leaves.map(\.slot).filter { $0 >= 0 })
        return leaves.map { leaf in
            guard leaf.slot < 0 else { return leaf }
            var slot = 0
            while taken.contains(slot) {
                slot += 1
            }
            taken.insert(slot)
            return Leaf(id: leaf.id, tone: leaf.tone, accent: leaf.accent, slot: slot)
        }
    }

    /// Where along the stem (0 at the soil, 1 at the top) a slot sits. Depends on the slot alone.
    public static func leafPosition(slot: Int) -> Double {
        min(0.95, 0.17 + 0.062 * Double(max(0, slot)))
    }

    /// Which side of the stem a slot is on: -1 left, +1 right. The first leaf grows on the left, the
    /// second on the right, a little higher, and so on up the stem, so the plant fills out evenly.
    public static func leafSide(slot: Int) -> Double {
        slot.isMultiple(of: 2) ? -1 : 1
    }

    /// Where a pea hangs, relative to the branchlet of the leaf it belongs to (`x` is outward along
    /// the leaf's side). Eight spots, each at least one pea's width from every other, so peas that
    /// belong to the same interest never overlap.
    public static let peaOffsets: [(x: Double, y: Double)] = [
        (0, 10), (10, 8), (5, 19), (15, 17), (-5, 20), (24, 9), (-12, 12), (14, 27),
    ]

    public static func peaOffset(index: Int) -> (x: Double, y: Double) {
        peaOffsets[min(max(0, index), peaOffsets.count - 1)]
    }

    /// A small, fixed difference in each slot's angle (degrees) and length (factor), so the plant
    /// looks grown rather than stamped. Derived from the slot, never random.
    public static func leafVariation(slot: Int, side: Double = 1) -> (angle: Double, length: Double) {
        let h = ((slot &* 2 &+ (side > 0 ? 0 : 1)) &* 2_654_435_761) & 0xFFFF
        return (Double(h % 13) - 6, 0.92 + Double((h / 13) % 17) / 100)
    }

    /// How tall the stem is once the highest of `slots` is on it.
    public static func growth(forSlots slots: [Int]) -> Double {
        guard let top = slots.max() else { return 0.16 }
        return min(1, max(0.3, leafPosition(slot: top) + 0.1))
    }

    /// How tall the stem is for a number of leaves before anything else adds to it.
    public static func growth(forLeaves count: Int) -> Double {
        growth(forSlots: Array(0 ..< count))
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
