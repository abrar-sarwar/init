import SwiftUI

// The handful of hand-tuned shapes Milo and his pod are built from. All are resolution-free paths.

/// Milo's body: a pea that leans.
///
/// Nearly round, as a pea is, but not a circle: a touch narrower and further left at the top,
/// fuller on the lower right, and flatter underneath so he sits with some weight. That small lean
/// is what makes him a character at every size, from the hero of onboarding to a dot in a pod.
/// The same path clips every outfit.
public struct PeaBodyShape: InsettableShape {
    private var inset: CGFloat = 0

    public init() {}

    public func inset(by amount: CGFloat) -> PeaBodyShape {
        var copy = self
        copy.inset += amount
        return copy
    }

    /// Where his tendril grows from, as a fraction of the shape's width and height.
    public static let crown = CGPoint(x: 0.5, y: 0.012)

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let w = r.width, h = r.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + x * w, y: r.minY + y * h)
        }
        var path = Path()
        path.move(to: p(0.47, 0.01))
        // Over the top and down a full right side to its widest point, just below the middle.
        path.addCurve(to: p(0.99, 0.52), control1: p(0.78, 0.0), control2: p(0.99, 0.22))
        // The heavy lower right, then a flatter base he sits on.
        path.addCurve(to: p(0.52, 0.995), control1: p(0.99, 0.81), control2: p(0.8, 0.998))
        path.addCurve(to: p(0.01, 0.56), control1: p(0.22, 0.992), control2: p(0.015, 0.84))
        // The left side climbs a little steeper, so the top sits left of centre.
        path.addCurve(to: p(0.47, 0.01), control1: p(0.005, 0.24), control2: p(0.2, 0.02))
        path.closeSubpath()
        return path
    }
}

/// Milo's arms and legs: soft noodles from a shoulder or hip to a hand or foot, bent through one
/// control point. Points are in units of Milo's size, measured from the middle of his body.
struct MiloLimbs: Shape {
    struct Segment: Hashable {
        var start: CGPoint
        var bend: CGPoint
        var end: CGPoint
    }

    var segments: [Segment]
    var size: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let origin = CGPoint(x: rect.midX, y: rect.midY)
        func at(_ point: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + point.x * size, y: origin.y + point.y * size)
        }
        for segment in segments {
            path.move(to: at(segment.start))
            path.addQuadCurve(to: at(segment.end), control: at(segment.bend))
        }
        return path
    }
}

/// Round ends for the limbs: hands, or feet when `stretch` makes them oval.
struct MiloEnds: Shape {
    var points: [CGPoint]
    var radius: CGFloat
    var stretch: CGFloat = 1
    var size: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for point in points {
            let center = CGPoint(x: rect.midX + point.x * size, y: rect.midY + point.y * size)
            let rx = radius * size * stretch, ry = radius * size
            path.addEllipse(in: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
        }
        return path
    }
}

/// What grows from the top of Milo's head: a pea tendril, curling into a little spiral, with one
/// small leaf at its base. Peas climb by their tendrils; this is the one thing about him that says
/// "pea" and nothing else. It hides under a hat.
struct MiloSprout: View {
    let s: CGFloat
    /// Degrees the tendril leans, from his movement.
    let lean: Double
    let droops: Bool
    static let stem = Color(red: 0.33, green: 0.5, blue: 0.2)
    static let leaf = Color(red: 0.49, green: 0.7, blue: 0.27)

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MiloTendril()
                .stroke(Self.stem, style: StrokeStyle(lineWidth: max(1, s * 0.024), lineCap: .round, lineJoin: .round))
                .frame(width: s * 0.2, height: s * 0.24)
            LeafShape()
                .fill(Self.leaf)
                .overlay(LeafShape().stroke(Self.stem, lineWidth: max(0.75, s * 0.01)))
                .frame(width: s * 0.13, height: s * 0.065)
                .scaleEffect(x: -1)
                .rotationEffect(.degrees(droops ? -10 : 28), anchor: .trailing)
                .offset(x: -s * 0.115, y: -s * 0.035)
        }
        .frame(width: s * 0.2, height: s * 0.24, alignment: .bottomLeading)
        .rotationEffect(.degrees(lean + (droops ? 25 : 0)), anchor: .bottomLeading)
    }
}

