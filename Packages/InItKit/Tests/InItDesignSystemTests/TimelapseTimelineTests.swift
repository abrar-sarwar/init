import Foundation
import Testing
@testable import InItDesignSystem

@Suite("Onboarding time-lapse timeline")
struct TimelapseTimelineTests {
    @Test("Full sequence runs about 8 to 12 seconds; reduced motion is shorter but reaches every milestone")
    func durations() {
        let full = TimelapseTimeline()
        let reduced = TimelapseTimeline(reduceMotion: true)
        #expect((8 ... 12).contains(full.growthDuration))
        #expect(reduced.growthDuration < full.growthDuration)
        #expect(reduced.age(at: reduced.growthDuration) == 6)
        for step in 1 ... 6 {
            #expect(abs(reduced.age(at: reduced.arrival(of: step) + 0.01) - Double(step)) < 0.01)
        }
    }

    @Test("Age never goes backwards and lands on each milestone")
    func monotonic() {
        let timeline = TimelapseTimeline()
        var previous = -1.0
        for i in 0 ... 400 {
            let age = timeline.age(at: Double(i) * 0.04)
            #expect(age >= previous)
            previous = age
        }
        for step in 1 ... 6 {
            #expect(abs(timeline.age(at: timeline.arrival(of: step)) - Double(step)) < 0.0001)
        }
    }

    @Test("The button comes after both messages, which come after the growth")
    func ordering() {
        let t = TimelapseTimeline()
        #expect(t.growthDuration < t.firstMessageAt)
        #expect(t.firstMessageAt < t.secondMessageAt)
        #expect(t.secondMessageAt < t.buttonAt)
    }

    @Test("The counter reads the milestone days exactly")
    func dayText() {
        #expect(TimelapseTimeline.dayText(atAge: 0) == "Day 1")
        #expect(TimelapseTimeline.dayText(atAge: 1) == "Day 5")
        #expect(TimelapseTimeline.dayText(atAge: 4) == "Day 100")
        #expect(TimelapseTimeline.dayText(atAge: 5) == "Day 1,000")
        #expect(TimelapseTimeline.dayText(atAge: 6) == "Day 1,000,000,000")
    }

    @Test("The crowd only grows, and the branches are stable")
    func stability() {
        var count = 0
        for step in stride(from: 0.0, through: 6.0, by: 0.25) {
            let now = LifetimeLayout.miloCount(age: step)
            #expect(now >= count)
            count = now
        }
        #expect(LifetimeLayout.branches.map(\.t) == LifetimeLayout.branches.map(\.t).sorted())
        #expect(LifetimeLayout.branches == LifetimeLayout.branches)
    }

    @Test("The person's own Milo is always fully in view, and the crowd never stands on him")
    func userMiloFits() {
        // Phones from a compact 375 pt to the largest, tall and narrow ones included.
        for screen in [
            CGSize(width: 375, height: 667),
            CGSize(width: 393, height: 852),
            CGSize(width: 402, height: 874),
            CGSize(width: 440, height: 956)
        ] {
            for step in stride(from: 0.0, through: 6.0, by: 0.25) {
                let camera = LifetimeCamera(age: step, size: screen)
                let size = 78 * LifetimeLayout.spriteScale(age: step)
                let x = LifetimeLayout.userMiloX(age: step)
                let left = camera.screen(x: x - size / 2, y: 0).x
                let right = camera.screen(x: x + size / 2, y: 0).x
                #expect(left >= 0, "Milo cropped at the left at age \(step) on \(screen)")
                #expect(right <= screen.width)
            }
        }
        for sprite in LifetimeLayout.sprites {
            let m = LifetimeLayout.spriteScale(age: sprite.spawns)
            let user = LifetimeLayout.userMiloX(age: sprite.spawns)
            // Close behind him is fine only in the back rows, never on top of him.
            if sprite.ground < 20 * m {
                #expect(abs(sprite.x - user) > 20 * m, "Milo \(sprite.index) stands on the person's Milo")
            }
        }
    }
}
