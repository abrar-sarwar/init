import SwiftUI

/// The circle achievement glyphs: pea-pod drawings about a group. Kept apart from the personal ones so each file stays short.
extension Pen {
    // MARK: Circle compositions

    // swiftlint:disable:next function_body_length
    func composeCircle(_ id: String, in c: inout GraphicsContext) {
        switch id {
        case "circle-first":
            // Three peas on a ring with a small sprout in the middle: a first one, together.
            stroke(Path(ellipseIn: CGRect(x: 0.25 * side, y: 0.27 * side, width: 0.5 * side, height: 0.5 * side)), detail, &c)
            for degrees in [-90.0, 30.0, 150.0] as [CGFloat] {
                let radians = degrees * .pi / 180
                let x = 0.5 + cos(radians) * 0.25
                let y = 0.52 + sin(radians) * 0.25
                fill(circle(x, y, 0.075), ink, &c)
                fill(circle(x - 0.02, y - 0.02, 0.018), detail, &c)
            }
            sprout(0.5, 0.64, height: 0.18, scale: 0.7, &c)
        case "circle-all-in":
            // Five leaves opening around one pea: everyone, on one day.
            for index in 0 ..< 5 {
                let degrees = -90 + CGFloat(index) * 72
                let radians = degrees * .pi / 180
                leaf(0.5 + cos(radians) * 0.2, 0.5 + sin(radians) * 0.2, 0.3, 0.085, degrees, &c)
            }
            fill(circle(0.5, 0.5, 0.075), detail, &c)
            fill(circle(0.5, 0.5, 0.04), ink, &c)
        case "circle-week":
            // One pod with seven peas.
            pod(0.5, 0.5, length: 0.76, width: 0.15, degrees: 0, peas: 7, &c)
            stroke(curve((0.14, 0.5), control: (0.1, 0.4), to: (0.08, 0.34)), ink, &c)
        case "circle-month":
            // A wreath of thirty days, drawn as a ring of twelve small leaves around a pea.
            for index in 0 ..< 12 {
                let degrees = -90 + CGFloat(index) * 30
                let radians = degrees * .pi / 180
                leaf(0.5 + cos(radians) * 0.29, 0.5 + sin(radians) * 0.29, 0.17, 0.04, degrees + 90, &c, rib: false)
            }
            pod(0.5, 0.5, length: 0.3, width: 0.09, degrees: -35, peas: 3, &c)
        case "circle-days-25":
            // Three young sprouts, side by side.
            ground(0.76, from: 0.2, to: 0.8, &c)
            sprout(0.32, 0.76, height: 0.22, scale: 0.8, &c)
            sprout(0.5, 0.76, height: 0.34, scale: 0.9, &c)
            sprout(0.68, 0.76, height: 0.25, scale: 0.8, &c)
        case "circle-days-100":
            // A sapling: a trunk, three pairs of leaves, a small pea at the top.
            ground(0.8, from: 0.28, to: 0.72, &c)
            stroke(curve((0.5, 0.8), control: (0.52, 0.55), to: (0.5, 0.2)), ink, &c, width: line * 1.4)
            for (index, y) in [0.62, 0.46, 0.32].enumerated() {
                let size = 0.26 - CGFloat(index) * 0.04
                leaf(0.5 - 0.1, CGFloat(y), size, 0.07, 28, &c)
                leaf(0.5 + 0.1, CGFloat(y), size, 0.07, -28, &c)
            }
            fill(circle(0.5, 0.17, 0.035), detail, &c)
        case "circle-days-500":
            // A grove: two saplings and a small one between them.
            ground(0.8, from: 0.14, to: 0.86, &c)
            for (x, height, scale) in [(0.3, 0.46, 1.0), (0.7, 0.5, 1.05), (0.5, 0.3, 0.8)] as [(CGFloat, CGFloat, CGFloat)] {
                stroke(curve((x, 0.8), control: (x + 0.015, 0.8 - height / 2), to: (x, 0.8 - height)), ink, &c, width: line * 1.2)
                leaf(x - 0.09 * scale, 0.8 - height * 0.55, 0.22 * scale, 0.06 * scale, 28, &c)
                leaf(x + 0.09 * scale, 0.8 - height * 0.55, 0.22 * scale, 0.06 * scale, -28, &c)
                leaf(x - 0.08 * scale, 0.8 - height, 0.2 * scale, 0.06 * scale, 36, &c)
                leaf(x + 0.08 * scale, 0.8 - height, 0.2 * scale, 0.06 * scale, -36, &c)
            }
        case "circle-days-1000":
            // A great tree with a round crown of peas, and a ring of light around it.
            ground(0.82, from: 0.26, to: 0.74, &c)
            stroke(curve((0.5, 0.82), control: (0.47, 0.62), to: (0.5, 0.46)), ink, &c, width: line * 2.2)
            for (x, y, r) in [(0.36, 0.38, 0.14), (0.64, 0.38, 0.14), (0.5, 0.26, 0.15), (0.5, 0.42, 0.13)] as [(
                CGFloat,
                CGFloat,
                CGFloat
            )] {
                fill(circle(x, y, r), ink, &c)
            }
            for (x, y) in [(0.4, 0.34), (0.58, 0.3), (0.52, 0.42), (0.34, 0.42), (0.66, 0.42)] as [(CGFloat, CGFloat)] {
                fill(circle(x, y, 0.024), detail, &c)
            }
            rays(0.5, 0.36, inner: 0.34, outer: 0.4, count: 9, from: 200, sweep: 140, &c)
        case "circle-rhythm":
            // A leaf riding a returning arc, with two peas waiting at its start: coming back together.
            stroke(curve((0.22, 0.66), control: (0.5, 0.1), to: (0.78, 0.66)), ink, &c, width: line * 1.3)
            leaf(0.78, 0.6, 0.2, 0.06, -70, &c)
            fill(circle(0.3, 0.76, 0.05), ink, &c)
            fill(circle(0.42, 0.78, 0.05), ink, &c)
            ground(0.86, from: 0.22, to: 0.78, &c)
        default:
            break
        }
    }
}
