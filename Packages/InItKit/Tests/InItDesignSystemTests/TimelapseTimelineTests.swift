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
        #expect(TimelapseTimeline.dayText(atAge: 1) == "Day 7")
        #expect(TimelapseTimeline.dayText(atAge: 2) == "Day 30")
        #expect(TimelapseTimeline.dayText(atAge: 3) == "Day 66")
        #expect(TimelapseTimeline.dayText(atAge: 4) == "Day 100")
        #expect(TimelapseTimeline.dayText(atAge: 5) == "Day 180")
        #expect(TimelapseTimeline.dayText(atAge: 6) == "Day 365")
    }

    @Test("The ending is one continuous story of about fifteen seconds, narrated at every stage")
    func combinedStory() {
        let t = TimelapseTimeline()
        // Default: Day 365 by about 11 s and the button by about 15 s, including the garden flourish.
        #expect(abs(t.arrival(of: 6) - 11.0) < 0.6)
        #expect(t.buttonAt < 15)
        // A handful of short title cards, in order, none of them a fact or a claim.
        #expect(TimelapseTimeline.narration.map(\.milestone) == [0, 2, 4, 6])
        #expect(t.narration(atAge: 0) == "Every adventure begins with a seed.")
        #expect(t.narration(atAge: 1.5) == "Every adventure begins with a seed.", "a card holds until the next one")
        #expect(t.narration(atAge: 2) == "Keep showing up.")
        #expect(t.narration(atAge: 4.5) == "Bring your people along.")
        #expect(t.narration(atAge: 6) == "Look how far you could go.")
        let all = TimelapseTimeline.narration.map(\.line).joined(separator: " ").lowercased()
        #expect(!all.contains("two months") && !all.contains("habit"), "no unsupported claims about habits")
        // The counter advances continuously: never jumps and never goes back.
        var last = 0.0
        for step in stride(from: 0.0, through: 6.0, by: 0.05) {
            let day = TimelapseTimeline.day(atAge: step)
            #expect(day >= last)
            last = day
        }
    }

    @Test("The camera only ever zooms out, which the cached back and front layers rely on")
    func cameraNeverZoomsIn() {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)] {
            var last = LifetimeCamera(age: 0, size: size).scale
            for step in stride(from: 0.0, through: 6.0, by: 0.01) {
                let scale = LifetimeCamera(age: step, size: size).scale
                #expect(scale <= last + 0.0001, "zoomed in at age \(step) on \(size)")
                last = scale
            }
        }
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
