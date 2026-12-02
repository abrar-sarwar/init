import SwiftUI

/// Hand-built badge glyphs, drawn from the pea-pod vocabulary: leaves, pods, peas, seeds, vines,
/// sprouts. Every glyph is vector paths in a unit square, so it stays sharp at any size and takes
/// whatever colors the rarity material gives it. `artworkID` picks the drawing; an unknown id draws
/// a pod rather than nothing.
public enum BadgeArtwork {
    /// Every id the catalog uses, so a test can check none falls back to the default pod.
    public static var knownIDs: [String] {
        personalIDs + circleIDs
    }

    static let personalIDs: [String] = [
        "seedling", "sprout", "hourglass-leaf", "seven-leaves", "pod-open", "vine-flag", "pod-hands", "laurel", "page-leaf",
        "vine-ladder", "vine-tower", "pod-hundred", "great-tree", "twin-sprouts", "pod-row", "pod-burst", "first-seeds",
        "pod-single", "heart-leaf", "boots", "winding-path", "dumbbell-pod", "stair-vine", "lotus", "hourglass-pod", "owl-book",
        "sunrise", "return-leaf", "milo-badge", "first-light", "frost-sprout", "blossom", "sun-pod", "harvest-leaf", "garden-year",
    ]

    /// Circle achievements: pea-pod glyphs about a group, one distinct drawing each.
    public static let circleIDs: [String] = [
        "circle-first", "circle-all-in", "circle-week", "circle-month", "circle-days-25", "circle-days-100", "circle-days-500",
        "circle-days-1000", "circle-rhythm",
    ]

    static func draw(_ id: String, in context: inout GraphicsContext, side: CGFloat, ink: Color, detail: Color) {
        let pen = Pen(side: side, ink: ink, detail: detail)
        pen.compose(id, in: &context)
    }
}

/// A sized brush for the unit square.
struct Pen {
    let side: CGFloat
    let ink: Color
    let detail: Color
    var line: CGFloat {
        side * 0.04
    }

