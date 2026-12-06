import SwiftUI

/// What a circle has grown together, drawn as one small plant at five stages: a seed in its soil,
/// a sprout, a climbing vine, a vine carrying a pea pod, and a garden in flower.
///
/// The picture only ever moves forward. `progress` (0...1 toward the next stage) adds a little
/// more of the same plant, so two visits a week apart can look different without the stage changing.
///
/// The stage is a plain number because the design system does not know the domain's growth type:
/// 0 seed, 1 sprout, 2 growing vine, 3 shared pod, 4 flowering garden. Anything outside that range
/// is clamped.
public struct CircleGardenView: View {
    public static let defaultHeight: CGFloat = 120
    /// Width of the drawing for each point of its height.
    static let aspect: CGFloat = 1.3
    /// Seconds for one sway there and back.
    static let swayPeriod: Double = 4.6

    private let stage: Int
    private let progress: CGFloat
    private let height: CGFloat
    private let animated: Bool
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.isOffScreen) private var isOffScreen

    public init(stage: Int, progress: Double, animated: Bool = true) {
        self.init(stage: stage, progress: progress, height: Self.defaultHeight, animated: animated)
    }

    /// - Parameter height: the drawing is `height` tall and a little wider. Made for 96 to 140 points.
    public init(stage: Int, progress: Double, height: CGFloat, animated: Bool = true) {
        self.stage = min(max(stage, 0), 4)
        self.progress = progress.isFinite ? CGFloat(min(max(progress, 0), 1)) : 0
        self.height = height
        self.animated = animated
    }

    /// The stage in words, as the accessibility label reads it.
    public static func stageName(_ stage: Int) -> String {
        switch min(max(stage, 0), 4) {
        case 0: "seed"
        case 1: "sprout"
        case 2: "growing vine"
        case 3: "shared pod"
        default: "flowering garden"
        }
    }

    private var isMoving: Bool {
        animated && !reduceMotion && !isOffScreen
    }

    private var width: CGFloat {
        height * Self.aspect
    }

    public var body: some View {
        // Time-driven rather than a repeating implicit animation, so the sway can never be picked
        // up by a layout change around the drawing. Paused, and perfectly still, when not moving.
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isMoving)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            scene(sway: isMoving ? CGFloat(sin(time * 2 * .pi / Self.swayPeriod)) : 0)
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Circle garden: \(Self.stageName(stage))")
        .accessibilityAddTraits(.isImage)
    }

    // MARK: Inks

    private var soil: Color {
        colors.textTertiary
    }

    private var soilDeep: Color {
        colors.textSecondary
    }

    private var stem: Color {
        colors.accent
    }

    private var leaf: Color {
        colors.highlight
    }

    private var leafDeep: Color {
        colors.progress
    }

    // MARK: Scenes

    /// Everything is placed in unit coordinates of the drawing (0...1 across, 0...1 down); sizes
    /// of individual pieces are fractions of the height so strokes keep their weight at any size.
    private func layer(@ViewBuilder _ content: () -> some View) -> some View {
        ZStack(alignment: .topLeading, content: content).frame(width: width, height: height)
    }

    @ViewBuilder
    private func scene(sway: CGFloat) -> some View {
        switch stage {
        case 0: seedScene(sway: sway)
        case 1: sproutScene(sway: sway)
        case 2:
            layer {
                mound(span: 0.68)
                climber(sway: sway, growth: 0.7 + 0.3 * progress, pods: 0)
            }
        case 3:
            layer {
                mound(span: 0.68)
                climber(sway: sway, growth: 1, pods: progress >= 0.5 ? 2 : 1)
            }
        default: gardenScene(sway: sway)
        }
    }

    /// A seed tucked into a mound of soil. Toward the next stage, a first pale shoot shows.
    private func seedScene(sway: CGFloat) -> some View {
        layer {
            mound(span: 0.56)
            if progress > 0 {
                GardenStem(from: UnitPoint(x: 0.512, y: 0.64), to: UnitPoint(x: 0.512, y: 0.6 - 0.09 * progress), bend: 0.012)
                    .stroke(leaf, style: StrokeStyle(lineWidth: height * 0.028, lineCap: .round))
            }
            PeaBodyShape()
                .fill(leaf)
                .frame(width: height * 0.2, height: height * 0.17)
                .rotationEffect(.degrees(-20 + 3 * Double(sway)))
                .position(x: width * 0.5, y: height * 0.705)
            Ellipse()
                .fill(colors.butter.opacity(0.7))
                .frame(width: height * 0.05, height: height * 0.034)
                .rotationEffect(.degrees(-20))
                .position(x: width * 0.5 - height * 0.036, y: height * 0.668)
            // The near edge of the soil, drawn over the seed so it sits in the mound, not on it.
            GardenMound()
                .fill(soil)
                .frame(width: width * 0.3, height: height * 0.175)
                .position(x: width * 0.5, y: height * 0.8325)
            TwinkleShape()
                .fill(colors.butter)
                .frame(width: height * 0.1, height: height * 0.1)
                .opacity(0.75 + 0.25 * Double(sway))
                .position(x: width * 0.69, y: height * 0.4)
        }
    }

    /// A short stem with its first two leaves. It stands a little taller as the circle keeps going.
    private func sproutScene(sway: CGFloat) -> some View {
        let tip = 0.46 - 0.12 * progress
        return layer {
            mound(span: 0.56)
            layer {
                GardenStem(from: UnitPoint(x: 0.5, y: 0.77), to: UnitPoint(x: 0.5, y: tip), bend: 0.03)
                    .stroke(stem, style: StrokeStyle(lineWidth: height * 0.036, lineCap: .round))
                leafAt(x: 0.5, y: tip + 0.012, pointingRight: true, length: 0.25, ink: leaf)
                leafAt(x: 0.5, y: tip + 0.03, pointingRight: false, length: 0.2, ink: leafDeep)
            }
            .rotationEffect(.degrees(2.6 * Double(sway)), anchor: UnitPoint(x: 0.5, y: 0.77))
        }
    }

    /// The whole bed: the climber with its pods and a blossom, and flowers either side.
    private func gardenScene(sway: CGFloat) -> some View {
        layer {
            mound(span: 0.96, top: 0.79, bottom: 0.93)
            flower(x: 0.15, top: 0.43, size: 0.2, petal: colors.coral, heart: colors.butter, sway: -sway)
            flower(x: 0.86, top: 0.38, size: 0.22, petal: colors.lavender, heart: colors.butter, sway: sway)
            flower(x: 0.27, top: 0.7, size: 0.13, petal: colors.butter, heart: colors.coral, sway: sway)
            climber(sway: sway, growth: 1, pods: 2, blossom: true)
                .scaleEffect(0.88, anchor: UnitPoint(x: 0.5, y: 0.82))
            TwinkleShape()
                .fill(colors.butter)
                .frame(width: height * 0.09, height: height * 0.09)
                .opacity(0.75 + 0.25 * Double(sway))
                .position(x: width * 0.3, y: height * 0.16)
            TwinkleShape()
                .fill(colors.butter)
                .frame(width: height * 0.065, height: height * 0.065)
                .opacity(0.75 - 0.25 * Double(sway))
                .position(x: width * 0.7, y: height * 0.1)
        }
    }

    // MARK: Pieces

    /// A mound of soil with a few darker crumbs.
    private func mound(span: CGFloat, top: CGFloat = 0.75, bottom: CGFloat = 0.92) -> some View {
        let moundWidth = width * span, moundHeight = height * (bottom - top)
        let crumbs: [(x: CGFloat, y: CGFloat)] = [(-0.24, 0.66), (0.04, 0.5), (0.26, 0.72)]
        return layer {
            GardenMound()
                .fill(soil)
                .frame(width: moundWidth, height: moundHeight)
                .position(x: width * 0.5, y: height * (top + bottom) / 2)
            ForEach(0 ..< crumbs.count, id: \.self) { index in
                Circle()
                    .fill(soilDeep)
                    .frame(width: height * 0.03, height: height * 0.03)
                    .position(x: width * 0.5 + moundWidth * crumbs[index].x, y: height * top + moundHeight * crumbs[index].y)
            }
        }
    }

    /// A leaf attached at a point and reaching up and away from it.
    private func leafAt(x: CGFloat, y: CGFloat, pointingRight: Bool, length: CGFloat, ink: Color) -> some View {
        let leafWidth = height * length, leafHeight = height * length * 0.7
        return LeafShape()
            .fill(ink)
            .frame(width: leafWidth, height: leafHeight)
            .scaleEffect(x: pointingRight ? 1 : -1)
            .position(x: width * x + (pointingRight ? leafWidth : -leafWidth) / 2, y: height * y - leafHeight / 2)
    }

    /// The pea vine winding up its stake. `growth` is how much of the vine has been drawn.
    private func climber(sway: CGFloat, growth: CGFloat, pods: Int, blossom: Bool = false) -> some View {
        let base: CGFloat = 0.79, top: CGFloat = 0.14, swing: CGFloat = 0.085
        let turn = (base - top) / 3
        return layer {
            GardenStem(from: UnitPoint(x: 0.5, y: 0.82), to: UnitPoint(x: 0.5, y: 0.07), bend: 0)
                .stroke(soilDeep.opacity(0.5), style: StrokeStyle(lineWidth: height * 0.022, lineCap: .round))
            GardenVine(base: base, top: top, swing: swing)
                .trim(from: 0, to: growth)
                .stroke(stem, style: StrokeStyle(lineWidth: height * 0.034, lineCap: .round, lineJoin: .round))
            // One leaf on the outside of each bend, as far up as the vine has grown.
            leafAt(x: 0.5 - swing, y: base - turn * 0.5, pointingRight: false, length: 0.2, ink: leaf)
            if growth >= 0.5 {
                leafAt(x: 0.5 + swing, y: base - turn * 1.5, pointingRight: true, length: 0.2, ink: leafDeep)
            }
            if growth >= 0.84 {
                leafAt(x: 0.5 - swing, y: base - turn * 2.5, pointingRight: false, length: 0.18, ink: leaf)
            }
            tendril(x: 0.5, y: base - turn, pointingRight: true)
            if growth >= 0.68 {
                tendril(x: 0.5, y: base - turn * 2, pointingRight: false)
            }
            if pods > 0 {
                peaPod(x: 0.5 + swing, y: base - turn * 1.5 + 0.02, length: 0.36, hangsRight: true, sway: sway)
            }
            if pods > 1 {
                peaPod(x: 0.5 - swing, y: base - turn * 2.5 + 0.02, length: 0.26, hangsRight: false, sway: sway)
            }
            if blossom {
                bloom(x: 0.5, y: top, size: 0.17, petal: colors.sky, heart: colors.butter, turn: sway)
            } else if growth >= 0.98 {
                tendril(x: 0.5, y: top + 0.01, pointingRight: true)
            }
        }
        .rotationEffect(.degrees(1.4 * Double(sway)), anchor: UnitPoint(x: 0.5, y: 0.82))
    }

    private func tendril(x: CGFloat, y: CGFloat, pointingRight: Bool) -> some View {
        let size = height * 0.13
        return GardenTendril()
            .stroke(leaf, style: StrokeStyle(lineWidth: height * 0.018, lineCap: .round))
            .frame(width: size, height: size * 0.85)
            .scaleEffect(x: pointingRight ? 1 : -1)
            .position(x: width * x + (pointingRight ? size : -size) / 2, y: height * y - size * 0.4)
    }

    /// A pea pod hanging from the vine by one tip, with the peas showing as bumps.
    private func peaPod(x: CGFloat, y: CGFloat, length: CGFloat, hangsRight: Bool, sway: CGFloat) -> some View {
        let podLength = height * length, podHeight = podLength * 0.36
        let angle = 58 + 4 * Double(sway)
        return ZStack {
            GardenPodShape().fill(leaf)
            ForEach(0 ..< 3, id: \.self) { index in
                let middle = index == 1
                Ellipse()
                    .fill(colors.selected)
                    .frame(width: podHeight * (middle ? 0.5 : 0.4), height: podHeight * (middle ? 0.4 : 0.3))
                    .offset(x: podLength * 0.23 * CGFloat(index - 1), y: podHeight * (middle ? 0.17 : 0.08))
            }
        }
        .frame(width: podLength, height: podHeight)
        .scaleEffect(x: hangsRight ? 1 : -1)
        .rotationEffect(.degrees(hangsRight ? angle : -angle), anchor: UnitPoint(x: hangsRight ? 0 : 1, y: 0.25))
        .position(x: width * x + (hangsRight ? podLength : -podLength) / 2, y: height * y + podHeight * 0.25)
    }

    private func bloom(x: CGFloat, y: CGFloat, size: CGFloat, petal: Color, heart: Color, turn: CGFloat) -> some View {
        let diameter = height * size
        return ZStack {
            GardenBlossom().fill(petal)
            Circle().fill(heart).frame(width: diameter * 0.3, height: diameter * 0.3)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(7 * Double(turn)))
        .position(x: width * x, y: height * y)
    }

    /// A flower on its own stem, with one leaf.
    private func flower(x: CGFloat, top: CGFloat, size: CGFloat, petal: Color, heart: Color, sway: CGFloat) -> some View {
        let base: CGFloat = 0.84
        let leansRight = x < 0.5
        return layer {
            GardenStem(from: UnitPoint(x: x, y: base), to: UnitPoint(x: x, y: top), bend: leansRight ? 0.02 : -0.02)
                .stroke(stem, style: StrokeStyle(lineWidth: height * 0.026, lineCap: .round))
            leafAt(x: x, y: top + (base - top) * 0.62, pointingRight: !leansRight, length: 0.13, ink: leafDeep)
            bloom(x: x, y: top, size: size, petal: petal, heart: heart, turn: sway)
        }
        .rotationEffect(.degrees(2.8 * Double(sway)), anchor: UnitPoint(x: x, y: base))
    }
}

