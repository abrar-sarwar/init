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

    @Test("The counter runs evenly from Day 1 to Day 365")
    func dayText() {
        #expect(TimelapseTimeline.dayText(atAge: 0) == "Day 1")
        #expect(TimelapseTimeline.dayText(atAge: 3) == "Day 183", "halfway through the story is halfway through the year")
        #expect(TimelapseTimeline.dayText(atAge: 6) == "Day 365")
        var last = 0.0
        for step in stride(from: 0.0, through: 6.0, by: 0.05) {
            let day = TimelapseTimeline.day(atAge: step)
            #expect(day >= last)
            last = day
        }
    }

    @Test("The ending is one continuous story of about fifteen seconds, narrated at every stage")
    func combinedStory() {
        let t = TimelapseTimeline()
        // Default: Day 365 by about 11 s and the button by about 15 s, including the garden flourish.
        #expect(abs(t.arrival(of: 6) - 11.0) < 0.6)
        #expect(t.buttonAt < 15)
        // A few short facts, hedged, one at a time, then the closing words take over.
        #expect(TimelapseTimeline.narration.map(\.milestone) == [0, 2, 4])
        #expect(t.narration(atAge: 0) == "Big changes start as small, repeated actions.")
        #expect(t.narration(atAge: 1.5) == "Big changes start as small, repeated actions.", "a fact holds until the next one")
        #expect(t.narration(atAge: 2)?.contains("around two months") == true)
        #expect(t.narration(atAge: 4.5)?.contains("cheering you on") == true)
        #expect(t.narration(atAge: 5.6) == nil, "the end belongs to the closing words")
        let all = TimelapseTimeline.narration.map(\.line).joined(separator: " ").lowercased()
        #expect(!all.contains("guarantee") && !all.contains("always") && !all.contains("will "), "facts stay hedged")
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
