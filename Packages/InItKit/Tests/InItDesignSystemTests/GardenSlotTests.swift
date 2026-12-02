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
        let a = LeafGeometry(leaf: alone.leaves[0], crowd: 1)
        let b = LeafGeometry(leaf: crowd.leaves[1], crowd: 3)
        #expect(a == b)
    }

    @Test("Every slot has two sides and the slots rise monotonically")
    func sidesAndHeights() {
        #expect(GardenState.leafSides == [1, -1], "every node has a leaf on each side")
        let heights = (0 ..< 17).map { GardenState.leafPosition(slot: $0) }
        #expect(heights == heights.sorted())
        #expect(heights.allSatisfy { $0 <= 0.95 })
    }

    @Test("Right-hand leaves point right of the stem and left-hand leaves point left")
    func orientation() {
        for slot in 0 ..< 17 {
            for side in GardenState.leafSides {
                let g = LeafGeometry(leaf: leaf("x", slot: slot), side: side, crowd: 4)
                // Out from the stem horizontally relative to where the stem is heading.
                let t = GardenState.leafPosition(slot: slot)
                let heading = GardenPlant.heading(t) * .pi / 180
                let stemDir = CGPoint(x: sin(heading), y: -cos(heading))
                let cross = stemDir.x * g.direction.y - stemDir.y * g.direction.x
                #expect(cross * side > 0, "slot \(slot)")
                #expect(g.direction.y < 0.3, "leaves reach up and out, not down (slot \(slot))")
            }
        }
    }

    @Test("Stem is tall enough for its highest leaf")
    func stemCoversLeaves() {
        for top in 0 ..< 17 {
            #expect(GardenState.growth(forSlots: [top]) >= GardenState.leafPosition(slot: top))
        }
    }
}