// MARK: - Shapes

/// A low dome: flat underneath, rounded on top.
struct GardenMound: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY - rect.height * 0.33),
            control2: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.minY - rect.height * 0.33)
        )
        path.closeSubpath()
        return path
    }
}

/// One gently bowed line between two points given in unit coordinates of the drawing.
struct GardenStem: Shape {
    let from: UnitPoint
    let to: UnitPoint
    /// How far the middle bows sideways, as a fraction of the width.
    let bend: CGFloat

    func path(in rect: CGRect) -> Path {
        let start = CGPoint(x: rect.minX + from.x * rect.width, y: rect.minY + from.y * rect.height)
        let end = CGPoint(x: rect.minX + to.x * rect.width, y: rect.minY + to.y * rect.height)
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2 + bend * 2 * rect.width, y: (start.y + end.y) / 2))
        return path
    }
}

/// A vine that winds up the middle of the drawing in three turns: left, right, left.
struct GardenVine: Shape {
    /// Where it leaves the soil and where it ends, in unit coordinates down the drawing.
    let base: CGFloat
    let top: CGFloat
    /// How far each turn reaches from the centre line, as a fraction of the width.
    let swing: CGFloat

    func path(in rect: CGRect) -> Path {
        let turns = 3
        let step = (base - top) / CGFloat(turns)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.5, base))
        for turn in 0 ..< turns {
            let from = base - step * CGFloat(turn), to = from - step
            // A cubic reaches three quarters of the way to its control points.
            let reach = (turn.isMultiple(of: 2) ? -swing : swing) / 0.75
            path.addCurve(
                to: point(0.5, to),
                control1: point(0.5 + reach, from - step * 0.22),
                control2: point(0.5 + reach, to + step * 0.22)
            )
        }
        return path
    }
}

