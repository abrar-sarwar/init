import Foundation

/// What Milo is doing. The vocabulary every renderer (this shape-based one today, a rigged file
/// later) has to support. Raw values are stable: they are stored as a user's chosen resting face
/// and exchanged with the interaction engine in `InItCore`.
///
/// There is deliberately no angry or disappointed state. `concerned` is "I'm here with you", never
/// "you let me down".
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
    case walking
    case surprised
    case listening
    case proud
    case relaxed
    /// Sitting on the ground, legs out in front.
    case sitting
    /// Tipping a little watering can over something just in front of him.
    case watering
    /// Holding a seed out in both hands.
    case carrying
    /// Crouched, pressing something into the soil.
    case planting
    /// Sitting back and looking at something growing beside him.
    case watching
    /// Both arms up and bent: "getting stronger".
    case flexing
    /// Moving to music: arms and body on the beat.
    case grooving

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

    /// Loose lookup for cues that come from outside the design system. Unknown names read as happy.
    public init(cue: String) {
        self = MiloAnimationState(rawValue: cue) ?? .happy
    }
}

/// A renderer-independent description of one animation state: which face to draw and how to move.
/// `MiloAvatarView` draws it with shapes; a different renderer can map the same values to a rig.
public struct MiloPose: Sendable, Hashable {
    public enum Eyes: Sendable, Hashable {
        /// Tall dark ovals with a glint.
        case open
        /// Bigger and rounder.
        case wide
        /// A closed lid, mid-blink.
        case closed
        /// Heavy, nearly shut.
        case sleepy
        /// Happy upward arcs.
        case arcs
        /// Star-shaped, for the biggest moments.
        case stars
        case lookUp
        case lookSide
        /// Lowered lids under set brows.
        case determined
        /// Looking down at something at his feet.
        case lookDown
    }

    public enum Mouth: Sendable, Hashable {
        case soft
        case smile
        case openSmile
        case flat
        case sideFlat
        case smallO
        /// A small uneven line. Worry, never a scowl.
        case wobble
        /// A wide closed grin.
        case grin
    }

    public enum Brows: Sendable, Hashable { case none, raised, worried, determined, lifted }

    public enum Arms: Sendable, Hashable {
        /// Hanging loosely at the sides.
        case rest
        case wave
        case bothUp
        case oneUp
        /// One hand near the chin.
        case chin
        /// Hands on hips.
        case hips
        /// Held slightly out, open.
        case open
        /// Tucked away (asleep, or too small to draw).
        case hidden
        /// Both hands together in front, holding something out.
        case carry
        /// One arm out, tipping a watering can; the other at his side.
        case water
        /// Both hands down in front, pressing into the soil.
        case plant
        /// Both arms raised and bent at the elbow.
        case flex
        /// Arms bent and pumping on the beat.
        case groove
        /// Leaning back on both hands.
        case leanBack
    }

    /// What is under him.
    public enum Legs: Sendable, Hashable {
        case stand
        /// Sitting, feet out in front.
        case sit
        /// Knees bent, low to the ground.
        case crouch
    }

    /// Something held in his hands.
    public enum Prop: Sendable, Hashable {
        case none
        case seed
        case wateringCan
    }

    public enum Effect: Sendable, Hashable { case none, zzz, sparkles, question, dots, exclaim, soundWaves, shine }

    public var eyes: Eyes
    public var mouth: Mouth
    public var brows: Brows
    public var arms: Arms
    public var effect: Effect
    /// Shows the soft cheek marks.
    public var cheeks: Bool
    /// Resting lean, in degrees.
    public var tilt: Double
    /// Vertical hop, as a fraction of Milo's size.
    public var bounce: Double
    /// Side-to-side rock, in degrees.
    public var sway: Double
    /// Seconds for one hop or one half of a rock.
    public var period: Double
    public var blinks: Bool
    public var walks: Bool
    public var legs: Legs
    public var prop: Prop
    /// Seconds for one beat of a gesture the arms repeat (pouring, pumping, pressing). 0 = none.
    public var gesturePeriod: Double

