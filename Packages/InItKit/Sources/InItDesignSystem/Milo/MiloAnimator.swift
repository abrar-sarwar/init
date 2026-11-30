import Foundation
import Observation

/// One step of a reaction: hold this state for this long.
public struct MiloBeat: Sendable, Hashable {
    public let state: MiloAnimationState
    /// Seconds.
    public let duration: Double

    public init(_ state: MiloAnimationState, for duration: Double) {
        self.state = state
        self.duration = duration
    }
}

/// How Milo gets from one state to another, and where he ends up afterwards.
///
/// Reactions are short sequences rather than hard cuts: a celebration is led by a beat of
/// surprise, a sleepy Milo blinks awake before doing anything else. The plan is plain data so it
/// can be tested, and so the same choreography drives any renderer.
public struct MiloReactionPlan: Sendable, Hashable {
    public let beats: [MiloBeat]
    /// The state Milo rests in once the beats have played.
    public let settle: MiloAnimationState

    /// How long a reaction is held before settling, by how big the moment is.
    static func hold(for state: MiloAnimationState) -> Double {
        switch state {
        case .celebrating: 2.2
        case .excited, .proud, .waving, .encouraging: 1.6
        case .surprised: 0.9
        case .thinking, .listening, .focused, .sleepy, .relaxed: 0
        default: 1.3
        }
    }

    /// States that stay until something else replaces them (Milo keeps thinking while a reply loads).
    static func isSustained(_ state: MiloAnimationState) -> Bool {
        hold(for: state) == 0
    }

    /// - Parameters:
    ///   - current: what Milo is doing now.
    ///   - target: the reaction to play.
    ///   - resting: what he returns to. Sustained targets become the new resting state instead.
    ///   - reduceMotion: skips the lead-in beats. The reaction itself is still shown, because the
    ///     expression carries meaning, and is then settled without any extra movement.
    public init(from current: MiloAnimationState, to target: MiloAnimationState, resting: MiloAnimationState, reduceMotion: Bool) {
        var beats: [MiloBeat] = []
        if !reduceMotion, current != target {
            beats.append(contentsOf: Self.leadIn(from: current, to: target))
        }
        if Self.isSustained(target) {
            self.beats = beats
            settle = target
        } else {
            beats.append(MiloBeat(target, for: Self.hold(for: target)))
            self.beats = beats
            settle = resting
        }
    }

    /// The beats that carry Milo from one state into another.
    static func leadIn(from current: MiloAnimationState, to target: MiloAnimationState) -> [MiloBeat] {
        var beats: [MiloBeat] = []
        if current == .sleepy {
            // Wake up first.
            beats.append(MiloBeat(.blinking, for: 0.22))
            beats.append(MiloBeat(.surprised, for: 0.3))
        }
        switch target {
        case .celebrating:
            if current != .excited, current != .surprised {
                beats.append(MiloBeat(.surprised, for: 0.22))
            }
            if current != .excited {
                beats.append(MiloBeat(.excited, for: 0.34))
            }
        case .proud, .encouraging:
            if current == .thinking || current == .concerned || current == .focused {
                beats.append(MiloBeat(.happy, for: 0.24))
            }
        case .happy:
            if current == .thinking || current == .concerned {
                beats.append(MiloBeat(.curious, for: 0.26))
            }
        default:
            break
        }
        return beats
    }

    /// Every state the plan passes through, in order, ending on the settle state.
    public var path: [MiloAnimationState] {
        beats.map(\.state) + [settle]
    }

    public var totalDuration: Double {
        beats.reduce(0) { $0 + $1.duration }
    }
}

/// Runs reactions over time: Milo's animation state machine.
///
/// A screen owns one animator per Milo, shows `state` in a `MiloAvatarView`, and calls `react(_:)`
/// when something happens. A new reaction replaces the one in flight. It holds no domain logic:
/// what counts as worth reacting to is decided elsewhere.
@MainActor
@Observable
public final class MiloAnimator {
    public private(set) var state: MiloAnimationState
    /// What Milo does when nothing is happening.
    public private(set) var resting: MiloAnimationState
    /// Counts completed and replaced reactions; useful as an animation trigger.
    public private(set) var reactionCount = 0
    public var reduceMotion: Bool
    private var running: Task<Void, Never>?
    private let sleep: @Sendable (Double) async -> Void

    /// - Parameter sleep: injectable clock so tests run instantly.
    public init(
        resting: MiloAnimationState = .idle,
        reduceMotion: Bool = false,
        sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        state = resting
        self.resting = resting
        self.reduceMotion = reduceMotion
        self.sleep = sleep
    }

    /// Changes what Milo returns to. Takes effect immediately if he is at rest.
    public func rest(in newResting: MiloAnimationState) {
        let wasResting = running == nil && state == resting
        resting = newResting
        if wasResting {
            state = newResting
        }
    }

    /// Plays a reaction, then settles. Returns the plan that was started.
    @discardableResult
    public func react(_ target: MiloAnimationState) -> MiloReactionPlan {
        let plan = MiloReactionPlan(from: state, to: target, resting: resting, reduceMotion: reduceMotion)
        if MiloReactionPlan.isSustained(target) {
            resting = target
        }
        run(plan)
        return plan
    }

    /// Plays an explicit sequence, then settles on `settle` (the resting state by default).
    public func play(_ beats: [MiloBeat], settle: MiloAnimationState? = nil) {
        run(MiloReactionPlan(beats: beats, settle: settle ?? resting))
    }

    /// Stops anything in flight and goes straight to rest.
    public func settle() {
        running?.cancel()
        running = nil
        state = resting
    }

    /// Waits for the reaction in flight to finish. For tests and for sequencing scenes.
    public func finish() async {
        await running?.value
    }

    private func run(_ plan: MiloReactionPlan) {
        running?.cancel()
        reactionCount += 1
        guard let first = plan.beats.first else {
            running = nil
            state = plan.settle
            return
        }
        // The first beat shows at once, so a reaction is never a frame late.
        state = first.state
        let sleep = sleep
        running = Task { [weak self] in
            for (index, beat) in plan.beats.enumerated() {
                if index > 0 {
                    guard !Task.isCancelled else { return }
                    self?.state = beat.state
                }
                await sleep(beat.duration)
            }
            guard !Task.isCancelled else { return }
            self?.state = plan.settle
            self?.running = nil
        }
    }
}

extension MiloReactionPlan {
    init(beats: [MiloBeat], settle: MiloAnimationState) {
        self.beats = beats
        self.settle = settle
    }
}