/// A short stem rising from the bottom-left corner of its frame and winding into a spiral.
struct MiloTendril: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * w, y: rect.minY + y * h)
        }
        var path = Path()
        path.move(to: p(0.02, 1))
        path.addCurve(to: p(0.42, 0.3), control1: p(0.0, 0.6), control2: p(0.12, 0.3))
        // One and a half turns, tightening.
        path.addCurve(to: p(0.92, 0.38), control1: p(0.66, 0.3), control2: p(0.92, 0.18))
        path.addCurve(to: p(0.62, 0.62), control1: p(0.92, 0.56), control2: p(0.74, 0.66))
        path.addCurve(to: p(0.56, 0.42), control1: p(0.5, 0.58), control2: p(0.48, 0.45))
        path.addCurve(to: p(0.72, 0.46), control1: p(0.62, 0.38), control2: p(0.72, 0.4))
        return path
    }
}

/// An arc that dips in the middle: a smile, or (flipped) a happy closed eye.
struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 2))
        return path
    }
}

/// An open, laughing mouth: flat on top, round underneath.
struct OpenMouth: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.12))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12),
            control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.1)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.12),
            control1: CGPoint(x: rect.maxX - rect.width * 0.04, y: rect.maxY + rect.height * 0.28),
            control2: CGPoint(x: rect.minX + rect.width * 0.04, y: rect.maxY + rect.height * 0.28)
        )
        path.closeSubpath()
        return path
    }
}

/// A small uneven line: one gentle wave.
struct Wobble: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.midY),
            control1: CGPoint(x: rect.minX + rect.width * 0.33, y: rect.minY - rect.height * 0.3),
            control2: CGPoint(x: rect.minX + rect.width * 0.66, y: rect.maxY + rect.height * 0.3)
        )
        return path
    }
}

/// A four-point star with pinched sides, drawn by hand rather than borrowed from a symbol font.
public struct TwinkleShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2, ry = rect.height / 2
        let pinch: CGFloat = 0.18
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - ry))
        path.addQuadCurve(to: CGPoint(x: c.x + rx, y: c.y), control: CGPoint(x: c.x + rx * pinch, y: c.y - ry * pinch))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + ry), control: CGPoint(x: c.x + rx * pinch, y: c.y + ry * pinch))
        path.addQuadCurve(to: CGPoint(x: c.x - rx, y: c.y), control: CGPoint(x: c.x - rx * pinch, y: c.y + ry * pinch))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - ry), control: CGPoint(x: c.x - rx * pinch, y: c.y - ry * pinch))
        path.closeSubpath()
        return path
    }
}

/// A leaf with a centre vein side: pointed at both ends, fuller on one edge.
public struct LeafShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.minX + rect.width * 0.05, y: rect.minY + rect.height * 0.25),
            control2: CGPoint(x: rect.minX + rect.width * 0.55, y: rect.minY)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY),
            control1: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.6),
            control2: CGPoint(x: rect.minX + rect.width * 0.6, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }
}

/// Illustration inks shared by Milo, his wardrobe and the pod. Literal on purpose: these belong to
/// the drawing, not to a theme, so a character looks the same on every surface.
enum MiloInk {
    /// Eyes, mouth, brows.
    static let line = ColorValue(hex: 0x222622).color
    static let glint = Color.white
    static let tongue = ColorValue(hex: 0xEF8975).color
    static let spark = ColorValue(hex: 0xEED575).color
    static let sparkDeep = ColorValue(hex: 0xE2B93B).color
    static let note = ColorValue(hex: 0x285C35).color
}

/// Milo's signature leaf on its own, for the moment it is handed to him. The same drawing as the one
/// on his head, so it lands exactly where it belongs.
public struct MiloHeadLeaf: View {
    private let size: CGFloat

    /// - Parameter size: the same value as the `size` of the `MiloAvatarView` it will sit on.
    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        MiloSprout(s: size, lean: 0, droops: false)
            .frame(width: size * 0.4, height: size * 0.4)
            .accessibilityHidden(true)
    }
}