    public init(_ state: MiloAnimationState) {
        brows = .none
        arms = .rest
        legs = .stand
        prop = .none
        gesturePeriod = 0
        effect = .none
        cheeks = false
        tilt = 0
        bounce = 0
        sway = 0
        period = 2.4
        blinks = true
        walks = false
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
            cheeks = true
        case .celebrating:
            eyes = .arcs
            mouth = .openSmile
            arms = .bothUp
            bounce = 0.105
            sway = 2.5
            period = 0.84
            blinks = false
        case .thinking:
            eyes = .lookUp
            mouth = .sideFlat
            brows = .raised
            arms = .chin
            effect = .dots
            tilt = -5
        case .curious:
            eyes = .lookSide
            mouth = .smallO
            brows = .raised
            tilt = 7
        case .sleepy:
            eyes = .sleepy
            mouth = .smallO
            arms = .hidden
            effect = .zzz
            tilt = 4
            period = 3.4
            blinks = false
        case .focused:
            eyes = .determined
            mouth = .soft
            brows = .determined
            arms = .hips
            period = 3
        case .encouraging:
            eyes = .arcs
            mouth = .smile
            arms = .oneUp
            cheeks = true
            bounce = 0.035
            period = 0.8
            blinks = false
        case .excited:
            eyes = .wide
            mouth = .openSmile
            arms = .bothUp
            cheeks = true
            bounce = 0.07
            period = 0.4
        case .concerned:
            eyes = .open
            mouth = .wobble
            brows = .worried
            arms = .open
            tilt = -3
        case .waving:
            eyes = .open
            mouth = .smile
            arms = .wave
            cheeks = true
            tilt = 3
            period = 0.5
        case .walking:
            eyes = .lookSide
            mouth = .soft
            walks = true
            sway = 2
            tilt = -4
            period = 0.7
        case .surprised:
            eyes = .wide
            mouth = .smallO
            brows = .lifted
            arms = .open
            effect = .exclaim
            bounce = 0.02
            period = 1.2
        case .listening:
            eyes = .open
            mouth = .soft
            brows = .lifted
            arms = .open
            effect = .soundWaves
            tilt = 9
            sway = 1.5
            period = 1.4
        case .proud:
            eyes = .arcs
            mouth = .grin
            arms = .hips
            tilt = -2
            blinks = false
        case .relaxed:
            eyes = .closed
            mouth = .smile
            arms = .rest
            tilt = -4
            sway = 1.2
            period = 3.2
            blinks = false
        case .sitting:
            eyes = .open
            mouth = .soft
            arms = .leanBack
            legs = .sit
            tilt = -2
        case .watering:
            eyes = .lookDown
            mouth = .smile
            arms = .water
            prop = .wateringCan
            tilt = 4
            gesturePeriod = 1.6
        case .carrying:
            eyes = .open
            mouth = .smile
            arms = .carry
            prop = .seed
            cheeks = true
            walks = true
            sway = 1.5
            period = 0.8
        case .planting:
            eyes = .lookDown
            mouth = .smallO
            brows = .lifted
            arms = .plant
            legs = .crouch
            prop = .seed
            tilt = 6
            gesturePeriod = 1.1
        case .watching:
            eyes = .lookSide
            mouth = .smile
            arms = .leanBack
            legs = .sit
            cheeks = true
            tilt = -5
            period = 3.6
            sway = 0.8
        case .flexing:
            eyes = .determined
            mouth = .grin
            brows = .determined
            arms = .flex
            tilt = 2
            gesturePeriod = 0.7
        case .grooving:
            eyes = .arcs
            mouth = .smile
            arms = .groove
            cheeks = true
            bounce = 0.03
            sway = 4
            period = 0.55
            gesturePeriod = 0.55
            blinks = false
        }
    }

    /// True when the pose moves at all beyond breathing. Under Reduce Motion nothing loops.
    public var isLively: Bool {
        bounce > 0 || sway > 0 || arms == .wave || gesturePeriod > 0 || walks
    }
}

// MARK: - Motion sampling

/// The pose's movement at one instant. Pure maths so a test can pin it down and so any renderer
/// (a `TimelineView` here) gets identical motion.
public struct MiloMotionSample: Sendable, Hashable {
    /// Upward travel as a fraction of Milo's size (0 = on the ground).
    public var lift: Double
    /// Extra horizontal scale; vertical scale moves the opposite way to keep the volume.
    public var squash: Double
    public var rotation: Double
    public var breath: Double
    public var isBlinking: Bool
    /// Degrees the waving arm is raised from the shoulder.
    public var waveAngle: Double
    public var stride: Double = 0
    /// −1…1: where a repeated arm gesture is in its beat (a pour, a pump, a press).
    public var gesture: Double = 0

    public static let rest = MiloMotionSample(lift: 0, squash: 0, rotation: 0, breath: 0, isBlinking: false, waveAngle: 44)
}

public extension MiloPose {
    /// - Parameters:
    ///   - time: seconds on any steady clock.
    ///   - seed: de-synchronises several Milos shown together so they don't blink and bob in unison.
    ///   - still: Reduce Motion, or a static rendering. Returns the pose's resting frame.
    func motion(at time: Double, seed: Int = 0, still: Bool) -> MiloMotionSample {
        guard !still else {
            return MiloMotionSample(lift: 0, squash: 0, rotation: tilt, breath: 0, isBlinking: false, waveAngle: 44)
        }
        let offset = Double(abs(seed) % 97) * 0.37
        let t = time + offset
        var sample = MiloMotionSample.rest
        sample.breath = sin(t * 2 * .pi / 3.4)
        if bounce > 0 {
            let phase = (t / period).truncatingRemainder(dividingBy: 1)
            let height = sin(phase * .pi)
            sample.lift = bounce * height
            // Squash while on the ground, stretch a touch at the top of the hop.
            sample.squash = 0.07 * pow(1 - height, 4) - 0.025 * height
        }
        sample.rotation = tilt + (sway > 0 ? sway * sin(t * .pi / period) : 0)
        if walks {
            sample.stride = sin(t * 2 * .pi / period)
            sample.lift = 0.022 * abs(sample.stride)
        }
        if arms == .wave {
            sample.waveAngle = 44 + 20 * sin(t * 2 * .pi / period)
        }
        if gesturePeriod > 0 {
            sample.gesture = sin(t * 2 * .pi / gesturePeriod)
        }
        if blinks {
            let cycle = t.truncatingRemainder(dividingBy: 3.7)
            sample.isBlinking = cycle < 0.13
        }
        return sample
    }
}