    // MARK: Primitives (unit coordinates, 0...1)

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * side, y: y * side)
    }

    private func place(_ path: Path, at x: CGFloat, _ y: CGFloat, degrees: CGFloat) -> Path {
        path.applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .applying(CGAffineTransform(translationX: x * side, y: y * side))
    }

    func leafPath(_ x: CGFloat, _ y: CGFloat, length: CGFloat, width: CGFloat, degrees: CGFloat) -> Path {
        let half = length * side / 2
        let bulge = width * side
        var path = Path()
        path.move(to: CGPoint(x: -half, y: 0))
        path.addQuadCurve(to: CGPoint(x: half, y: 0), control: CGPoint(x: 0, y: -bulge))
        path.addQuadCurve(to: CGPoint(x: -half, y: 0), control: CGPoint(x: 0, y: bulge))
        return place(path, at: x, y, degrees: degrees)
    }

    func ribPath(_ x: CGFloat, _ y: CGFloat, length: CGFloat, degrees: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -length * side * 0.4, y: 0))
        path.addLine(to: CGPoint(x: length * side * 0.4, y: 0))
        return place(path, at: x, y, degrees: degrees)
    }

    func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: (x - radius) * side, y: (y - radius) * side, width: radius * 2 * side, height: radius * 2 * side))
    }

    func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, degrees: CGFloat = 0) -> Path {
        place(
            Path(ellipseIn: CGRect(x: -width * side / 2, y: -height * side / 2, width: width * side, height: height * side)),
            at: x,
            y,
            degrees: degrees
        )
    }

    func segments(_ pairs: [(CGFloat, CGFloat, CGFloat, CGFloat)]) -> Path {
        var path = Path()
        for (x1, y1, x2, y2) in pairs {
            path.move(to: point(x1, y1))
            path.addLine(to: point(x2, y2))
        }
        return path
    }

    func curve(_ from: (CGFloat, CGFloat), control: (CGFloat, CGFloat), to: (CGFloat, CGFloat)) -> Path {
        var path = Path()
        path.move(to: point(from.0, from.1))
        path.addQuadCurve(to: point(to.0, to.1), control: point(control.0, control.1))
        return path
    }

    // MARK: Drawing helpers

    func fill(_ path: Path, _ color: Color, _ context: inout GraphicsContext) {
        context.fill(path, with: .color(color))
    }

    func stroke(_ path: Path, _ color: Color, _ context: inout GraphicsContext, width: CGFloat? = nil) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width ?? line, lineCap: .round, lineJoin: .round))
    }

    func leaf(
        _ x: CGFloat,
        _ y: CGFloat,
        _ length: CGFloat,
        _ width: CGFloat,
        _ degrees: CGFloat,
        _ context: inout GraphicsContext,
        rib: Bool = true
    ) {
        fill(leafPath(x, y, length: length, width: width, degrees: degrees), ink, &context)
        if rib {
            stroke(ribPath(x, y, length: length, degrees: degrees), detail, &context, width: line * 0.55)
        }
    }

    /// A pod: a long leaf-shaped husk with peas inside.
    func pod(_ x: CGFloat, _ y: CGFloat, length: CGFloat, width: CGFloat, degrees: CGFloat, peas: Int, _ context: inout GraphicsContext) {
        fill(leafPath(x, y, length: length, width: width, degrees: degrees), ink, &context)
        let radians = degrees * .pi / 180
        let span = length * 0.62
        for index in 0 ..< max(peas, 1) {
            let fraction = peas <= 1 ? 0 : CGFloat(index) / CGFloat(peas - 1) - 0.5
            let along = fraction * span
            let radius = min(width * 0.62, span / CGFloat(max(peas, 1)) * 0.62)
            fill(circle(x + cos(radians) * along, y + sin(radians) * along, radius), detail, &context)
        }
    }

    func sprout(_ x: CGFloat, _ baseY: CGFloat, height: CGFloat, scale: CGFloat = 1, _ context: inout GraphicsContext) {
        let top = baseY - height
        stroke(curve((x, baseY), control: (x + 0.02 * scale, baseY - height * 0.5), to: (x, top)), ink, &context, width: line * 1.1)
        leaf(x - 0.1 * scale, top + 0.0, 0.24 * scale, 0.08 * scale, 32, &context)
        leaf(x + 0.1 * scale, top + 0.0, 0.24 * scale, 0.08 * scale, -32, &context)
        if height > 0.25 {
            leaf(x - 0.09 * scale, top + height * 0.55, 0.2 * scale, 0.065 * scale, 24, &context)
            leaf(x + 0.09 * scale, top + height * 0.55, 0.2 * scale, 0.065 * scale, -24, &context)
        }
    }

    func ground(_ y: CGFloat, from: CGFloat = 0.3, to: CGFloat = 0.7, _ context: inout GraphicsContext) {
        stroke(segments([(from, y, to, y)]), detail, &context)
    }

    func rays(
        _ cx: CGFloat,
        _ cy: CGFloat,
        inner: CGFloat,
        outer: CGFloat,
        count: Int,
        from: CGFloat = 0,
        sweep: CGFloat = 360,
        _ context: inout GraphicsContext
    ) {
        var path = Path()
        for index in 0 ..< count {
            let step = count > 1 && sweep < 360 ? sweep / CGFloat(count - 1) : sweep / CGFloat(count)
            let angle = (from + step * CGFloat(index)) * .pi / 180
            path.move(to: point(cx + cos(angle) * inner, cy + sin(angle) * inner))
            path.addLine(to: point(cx + cos(angle) * outer, cy + sin(angle) * outer))
        }
        stroke(path, ink, &context)
    }

    func hourglass(filler: (inout GraphicsContext) -> Void, _ context: inout GraphicsContext) {
        var top = Path()
        top.move(to: point(0.33, 0.26))
        top.addLine(to: point(0.67, 0.26))
        top.addLine(to: point(0.52, 0.5))
        top.addLine(to: point(0.48, 0.5))
        top.closeSubpath()
        var bottom = Path()
        bottom.move(to: point(0.48, 0.5))
        bottom.addLine(to: point(0.52, 0.5))
        bottom.addLine(to: point(0.67, 0.74))
        bottom.addLine(to: point(0.33, 0.74))
        bottom.closeSubpath()
        stroke(top, ink, &context)
        stroke(bottom, ink, &context)
        stroke(segments([(0.3, 0.24, 0.7, 0.24), (0.3, 0.76, 0.7, 0.76)]), ink, &context, width: line * 1.3)
        filler(&context)
    }

    // MARK: Compositions

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func compose(_ id: String, in c: inout GraphicsContext) {
        switch id {
        case "seedling":
            ground(0.72, &c)
            sprout(0.5, 0.72, height: 0.26, &c)
        case "sprout":
            ground(0.74, from: 0.28, to: 0.72, &c)
            sprout(0.5, 0.74, height: 0.4, &c)
        case "hourglass-leaf":
            hourglass(filler: { ctx in
                leaf(0.5, 0.67, 0.2, 0.06, -12, &ctx)
                fill(circle(0.5, 0.38, 0.03), detail, &ctx)
            }, &c)
        case "seven-leaves":
            for index in 0 ..< 7 {
                let degrees = -90 + CGFloat(index - 3) * 24
                let radians = degrees * .pi / 180
                leaf(0.5 + cos(radians) * 0.17, 0.66 + sin(radians) * 0.17, 0.3, 0.075, degrees, &c)
            }
            fill(circle(0.5, 0.68, 0.045), detail, &c)
        case "pod-open":
            stroke(leafPath(0.5, 0.5, length: 0.56, width: 0.2, degrees: -28), ink, &c)
            for index in 0 ..< 3 {
                fill(circle(0.38 + CGFloat(index) * 0.12, 0.56 - CGFloat(index) * 0.06, 0.065), ink, &c)
            }
            leaf(0.7, 0.3, 0.18, 0.05, 40, &c, rib: false)
        case "vine-flag":
            stroke(curve((0.42, 0.78), control: (0.5, 0.5), to: (0.44, 0.22)), ink, &c, width: line * 1.2)
            var flag = Path()
            flag.move(to: point(0.44, 0.22))
            flag.addLine(to: point(0.72, 0.31))
            flag.addLine(to: point(0.45, 0.42))
            flag.closeSubpath()
            fill(flag, ink, &c)
            leaf(0.33, 0.6, 0.18, 0.05, -35, &c)
            leaf(0.54, 0.66, 0.18, 0.05, 30, &c)
        case "pod-hands":
            leaf(0.4, 0.56, 0.42, 0.1, 40, &c)
            leaf(0.6, 0.56, 0.42, 0.1, -40, &c)
            fill(circle(0.5, 0.42, 0.075), ink, &c)
            fill(circle(0.5, 0.42, 0.03), detail, &c)
        case "laurel":
            for side in [-1.0, 1.0] {
                for index in 0 ..< 5 {
                    let angle = (95 + CGFloat(index) * 28) * .pi / 180
                    let x = 0.5 + CGFloat(side) * cos(angle) * 0.27
                    let y = 0.5 + sin(angle) * 0.27 - 0.02
                    leaf(x, y, 0.16, 0.05, CGFloat(side) * (180 - 95 - CGFloat(index) * 28 + 90) - 90 * CGFloat(side), &c, rib: false)
                }
            }
            fill(circle(0.5, 0.5, 0.075), ink, &c)
            fill(circle(0.5, 0.5, 0.03), detail, &c)
        case "page-leaf":
            var book = Path()
            book.move(to: point(0.5, 0.32))
            book.addQuadCurve(to: point(0.24, 0.3), control: point(0.36, 0.26))
            book.addLine(to: point(0.24, 0.7))
            book.addQuadCurve(to: point(0.5, 0.72), control: point(0.36, 0.66))
            book.addQuadCurve(to: point(0.76, 0.7), control: point(0.64, 0.66))
            book.addLine(to: point(0.76, 0.3))
            book.addQuadCurve(to: point(0.5, 0.32), control: point(0.64, 0.26))
            stroke(book, ink, &c)
            stroke(
                segments([(0.5, 0.32, 0.5, 0.72), (0.3, 0.42, 0.44, 0.42), (0.3, 0.5, 0.44, 0.5), (0.3, 0.58, 0.42, 0.58)]),
                ink,
                &c,
                width: line * 0.7
            )
            leaf(0.64, 0.5, 0.18, 0.065, -35, &c)
        case "vine-ladder", "vine-tower":
            let tall = id == "vine-tower"
            let top: CGFloat = tall ? 0.18 : 0.26
            stroke(curve((0.5, 0.8), control: (0.62, (0.8 + top) / 2), to: (0.5, top)), ink, &c, width: line * 1.2)
            let count = tall ? 6 : 4
            for index in 0 ..< count {
                let y = 0.74 - CGFloat(index) * (0.74 - top - 0.06) / CGFloat(count - 1)
                let side: CGFloat = index.isMultiple(of: 2) ? -1 : 1
                leaf(0.5 + side * 0.11, y, tall ? 0.17 : 0.2, 0.055, -side * 28, &c)
            }
            fill(circle(0.5, top - 0.02, 0.05), detail, &c)
            ground(0.82, from: 0.34, to: 0.66, &c)
        case "pod-hundred":
            pod(0.5, 0.5, length: 0.62, width: 0.15, degrees: -20, peas: 6, &c)
            for index in 0 ..< 10 {
                let angle = CGFloat(index) / 10 * 2 * .pi
                fill(circle(0.5 + cos(angle) * 0.36, 0.5 + sin(angle) * 0.36, 0.014), ink, &c)
            }
        case "great-tree":
            var trunk = Path()
            trunk.move(to: point(0.46, 0.78))
            trunk.addLine(to: point(0.54, 0.78))
            trunk.addQuadCurve(to: point(0.53, 0.52), control: point(0.52, 0.64))
            trunk.addLine(to: point(0.47, 0.52))
            trunk.addQuadCurve(to: point(0.46, 0.78), control: point(0.48, 0.64))
            fill(trunk, ink, &c)
            for (x, y, r) in [(0.38, 0.45, 0.13), (0.62, 0.45, 0.13), (0.5, 0.33, 0.15), (0.5, 0.5, 0.13)] as [(
                CGFloat,
                CGFloat,
                CGFloat
            )] {
                fill(circle(x, y, r), ink, &c)
            }
            for (x, y) in [(0.44, 0.4), (0.58, 0.36), (0.55, 0.5)] as [(CGFloat, CGFloat)] {
                fill(circle(x, y, 0.025), detail, &c)
            }
            ground(0.8, from: 0.3, to: 0.7, &c)
        case "twin-sprouts":
            ground(0.74, from: 0.26, to: 0.74, &c)
            sprout(0.37, 0.74, height: 0.26, scale: 0.85, &c)
            sprout(0.63, 0.74, height: 0.38, scale: 0.95, &c)
        case "pod-row":
            for (index, x) in [0.3, 0.5, 0.7].enumerated() {
                pod(CGFloat(x), 0.52 + (index == 1 ? -0.04 : 0.02), length: 0.5, width: 0.1, degrees: 90, peas: 3, &c)
            }
        case "pod-burst":
            pod(0.5, 0.5, length: 0.4, width: 0.12, degrees: -35, peas: 3, &c)
            rays(0.5, 0.5, inner: 0.27, outer: 0.37, count: 8, &c)
        case "first-seeds":
            for (x, y, d) in [(0.34, 0.58, -20), (0.52, 0.64, 15), (0.68, 0.56, -35)] as [(CGFloat, CGFloat, CGFloat)] {
                fill(oval(x, y, 0.15, 0.1, degrees: d), ink, &c)
            }
            for (x, y) in [(0.4, 0.3), (0.6, 0.24), (0.5, 0.38)] as [(CGFloat, CGFloat)] {
                fill(circle(x, y, 0.022), detail, &c)
            }
        case "pod-single":
            pod(0.5, 0.52, length: 0.6, width: 0.16, degrees: -25, peas: 4, &c)
            stroke(segments([(0.74, 0.24, 0.74, 0.36), (0.68, 0.3, 0.8, 0.3)]), detail, &c)
        case "heart-leaf":
            var heart = Path()
            heart.move(to: point(0.5, 0.74))
            heart.addCurve(to: point(0.26, 0.42), control1: point(0.3, 0.64), control2: point(0.2, 0.52))
            heart.addCurve(to: point(0.5, 0.36), control1: point(0.3, 0.26), control2: point(0.46, 0.28))
            heart.addCurve(to: point(0.74, 0.42), control1: point(0.54, 0.28), control2: point(0.7, 0.26))
            heart.addCurve(to: point(0.5, 0.74), control1: point(0.8, 0.52), control2: point(0.7, 0.64))
            fill(heart, ink, &c)
            stroke(leafPath(0.5, 0.52, length: 0.26, width: 0.07, degrees: -45), detail, &c, width: line * 0.8)
            stroke(ribPath(0.5, 0.52, length: 0.28, degrees: -45), detail, &c, width: line * 0.5)
        case "boots":
            for (x, y, d) in [(0.4, 0.55, -12), (0.62, 0.4, 12)] as [(CGFloat, CGFloat, CGFloat)] {
                fill(oval(x, y, 0.13, 0.2, degrees: d), ink, &c)
                for toe in 0 ..< 4 {
                    let tx = (CGFloat(toe) - 1.5) * 0.034
                    fill(oval(x + tx - sin(d * .pi / 180) * 0.14, y - 0.145 + abs(CGFloat(toe) - 1.5) * 0.012, 0.028, 0.034), ink, &c)
                }
            }
        case "winding-path":
            var path = Path()
            path.move(to: point(0.3, 0.78))
            path.addCurve(to: point(0.62, 0.52), control1: point(0.7, 0.78), control2: point(0.3, 0.6))
            path.addCurve(to: point(0.66, 0.24), control1: point(0.9, 0.42), control2: point(0.5, 0.3))
            c.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: line * 1.6, lineCap: .round, dash: [side * 0.001, side * 0.05]))
            fill(circle(0.3, 0.78, 0.04), ink, &c)
            fill(circle(0.66, 0.22, 0.06), ink, &c)
            fill(circle(0.66, 0.22, 0.022), detail, &c)
        case "dumbbell-pod":
            stroke(segments([(0.3, 0.5, 0.7, 0.5)]), ink, &c, width: line * 1.4)
            for x in [0.24, 0.76] as [CGFloat] {
                fill(
                    RoundedRectangle(cornerRadius: side * 0.03).path(in: CGRect(
                        x: (x - 0.05) * side,
                        y: 0.34 * side,
                        width: 0.1 * side,
                        height: 0.32 * side
                    )),
                    ink,
                    &c
                )
            }
            for x in [0.15, 0.85] as [CGFloat] {
                fill(
                    RoundedRectangle(cornerRadius: side * 0.02).path(in: CGRect(
                        x: (x - 0.03) * side,
                        y: 0.41 * side,
                        width: 0.06 * side,
                        height: 0.18 * side
                    )),
                    ink,
                    &c
                )
            }
            for x in [0.42, 0.5, 0.58] as [CGFloat] {
                fill(circle(x, 0.5, 0.032), detail, &c)
            }
        case "stair-vine":
            var steps = Path()
            steps.move(to: point(0.22, 0.76))
            for (index, _) in (0 ..< 4).enumerated() {
                let x = 0.22 + CGFloat(index) * 0.14
                let y = 0.76 - CGFloat(index) * 0.12
                steps.addLine(to: point(x, y))
                steps.addLine(to: point(x + 0.14, y))
            }
            steps.addLine(to: point(0.78, 0.76))
            steps.closeSubpath()
            fill(steps, ink, &c)
            leaf(0.7, 0.28, 0.2, 0.06, -35, &c)
            leaf(0.82, 0.3, 0.16, 0.05, 20, &c, rib: false)
            stroke(curve((0.78, 0.4), control: (0.76, 0.34), to: (0.74, 0.3)), ink, &c)
        case "lotus":
            for degrees in [-72.0, -36.0, 0.0, 36.0, 72.0] {
                let radians = (degrees - 90) * .pi / 180
                leaf(0.5 + cos(radians) * 0.13, 0.6 + sin(radians) * 0.13, 0.28, 0.08, CGFloat(degrees) - 90, &c)
            }
            stroke(curve((0.26, 0.74), control: (0.5, 0.82), to: (0.74, 0.74)), ink, &c)
        case "hourglass-pod":
            hourglass(filler: { ctx in
                for (x, y) in [(0.46, 0.66), (0.54, 0.66), (0.5, 0.6)] as [(CGFloat, CGFloat)] {
                    fill(circle(x, y, 0.035), detail, &ctx)
                }
                fill(circle(0.5, 0.36, 0.028), detail, &ctx)
            }, &c)
        case "owl-book":
            fill(circle(0.5, 0.4, 0.2), ink, &c)
            leaf(0.36, 0.22, 0.14, 0.045, -55, &c, rib: false)
            leaf(0.64, 0.22, 0.14, 0.045, 55, &c, rib: false)
            for x in [0.43, 0.57] as [CGFloat] {
                fill(circle(x, 0.4, 0.06), detail, &c)
            }
            var beak = Path()
            beak.move(to: point(0.47, 0.46))
            beak.addLine(to: point(0.53, 0.46))
            beak.addLine(to: point(0.5, 0.52))
            beak.closeSubpath()
            fill(beak, detail, &c)
            stroke(segments([(0.26, 0.72, 0.74, 0.72), (0.3, 0.64, 0.7, 0.64)]), ink, &c)
        case "sunrise":
            var sun = Path()
            sun.addArc(center: point(0.5, 0.62), radius: 0.2 * side, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            sun.closeSubpath()
            fill(sun, ink, &c)
            rays(0.5, 0.62, inner: 0.26, outer: 0.36, count: 7, from: 190, sweep: 160, &c)
            stroke(segments([(0.2, 0.68, 0.8, 0.68)]), ink, &c, width: line * 1.2)
            leaf(0.32, 0.77, 0.14, 0.04, -10, &c, rib: false)
            leaf(0.68, 0.77, 0.14, 0.04, 10, &c, rib: false)
        case "return-leaf":
            var arc = Path()
            arc.addArc(center: point(0.5, 0.5), radius: 0.26 * side, startAngle: .degrees(-60), endAngle: .degrees(220), clockwise: true)
            stroke(arc, ink, &c, width: line * 1.3)
            var head = Path()
            head.move(to: point(0.2, 0.62))
            head.addLine(to: point(0.3, 0.7))
            head.addLine(to: point(0.2, 0.76))
            head.closeSubpath()
            fill(head, ink, &c)
            leaf(0.5, 0.5, 0.24, 0.07, -50, &c)
        case "milo-badge":
            fill(circle(0.5, 0.52, 0.28), ink, &c)
            fill(circle(0.4, 0.48, 0.035), detail, &c)
            fill(circle(0.6, 0.48, 0.035), detail, &c)
            stroke(curve((0.42, 0.6), control: (0.5, 0.67), to: (0.58, 0.6)), detail, &c, width: line * 0.9)
            leaf(0.5, 0.22, 0.18, 0.05, -70, &c, rib: false)
        case "first-light":
            rays(0.5, 0.5, inner: 0.14, outer: 0.32, count: 8, &c)
            rays(0.5, 0.5, inner: 0.14, outer: 0.22, count: 8, from: 22.5, &c)
            fill(circle(0.5, 0.5, 0.1), ink, &c)
            fill(circle(0.5, 0.5, 0.035), detail, &c)
        case "frost-sprout":
            ground(0.74, &c)
            sprout(0.46, 0.74, height: 0.36, &c)
            rays(0.72, 0.3, inner: 0, outer: 0.09, count: 6, &c)
            fill(circle(0.28, 0.32, 0.02), detail, &c)
            fill(circle(0.34, 0.22, 0.016), detail, &c)
        case "blossom":
            for index in 0 ..< 5 {
                let angle = (CGFloat(index) * 72 - 90) * .pi / 180
                fill(oval(0.5 + cos(angle) * 0.15, 0.5 + sin(angle) * 0.15, 0.18, 0.14, degrees: CGFloat(index) * 72 - 90), ink, &c)
            }
            fill(circle(0.5, 0.5, 0.07), detail, &c)
        case "sun-pod":
            fill(circle(0.5, 0.5, 0.15), ink, &c)
            fill(circle(0.5, 0.5, 0.06), detail, &c)
            rays(0.5, 0.5, inner: 0.22, outer: 0.34, count: 10, &c)
        case "harvest-leaf":
            leaf(0.44, 0.52, 0.5, 0.17, -40, &c)
            leaf(0.6, 0.6, 0.34, 0.1, 25, &c)
            stroke(curve((0.3, 0.7), control: (0.26, 0.76), to: (0.2, 0.78)), ink, &c)
        case "garden-year":
            stroke(
                RoundedRectangle(cornerRadius: side * 0.06).path(in: CGRect(
                    x: 0.24 * side,
                    y: 0.28 * side,
                    width: 0.52 * side,
                    height: 0.46 * side
                )),
                ink,
                &c
            )
            fill(Rectangle().path(in: CGRect(x: 0.24 * side, y: 0.28 * side, width: 0.52 * side, height: 0.1 * side)), ink, &c)
            stroke(segments([(0.36, 0.22, 0.36, 0.32), (0.64, 0.22, 0.64, 0.32)]), ink, &c)
            ground(0.66, from: 0.32, to: 0.68, &c)
            sprout(0.5, 0.66, height: 0.14, scale: 0.6, &c)
        case "circle-first", "circle-all-in", "circle-week", "circle-month", "circle-days-25", "circle-days-100",
             "circle-days-500", "circle-days-1000", "circle-rhythm":
            composeCircle(id, in: &c)
        default:
            pod(0.5, 0.5, length: 0.6, width: 0.16, degrees: -25, peas: 4, &c)
        }
    }
}
