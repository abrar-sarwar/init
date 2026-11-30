import Foundation

/// What Milo is doing. The vocabulary every renderer (this shape-based one today, a Rive file
/// later) has to support.
public enum MiloAnimationState: String, Sendable, CaseIterable, Identifiable {
    case idle
    case blinking
    case happy
    case celebrating
    case thinking
    case curious
    case sleepy
    case focused
    case encouraging
    case excited
    case concerned
    case waving

    public var id: String {
        rawValue
    }

    public var displayName: String {
        rawValue.capitalized
    }

    /// States with no strong meaning of their own, which the user's chosen resting face may replace.
    public var isNeutral: Bool {
        self == .idle || self == .happy
    }
}

/// A renderer-independent description of one animation state: which face to draw and how to move.
/// `MiloAvatarView` draws it with shapes; a different renderer can map the same values to a rig.
public struct MiloPose: Sendable, Hashable {
    public enum Eyes: Sendable, Hashable { case open, wide, closed, line, sparkle, arcs, lookUp, lookSide, determined }
    public enum Mouth: Sendable, Hashable { case soft, smile, openSmile, flat, sideFlat, smallO, frown }
    public enum Brows: Sendable, Hashable { case none, raised, worried, determined }
    public enum Arms: Sendable, Hashable { case hidden, wave, bothUp, oneUp }
    public enum Effect: Sendable, Hashable { case none, zzz, sparkles, question, dots }

    public var eyes: Eyes
    public var mouth: Mouth
    public var brows: Brows
    public var arms: Arms
    public var effect: Effect
    /// Resting lean, in degrees.
    public var tilt: Double
    /// Vertical hop, as a fraction of Milo's size.
    public var bounce: Double
    /// Side-to-side rock, in degrees.
    public var sway: Double
    /// Seconds for one half of the movement loop.
    public var period: Double
    public var blinks: Bool

    public init(_ state: MiloAnimationState) {
        brows = .none
        arms = .hidden
        effect = .none
        tilt = 0
        bounce = 0
        sway = 0
        period = 2.4
        blinks = true
        switch state {
        case .idle:
            eyes = .open
            mouth = .soft
        case .blinking:
            eyes = .closed
            mouth = .soft
            blinks = false
        case .happy:
            eyes = .open
            mouth = .smile
        case .celebrating:
            eyes = .sparkle
            mouth = .openSmile
            arms = .bothUp
            effect = .sparkles
            bounce = 0.05
            sway = 3
            period = 0.5
            blinks = false
        case .thinking:
            eyes = .lookUp
            mouth = .sideFlat
            brows = .raised
            effect = .dots
            tilt = -4
        case .curious:
            eyes = .lookSide
            mouth = .smallO
            brows = .raised
            effect = .question
            tilt = 6
        case .sleepy:
            eyes = .line
            mouth = .smallO
            effect = .zzz
            period = 3.2
            blinks = false
        case .focused:
            eyes = .determined
            mouth = .flat
            brows = .determined
            period = 3
        case .encouraging:
            eyes = .arcs
            mouth = .smile
            arms = .oneUp
            bounce = 0.02
            period = 0.8
            blinks = false
        case .excited:
            eyes = .wide
            mouth = .openSmile
            arms = .bothUp
            bounce = 0.04
            period = 0.35
        case .concerned:
            eyes = .open
            mouth = .frown
            brows = .worried
            tilt = -3
        case .waving:
            eyes = .open
            mouth = .smile
            arms = .wave
            period = 0.45
        }
    }

    /// True when the pose moves at all beyond breathing. Under Reduce Motion nothing loops.
    public var isLively: Bool {
        bounce > 0 || sway > 0 || arms == .wave
    }
}