/// A curl of vine reaching out and rolling back on itself.
struct GardenTendril: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0, 1))
        path.addCurve(to: point(0.92, 0.42), control1: point(0.3, 0.3), control2: point(0.86, 0))
        path.addCurve(to: point(0.52, 0.5), control1: point(0.96, 0.78), control2: point(0.56, 0.86))
        path.addQuadCurve(to: point(0.7, 0.42), control: point(0.52, 0.3))
        return path
    }
}

/// A pea pod lying on its side: a shallow lip above, a full belly below, pointed at both ends.
struct GardenPodShape: Shape {
    func path(in rect: CGRect) -> Path {
        let tipY = rect.minY + rect.height * 0.25
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: tipY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: tipY),
            control1: CGPoint(x: rect.minX + rect.width * 0.3, y: tipY + rect.height * 0.15),
            control2: CGPoint(x: rect.maxX - rect.width * 0.3, y: tipY + rect.height * 0.15)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX, y: tipY),
            control1: CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.maxY + rect.height * 0.25),
            control2: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.maxY + rect.height * 0.25)
        )
        path.closeSubpath()
        return path
    }
}

/// Five round petals around a centre.
struct GardenBlossom: Shape {
    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let petal = radius * 0.5
        var path = Path()
        for index in 0 ..< 5 {
            let angle = CGFloat(index) * 2 * .pi / 5 - .pi / 2
            let middle = CGPoint(x: centre.x + cos(angle) * (radius - petal), y: centre.y + sin(angle) * (radius - petal))
            path.addEllipse(in: CGRect(x: middle.x - petal, y: middle.y - petal, width: petal * 2, height: petal * 2))
        }
        return path
    }
}

#if os(iOS)
    #Preview("Circle garden") {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                ForEach(0 ..< 5, id: \.self) { stage in
                    HStack(spacing: Spacing.lg) {
                        CircleGardenView(stage: stage, progress: 0.1)
                        CircleGardenView(stage: stage, progress: 0.9, animated: false)
                    }
                }
            }
            .padding()
        }
        .theme(.matcha)
    }
#endif
