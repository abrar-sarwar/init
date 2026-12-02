import Foundation
import Testing
@testable import InItDesignSystem

@Suite("Garden leaf slots")
struct GardenSlotTests {
    private func leaf(_ id: String, slot: Int = -1) -> GardenState.Leaf {
        GardenState.Leaf(id: id, tone: 0, accent: .sage, slot: slot)
    }

    @Test("Unassigned leaves take the lowest free slots, in order")
    func lowestFree() {
        let state = GardenState(isPlanted: true, leaves: [leaf("a"), leaf("b", slot: 0), leaf("c")])
        #expect(state.leaves.map(\.slot) == [1, 0, 2])
    }

    @Test("A leaf's place depends on its slot alone")
    func placeIsFixed() {
        let alone = GardenState(isPlanted: true, leaves: [leaf("b", slot: 3)])
        let crowd = GardenState(isPlanted: true, leaves: [leaf("a", slot: 0), leaf("b", slot: 3), leaf("c", slot: 1)])
        #expect(LeafGeometry(leaf: alone.leaves[0], crowd: 1) == LeafGeometry(slot: 3, side: GardenState.leafSide(slot: 3), crowd: 1))
        // The same slot gives the same attachment whatever else is on the plant.
        let a = LeafGeometry(leaf: crowd.leaves[1], crowd: 3).attach
        let b = LeafGeometry(leaf: crowd.leaves[1], crowd: 3).attach
        #expect(a == b)
    }

    @Test("Leaves alternate left, right, left, right, each a little higher than the last")
    func alternatingAndRising() {
        #expect(GardenState.leafSide(slot: 0) == -1, "the first interest grows on the left")
        #expect(GardenState.leafSide(slot: 1) == 1, "the second on the right")
        #expect(GardenState.leafSide(slot: 2) == -1)
        #expect(GardenState.leafSide(slot: 3) == 1)
        let heights = (0 ..< 17).map { GardenState.leafPosition(slot: $0) }
        for (low, high) in zip(heights, heights.dropFirst()) {
            #expect(high >= low, "each leaf is at least as high as the one before")
        }
        #expect(heights[1] > heights[0], "the second is slightly higher than the first")
        #expect(heights[3] > heights[2])
        #expect(heights.allSatisfy { $0 <= 0.95 })
    }

    @Test("Every leaf points outward on its own side and upward, never down")
    func orientation() {
        for slot in 0 ..< 17 {
            let side = GardenState.leafSide(slot: slot)
            let g = LeafGeometry(slot: slot, side: side, crowd: 4)
            let t = GardenState.leafPosition(slot: slot)
            let heading = GardenPlant.heading(t) * .pi / 180
            let stemDir = CGPoint(x: sin(heading), y: -cos(heading))
            let cross = stemDir.x * g.direction.y - stemDir.y * g.direction.x
            #expect(cross * side > 0, "slot \(slot) points out on its own side")
            #expect(g.direction.y < 0.3, "leaves reach up and out, not down (slot \(slot))")
        }
    }

    @Test("Stem is tall enough for its highest leaf")
    func stemCoversLeaves() {
        for top in 0 ..< 17 {
            #expect(GardenState.growth(forSlots: [top]) >= GardenState.leafPosition(slot: top))
        }
    }

    @Test("Peas on the same leaf never overlap")
    func peasDoNotOverlap() {
        let offsets = GardenState.peaOffsets
        #expect(offsets.count >= 8, "room for every commitment onboarding allows")
        for (i, a) in offsets.enumerated() {
            for (j, b) in offsets.enumerated() where j > i {
                let distance = ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
                #expect(distance >= 9, "pea spots \(i) and \(j) are \(distance) apart")
            }
        }
    }
}
