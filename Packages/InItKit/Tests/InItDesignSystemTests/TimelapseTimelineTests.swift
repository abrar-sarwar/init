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
}
