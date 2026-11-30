import CoreGraphics
import Foundation

/// Where everything in a pod goes, for a given number of visible Milos and a given width.
///
/// A pod is a shallow smile: two pointed tips level with each other and a body that sags between
/// them. Milos sit along that sag with the front of the shell covering their feet. All of it is
/// plain geometry so it can be tested without drawing anything.
public struct PodLayout: Sendable, Hashable {
    public struct Slot: Sendable, Hashable {
        /// Centre of the Milo's body, in the pod's own coordinate space (origin top-left).
        public let center: CGPoint
        public let size: CGFloat
        /// A small lean so a row of Milos doesn't look stamped.
        public let rotation: Double
        /// Draw order: the middle of the pod sits in front.
        public let zIndex: Double
    }

    /// The most Milos a pod ever draws individually. Larger circles show a subset and a count.
    public static let maximumVisible = 8
    /// How many a large circle shows before the "+N more" count takes over.
    public static let representativeCount = 5
    public static let defaultMaximumPeaSize: CGFloat = 76
    /// Below this a face stops being readable.
    public static let minimumPeaSize: CGFloat = 20

    /// Distance between neighbouring Milos, in pea sizes. Under 1, so they overlap a little.
    static let pitch: CGFloat = 0.8
    /// The share of the pod's length the Milos may occupy; the tips taper too much to seat anyone.
    static let seatedSpan: CGFloat = 0.7
    /// How soon the shell fills out after a tip, as a share of its length. Smaller is plumper.
    static let shoulder: CGFloat = 0.16

    public let count: Int
    public let peaSize: CGFloat
    public let size: CGSize
    public let slots: [Slot]
    /// Y of the two tips.
    public let tipY: CGFloat
    /// How far each curve dips at the centre, measured down from the tips.
    public let topDip: CGFloat
    public let seatDip: CGFloat
    public let lipDip: CGFloat
    public let bottomDip: CGFloat

    public init(count: Int, availableWidth: CGFloat, maximumPeaSize: CGFloat = PodLayout.defaultMaximumPeaSize) {
        let n = max(0, count)
        self.count = n
        let width = max(availableWidth, 1)
        // An empty pod is drawn as if it had room for three.
        let seats = CGFloat(max(n, n == 0 ? 3 : 1))
        let lengthInPeas = max(2.3, (seats - 1) * Self.pitch / Self.seatedSpan + 0.9)
        let pea = min(maximumPeaSize, width / lengthInPeas)
        peaSize = pea
        let podWidth = pea * lengthInPeas
        // Long pods curve gently; short ones can afford a rounder belly.
        let sag = min(pea * 0.42, podWidth * 0.07)
        tipY = pea * 0.7
        seatDip = sag
        topDip = sag - pea * 0.26
        lipDip = sag + pea * 0.2
        bottomDip = sag + pea * 0.6
        size = CGSize(width: podWidth, height: tipY + bottomDip + pea * 0.06)

        var slots: [Slot] = []
        let span = CGFloat(max(n - 1, 0)) * pea * Self.pitch
        let startX = (podWidth - span) / 2
        for index in 0 ..< n {
            let x = startX + CGFloat(index) * pea * Self.pitch
            // Distance from the centre of the row, 0 in the middle and 1 at either end.
            let edge = n > 1 ? abs(CGFloat(index) - CGFloat(n - 1) / 2) / (CGFloat(n - 1) / 2) : 0
            let scale = 1 - 0.1 * edge
            let y = tipY + Self.dip(seatDip, atX: x, width: podWidth)
            let lean = Double(x / podWidth - 0.5) * 12 + (index.isMultiple(of: 2) ? 1.5 : -1.5)
            slots.append(Slot(center: CGPoint(x: x, y: y), size: pea * scale, rotation: n == 1 ? 0 : lean, zIndex: Double(1 - edge)))
        }
        self.slots = slots
    }

    // MARK: The pod's profile

    /// The curve every edge of the pod follows: level at both tips, `depth` lower at the centre, and
    /// full almost straight away so the shell is plump rather than a thin crescent. A cubic Bézier
    /// whose two control points sit `shoulder` in from each tip.
    static func controlDepth(for depth: CGFloat) -> CGFloat {
        depth / 0.75
    }

    /// How far the curve has dropped at horizontal position `x`.
    static func dip(_ depth: CGFloat, atX x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let target = min(max(x / width, 0), 1)
        let a = shoulder
        // x(t) is monotonic, so bisection finds the parameter for this x.
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0 ..< 24 {
            let t = (low + high) / 2
            let u = 1 - t
            let position = 3 * u * u * t * a + 3 * u * t * t * (1 - a) + t * t * t
            if position < target {
                low = t
            } else {
                high = t
            }
        }
        let t = (low + high) / 2
        return 3 * controlDepth(for: depth) * t * (1 - t)
    }

    /// How many members to draw individually, and how many are left for the "+N more" count.
    ///
    /// Up to `maximumVisible` are all drawn when they fit at a readable size. Beyond that, or when
    /// the space is too tight, a representative handful is drawn and the rest are counted, so the
    /// number shown always adds up to the real membership.
    public static func visibleCount(
        memberCount: Int,
        availableWidth: CGFloat,
        minimumPeaSize: CGFloat = PodLayout.minimumPeaSize
    ) -> (visible: Int, overflow: Int) {
        let total = max(0, memberCount)
        guard total > 0 else { return (0, 0) }
        var visible = total > maximumVisible ? representativeCount : total
        while visible > 1, PodLayout(count: visible, availableWidth: availableWidth).peaSize < minimumPeaSize {
            visible -= 1
        }
        return (visible, total - visible)
    }
}
