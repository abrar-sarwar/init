import Foundation
import Testing
@testable import InItDesignSystem

@Suite("Milo animation state machine")
@MainActor
struct MiloAnimatorTests {
    @Test("Idle to celebration passes through surprise and excitement, then returns to rest")
    func celebrationPath() {
        let plan = MiloReactionPlan(from: .idle, to: .celebrating, resting: .idle, reduceMotion: false)
        #expect(plan.path == [.surprised, .excited, .celebrating, .idle])
        #expect(plan.totalDuration > 2)
    }

    @Test("A chain of reactions reads Idle → Curious → Happy → Celebration → Idle")
    func chain() async {
        let animator = MiloAnimator(resting: .idle, sleep: { _ in await Task.yield() })
        var seen: [MiloAnimationState] = [animator.state]
        for target in [MiloAnimationState.curious, .happy, .celebrating] {
            animator.react(target)
            seen.append(animator.state)
            await animator.finish()
        }
        seen.append(animator.state)
        #expect(seen.first == .idle)
        #expect(seen.contains(.curious))
        #expect(seen.contains(.happy))
        #expect(seen.last == .idle, "every reaction ends back at rest")
        #expect(animator.reactionCount == 3)
    }

    @Test("A sleepy Milo wakes up before reacting")
    func waking() {
        let plan = MiloReactionPlan(from: .sleepy, to: .happy, resting: .idle, reduceMotion: false)
        #expect(plan.path.first == .blinking)
        #expect(plan.path.contains(.happy))
        #expect(plan.settle == .idle)
    }

    @Test("Thinking and listening are held until something replaces them")
    func sustained() async {
        let animator = MiloAnimator(resting: .happy, sleep: { _ in await Task.yield() })
        animator.react(.thinking)
        await animator.finish()
        #expect(animator.state == .thinking)
        #expect(animator.resting == .thinking)
        animator.rest(in: .happy)
        #expect(animator.state == .happy)
    }

    @Test("Reduce Motion keeps the expression and drops the lead-in beats")
    func reduceMotion() async {
        let plan = MiloReactionPlan(from: .idle, to: .celebrating, resting: .idle, reduceMotion: true)
        #expect(plan.path == [.celebrating, .idle], "the meaning survives; the wind-up does not")
        let animator = MiloAnimator(resting: .idle, reduceMotion: true, sleep: { _ in await Task.yield() })
        animator.react(.celebrating)
        #expect(animator.state == .celebrating)
        await animator.finish()
        #expect(animator.state == .idle)
    }

    @Test("A new reaction replaces the one in flight, and settle() stops everything")
    func interruption() async {
        let animator = MiloAnimator(resting: .idle, sleep: { _ in await Task.yield() })
        animator.react(.celebrating)
        animator.react(.concerned)
        #expect(animator.state == .concerned)
        await animator.finish()
        #expect(animator.state == .idle)
        animator.react(.waving)
        animator.settle()
        #expect(animator.state == .idle)
    }

    @Test("Explicit sequences play in order and settle where asked")
    func sequences() async {
        let animator = MiloAnimator(resting: .idle, sleep: { _ in await Task.yield() })
        animator.play([MiloBeat(.waving, for: 1), MiloBeat(.happy, for: 1)], settle: .relaxed)
        #expect(animator.state == .waving)
        await animator.finish()
        #expect(animator.state == .relaxed)
    }

    @Test("Under Reduce Motion a pose holds still: no hop, no sway, no blink, expression intact")
    func stillPose() {
        for state in MiloAnimationState.allCases {
            let pose = MiloPose(state)
            let a = pose.motion(at: 0.4, seed: 3, still: true)
            let b = pose.motion(at: 9.7, seed: 3, still: true)
            #expect(a == b, "\(state) must not change over time when still")
            #expect(a.lift == 0 && a.squash == 0 && !a.isBlinking)
            #expect(a.rotation == pose.tilt, "the resting lean is part of the expression and is kept")
        }
    }

    @Test("Moving poses stay within gentle bounds and neighbours are out of step")
    func motionBounds() {
        let celebrating = MiloPose(.celebrating)
        var lifts: Set<Double> = []
        for step in 0 ..< 60 {
            let sample = celebrating.motion(at: Double(step) / 30, still: false)
            #expect(sample.lift >= 0 && sample.lift <= celebrating.bounce + 0.0001)
            #expect(abs(sample.squash) < 0.1)
            lifts.insert((sample.lift * 1000).rounded())
        }
        #expect(lifts.count > 5, "a celebration actually hops")
        let idle = MiloPose(.idle)
        #expect(idle.motion(at: 1, still: false).lift == 0, "idle only breathes and blinks")
        #expect(celebrating.motion(at: 1, seed: 1, still: false) != celebrating.motion(at: 1, seed: 2, still: false))
    }

    @Test("No state is angry or disappointed, and concern never scowls")
    func supportiveOnly() {
        let names = Set(MiloAnimationState.allCases.map(\.rawValue))
        #expect(names.isDisjoint(with: ["angry", "disappointed", "sad", "ashamed", "annoyed"]))
        let concerned = MiloPose(.concerned)
        #expect(concerned.brows == .worried)
        #expect(concerned.mouth == .wobble)
        #expect(concerned.brows != .determined)
    }

    @Test("Cues from outside the design system map by name and fall back to happy")
    func cues() {
        #expect(MiloAnimationState(cue: "listening") == .listening)
        #expect(MiloAnimationState(cue: "proud") == .proud)
        #expect(MiloAnimationState(cue: "not-a-state") == .happy)
        let required = [
            "idle", "happy", "curious", "thinking", "excited", "celebrating", "focused", "sleepy", "surprised",
            "encouraging", "concerned", "waving", "listening", "proud", "relaxed",
        ]
        for name in required {
            #expect(MiloAnimationState(rawValue: name) != nil, "missing required state \(name)")
        }
    }
}
