import SwiftUI

// The handful of hand-tuned shapes Milo and his pod are built from. All are resolution-free paths.

/// Milo's body: a pea. Not a circle: a touch wider than tall and a little fuller at the bottom, so
/// he sits with some weight and reads as a character rather than a dot.
public struct PeaBodyShape: InsettableShape {
    private var inset: CGFloat = 0

    public init() {}

    public func inset(by amount: CGFloat) -> PeaBodyShape {
        var copy = self
        copy.inset += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let w = r.width, h = r.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + x * w, y: r.minY + y * h)
        }
        var path = Path()
        // A shallow shoulder at the crown and a heavier lower-left edge give Milo a silhouette
        // that still reads at icon size. The same path clips every outfit.
        path.move(to: p(0.46, 0.045))
        path.addCurve(to: p(0.63, 0.015), control1: p(0.54, 0.075), control2: p(0.56, 0.0))
        path.addCurve(to: p(0.99, 0.52), control1: p(0.85, 0.035), control2: p(1.01, 0.25))
        path.addCurve(to: p(0.51, 0.99), control1: p(0.99, 0.79), control2: p(0.78, 0.98))
        path.addCurve(to: p(0.01, 0.56), control1: p(0.19, 1.01), control2: p(0.025, 0.87))
        path.addCurve(to: p(0.32, 0.055), control1: p(-0.01, 0.32), control2: p(0.14, 0.11))
        path.addQuadCurve(to: p(0.46, 0.045), control: p(0.385, 0.027))
        path.closeSubpath()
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
