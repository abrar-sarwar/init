import Foundation
import SwiftUI
import Testing
@testable import InItDesignSystem

/// How much the time-lapse costs per frame. `ImageRenderer` draws the same `Canvas` on the CPU, so
/// this is a stable, repeatable proxy for the work each animation frame asks of the device (the
/// device's GPU makes the real frame cheaper). Set `INIT_PERF=1` to print the numbers.
@Suite("Time-lapse cost per frame")
@MainActor
struct LifetimePerformanceTests {
    static func medianMilliseconds(age: Double, frames: Int = 11, scale: CGFloat = 1) -> Double {
        let leaves = GardenState(leaves: (0 ..< 4).map { GardenState.Leaf(id: "l\($0)", tone: $0, accent: .sage) }).leaves
        var samples: [Double] = []
        for i in 0 ..< frames {
            let start = CFAbsoluteTimeGetCurrent()
            let renderer = ImageRenderer(content: LifetimeScene(leaves: leaves, age: age, time: Double(i) * 0.13).frame(
                width: 390,
                height: 844
            ))
            renderer.scale = scale
            _ = renderer.cgImage
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        return samples.sorted()[samples.count / 2]
    }

    @Test("One-time crowd placement")
    func placementCost() {
        // The first access places every Milo (a search for a free spot each); it runs on the main
        // thread when the time-lapse first draws, so it must stay small.
        let start = CFAbsoluteTimeGetCurrent()
        let count = LifetimeLayout.sprites.count
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        if ProcessInfo.processInfo.environment["INIT_PERF"] != nil {
            print("PERF placement of \(count) Milos: \(String(format: "%.1f", ms)) ms")
        }
        #expect(ms < 40, "placing the crowd took \(ms) ms")
    }

    @Test("Frame cost and element counts at each milestone")
    func frameCost() {
        var lines: [String] = []
        for age in [0.0, 2, 4, 5, 6] {
            let ms = Self.medianMilliseconds(age: age)
            let ms3 = Self.medianMilliseconds(age: age, scale: 3)
            lines
                .append(
                    "age \(age): \(String(format: "%.1f", ms)) ms @1x, \(String(format: "%.1f", ms3)) ms @3x, Milos \(LifetimeLayout.miloCount(age: age))"
                )
        }
        if ProcessInfo.processInfo.environment["INIT_PERF"] != nil {
            print("PERF " + lines.joined(separator: " | "))
        }
        // A generous ceiling: the whole sequence is allowed no frame slower than this on the CPU path.
        #expect(Self.medianMilliseconds(age: 6) < 120)
    }

    @Test("The crowd is bounded")
    func crowdBounded() {
        #expect(LifetimeLayout.sprites.count <= 64, "a few dozen friends, not hundreds")
        #expect(LifetimeLayout.miloCount(age: 6) <= 64)
    }
}
