import SwiftUI

// MARK: - Figure

/// The drawing itself, with everything that changes it. Equatable so a clock tick that changes
/// nothing visible (most of them) costs nothing.
///
/// Milo is drawn back to front:
///
///     back wardrobe → back limbs → legs and feet → body (fill, shade, outline) → garment
///       → stem → face → front wardrobe → front limbs and props → effects
///
/// Coordinates are in units of his size `s`, measured from the middle of his body: x to the
/// right, y down. His body spans x −0.5…0.5 and y −0.46…0.46, the same box every wardrobe piece
/// was placed against.
struct MiloFigure: View, Equatable {
    let style: MiloStyle
    let pose: MiloPose
    let size: CGFloat
    let seated: Bool
    let blink: Bool
    let waveAngle: Double
    let effectPhase: Double
    let stride: Double
    var gesture: Double = 0
    var lean: Double = 0
    /// Marks around Milo (a question mark, sleepy z's) follow the theme so they read on dark surfaces.
    /// His own face and body never change with the theme.
    @Environment(\.colors) private var colors
    @Environment(\.miloLeafArrival) private var leafArrival

    /// Compares only what changes the drawing, so the environment value above doesn't defeat it.
    nonisolated static func == (lhs: MiloFigure, rhs: MiloFigure) -> Bool {
        lhs.style == rhs.style && lhs.pose == rhs.pose && lhs.size == rhs.size && lhs.seated == rhs.seated
            && lhs.blink == rhs.blink && lhs.waveAngle == rhs.waveAngle && lhs.effectPhase == rhs.effectPhase && lhs.stride == rhs.stride
            && lhs.gesture == rhs.gesture && lhs.lean == rhs.lean
    }

    /// Tiny Milos drop the parts that would turn to noise.
    private var detail: Detail {
        size < 22 ? .minimal : (size < 34 ? .reduced : .full)
    }

    private enum Detail { case minimal, reduced, full }

    private var s: CGFloat {
        size
    }

    private var bodyWidth: CGFloat {
        s
    }

    private var bodyHeight: CGFloat {
        s * 0.92
    }

    /// The outline and limbs: the body colour taken darker, so a peach Milo has peach-brown arms.
    private var ink: Color {
        style.body.shade.mixed(with: ColorValue(hex: 0x1E2B17), by: 0.42).color
    }

    private var limbColor: Color {
        style.body.shade.mixed(with: ColorValue(hex: 0x1E2B17), by: 0.18).color
    }

    /// The tendril hides under anything worn on the head: a hat, or an outfit that comes with one.
    private var showsSprout: Bool {
        guard style.hasHeadLeaf, style.hat == .none else { return false }
        switch style.outfit {
        case .scholar, .sleepy, .explorer, .chef, .cowboy, .winter, .musician, .artist: return false
        default: return true
        }
    }

    /// Legs come from the pose, except where the caller seats him (inside a pod).
    private var legs: MiloPose.Legs {
        seated ? .sit : pose.legs
    }

    /// His face sits a little right of centre, so he always seems to be looking at something.
    private var faceX: CGFloat {
        s * 0.035
    }

    var body: some View {
        ZStack {
            MiloWardrobeLayer(layer: .back, style: style, s: s)
            if detail != .minimal {
                limbs(arms(front: false))
            }
            legsView
            bodyShape
            MiloWardrobeLayer(layer: .garment, style: style, s: s)
                .mask(PeaBodyShape().frame(width: bodyWidth, height: bodyHeight))
            if showsSprout, detail != .minimal {
                // Rooted just inside the top of his head, so the outline closes around it.
                // While the leaf is being handed to him it hovers above this exact spot, larger, and
                // comes straight down onto it.
                let away = 1 - min(1, max(0, leafArrival))
                MiloSprout(s: s, lean: lean, droops: pose.eyes == .sleepy)
                    .scaleEffect(1 + 0.35 * away, anchor: .bottom)
                    .offset(x: s * 0.09, y: -s * 0.46 - s * 0.1 - s * 0.42 * away)
            }
            if pose.cheeks, detail == .full {
                cheeks
            }
            eyes
            if detail != .minimal {
                brows
            }
            mouth
            MiloWardrobeLayer(layer: .front, style: style, s: s, hidesShoes: legs != .stand)
            if detail != .minimal {
                limbs(arms(front: true))
                prop
            }
            if detail == .full {
                effect
            }
        }
        .frame(width: s * 1.15, height: s * 1.15)
    }

    // MARK: Body

    private var bodyShape: some View {
        ZStack {
            PeaBodyShape().fill(style.body.fill.color)
            bodyShadow
            PeaBodyShape().stroke(ink, lineWidth: max(1, s * 0.02))
        }
        .frame(width: bodyWidth, height: bodyHeight)
    }

    /// One flat shadow along the heavy lower right: a cut-paper shade, not a gradient.
    private var bodyShadow: some View {
        let shadow: Color = style.body.shade.color.opacity(0.42)
        let width: CGFloat = bodyWidth * 0.98
        let height: CGFloat = bodyHeight * 0.95
        return Ellipse()
            .fill(shadow)
            .frame(width: width, height: height)
            .offset(x: bodyWidth * 0.2, y: bodyHeight * 0.22)
            .frame(width: bodyWidth, height: bodyHeight)
            .mask(PeaBodyShape())
    }

    // MARK: Limbs

    private struct Arm {
        var segment: MiloLimbs.Segment
        var front: Bool
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    /// One arm, from the shoulder on `side` (−1 left, 1 right) to `hand`, bent through `bend`.
    private func arm(_ side: CGFloat, hand: CGPoint, bend: CGPoint, front: Bool = false) -> Arm {
        Arm(segment: .init(start: point(side * 0.4, 0.05), bend: bend, end: hand), front: front)
    }

    /// The resting arm on one side, swinging a little when he walks.
    private func restingArm(_ side: CGFloat) -> Arm {
        let swing = CGFloat(stride) * side * 0.05
        return arm(side, hand: point(side * 0.5 + swing, 0.31), bend: point(side * 0.54, 0.14))
    }

    private func arms(front: Bool) -> [MiloLimbs.Segment] {
        let g = CGFloat(gesture)
        var all: [Arm] = []
        switch pose.arms {
        case .hidden:
            break
        case .rest:
            all = [restingArm(-1), restingArm(1)]
        case .wave:
            // The raised arm swings from the shoulder; the elbow trails behind the hand.
            let angle = waveAngle * .pi / 180
            let hand = point(0.4 + CGFloat(sin(angle)) * 0.36, 0.05 - CGFloat(cos(angle)) * 0.36)
            all = [restingArm(-1), arm(1, hand: hand, bend: point(0.62, 0.0))]
        case .bothUp:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.6, -0.36), bend: point($0 * 0.66, -0.04)) }
        case .oneUp:
            all = [restingArm(-1), arm(1, hand: point(0.6, -0.36), bend: point(0.66, -0.04))]
        case .chin:
            all = [restingArm(-1), arm(1, hand: point(0.14, 0.2), bend: point(0.5, 0.36), front: true)]
        case .hips:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.44, 0.24), bend: point($0 * 0.7, 0.08)) }
        case .open:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.62, 0.15), bend: point($0 * 0.56, 0.04)) }
        case .carry:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.07, 0.24), bend: point($0 * 0.44, 0.34), front: true) }
        case .water:
            // The right arm holds the can out and tips it on the beat; the left hangs.
            // Raised to shoulder height, so the can is over the plant and he pours down onto it.
            all = [restingArm(-1), arm(1, hand: point(0.6, -0.2 + g * 0.02), bend: point(0.66, 0.06), front: true)]
        case .plant:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.12, 0.42 + g * 0.03), bend: point($0 * 0.44, 0.34), front: true) }
        case .flex:
            // Upper arm out, forearm up: a bent elbow, with a small pump on the beat.
            all = [-1, 1].map { arm($0, hand: point($0 * 0.52, -0.22 - g * 0.035), bend: point($0 * 0.8, 0.12)) }
        case .groove:
            all = [-1, 1].map { side in
                arm(side, hand: point(side * 0.6, 0.0 - side * g * 0.12), bend: point(side * 0.64, 0.22))
            }
        case .leanBack:
            all = [-1, 1].map { arm($0, hand: point($0 * 0.56, 0.44), bend: point($0 * 0.6, 0.2)) }
        }
        return all.filter { $0.front == front }.map(\.segment)
    }

    @ViewBuilder
    private func limbs(_ segments: [MiloLimbs.Segment]) -> some View {
        if !segments.isEmpty {
            ZStack {
                MiloLimbs(segments: segments, size: s)
                    .stroke(limbColor, style: StrokeStyle(lineWidth: s * 0.062, lineCap: .round, lineJoin: .round))
                MiloEnds(points: segments.map(\.end), radius: 0.052, size: s)
                    .fill(limbColor)
            }
            .frame(width: s * 1.15, height: s * 1.15)
            .allowsHitTesting(false)
        }
    }

    private var legSegments: [MiloLimbs.Segment] {
        [-1, 1].map { (side: CGFloat) in
            switch legs {
            case .stand:
                // Walking lifts one foot and then the other.
                let step = CGFloat(stride) * side
                let foot = point(side * 0.18 + CGFloat(stride) * 0.05, 0.53 - max(0, step) * 0.06)
                return .init(start: point(side * 0.15, 0.36), bend: point(side * 0.17, 0.46), end: foot)
            case .sit:
                return .init(start: point(side * 0.18, 0.36), bend: point(side * 0.28, 0.48), end: point(side * 0.4, 0.5))
            case .crouch:
                return .init(start: point(side * 0.17, 0.34), bend: point(side * 0.42, 0.4), end: point(side * 0.24, 0.5))
            }
        }
    }

    private var legsView: some View {
        let segments = legSegments
        return ZStack {
            MiloLimbs(segments: segments, size: s)
                .stroke(limbColor, style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
            MiloEnds(points: segments.map(\.end), radius: 0.045, stretch: 1.55, size: s)
                .fill(limbColor)
        }
        .frame(width: s * 1.15, height: s * 1.15)
    }

    // MARK: Props

    @ViewBuilder private var prop: some View {
        switch pose.prop {
        case .none:
            EmptyView()
        case .seed:
            // A seed held out in both hands, or pressed into the soil.
            MiloSeed(s: s)
                .offset(x: 0, y: s * (pose.arms == .plant ? 0.47 : 0.2))
        case .wateringCan:
            // Big enough to read at a glance, held at the end of his arm, tipped over the plant.
            MiloWateringCan(unit: s, pour: 30 + gesture * 8)
                .offset(x: s * 0.58, y: s * -0.22)
        }
    }

    // MARK: Face

    private var cheeks: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            Ellipse().fill(MiloInk.tongue.opacity(0.32))
                .frame(width: s * 0.1, height: s * 0.055)
                .offset(x: CGFloat(side) * s * 0.25 + faceX, y: s * 0.075)
        }
    }

    private var eyeY: CGFloat {
        -s * 0.04
    }

    private var eyes: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            eye(side: CGFloat(side))
                // The far eye sits a touch higher: his head is turned, very slightly.
                .offset(x: CGFloat(side) * s * 0.122 + gaze.width + faceX, y: eyeY + gaze.height - CGFloat(side) * s * 0.008)
        }
    }

    private var gaze: CGSize {
        switch pose.eyes {
        case .lookUp: CGSize(width: s * 0.012, height: -s * 0.024)
        case .lookSide: CGSize(width: s * 0.03, height: 0)
        case .lookDown: CGSize(width: s * 0.015, height: s * 0.03)
        default: .zero
        }
    }

    private var resolvedEyes: MiloPose.Eyes {
        guard blink else { return pose.eyes }
        switch pose.eyes {
        case .open, .wide, .lookUp, .lookSide, .lookDown, .determined: return .closed
        default: return pose.eyes
        }
    }

    @ViewBuilder
    private func eye(side: CGFloat) -> some View {
        let line = MiloInk.line
        switch resolvedEyes {
        case .closed:
            Smile().stroke(line, style: StrokeStyle(lineWidth: s * 0.026, lineCap: .round))
                .frame(width: s * 0.085, height: s * 0.016)
        case .sleepy:
            Capsule().fill(line).frame(width: s * 0.095, height: s * 0.024)
                .rotationEffect(.degrees(Double(side) * 7))
        case .arcs, .stars:
            Smile().stroke(line, style: StrokeStyle(lineWidth: s * 0.03, lineCap: .round))
                .frame(width: s * 0.095, height: s * 0.042)
                .scaleEffect(y: -1)
        case .wide:
            openEye(width: 0.088, height: 0.118)
        case .determined:
            // Lids lowered: the top of each eye is cut flat.
            openEye(width: 0.07, height: 0.09)
                .mask(Rectangle().frame(width: s * 0.1, height: s * 0.06).offset(y: s * 0.02))
                .rotationEffect(.degrees(Double(side) * -10))
        case .open, .lookUp, .lookSide, .lookDown:
            openEye(width: 0.066, height: 0.1)
        }
    }

    /// A tall oval with one small glint, set to the upper right of every eye.
    private func openEye(width: CGFloat, height: CGFloat) -> some View {
        Ellipse().fill(MiloInk.line).frame(width: s * width, height: s * height)
            .overlay(alignment: .topTrailing) {
                if detail == .full {
                    Circle().fill(MiloInk.glint).frame(width: s * width * 0.38).offset(x: -s * width * 0.12, y: s * height * 0.14)
                }
            }
    }

    @ViewBuilder private var brows: some View {
        let brow = Capsule().fill(MiloInk.line).frame(width: s * 0.08, height: s * 0.022)
        let x = faceX
        switch pose.brows {
        case .none:
            EmptyView()
        case .raised:
            brow.offset(x: -s * 0.13 + x, y: -s * 0.18)
            brow.rotationEffect(.degrees(-10)).offset(x: s * 0.135 + x, y: -s * 0.215)
        case .lifted:
            brow.rotationEffect(.degrees(-9)).offset(x: -s * 0.135 + x, y: -s * 0.2)
            brow.rotationEffect(.degrees(9)).offset(x: s * 0.135 + x, y: -s * 0.2)
        case .worried:
            brow.rotationEffect(.degrees(-15)).offset(x: -s * 0.135 + x, y: -s * 0.185)
            brow.rotationEffect(.degrees(15)).offset(x: s * 0.135 + x, y: -s * 0.185)
        case .determined:
            brow.rotationEffect(.degrees(12)).offset(x: -s * 0.13 + x, y: -s * 0.16)
            brow.rotationEffect(.degrees(-12)).offset(x: s * 0.13 + x, y: -s * 0.16)
        }
    }

    /// His mouth sits a little off-centre with the rest of his face. The signature one is the
    /// small lopsided smile: wider on the side he's looking toward.
    @ViewBuilder private var mouth: some View {
        let line = MiloInk.line
        let stroke = StrokeStyle(lineWidth: s * 0.028, lineCap: .round)
        let y = s * 0.1
        let x = faceX + s * 0.012
        switch pose.mouth {
        case .soft:
            Smile().stroke(line, style: stroke).frame(width: s * 0.1, height: s * 0.032).rotationEffect(.degrees(-6)).offset(x: x, y: y)
        case .smile:
            Smile().stroke(line, style: stroke).frame(width: s * 0.15, height: s * 0.06).rotationEffect(.degrees(-5)).offset(x: x, y: y)
        case .grin:
            Smile().stroke(line, style: stroke).frame(width: s * 0.22, height: s * 0.075).offset(x: x, y: y)
        case .openSmile:
            OpenMouth().fill(line)
                .overlay(alignment: .bottom) {
                    if detail == .full {
                        Ellipse().fill(MiloInk.tongue).frame(width: s * 0.09, height: s * 0.04).offset(y: -s * 0.008)
                    }
                }
                .clipShape(OpenMouth())
                .frame(width: s * 0.18, height: s * 0.1)
                .offset(x: x, y: y + s * 0.018)
        case .flat:
            Capsule().fill(line).frame(width: s * 0.085, height: s * 0.026).offset(x: x, y: y + s * 0.01)
        case .sideFlat:
            Capsule().fill(line).frame(width: s * 0.08, height: s * 0.026).rotationEffect(.degrees(-10))
                .offset(x: x + s * 0.045, y: y + s * 0.012)
        case .smallO:
            Ellipse().fill(line).frame(width: s * 0.055, height: s * 0.066).offset(x: x, y: y + s * 0.015)
        case .wobble:
            Wobble().stroke(line, style: stroke).frame(width: s * 0.11, height: s * 0.028).offset(x: x, y: y + s * 0.015)
        }
    }

    // MARK: Effects

    private func glyph(_ text: String, size glyphSize: CGFloat) -> some View {
        Text(text).font(Typography.script(fixedSize: max(6, s * glyphSize))).foregroundStyle(colors.textSecondary)
    }

    @ViewBuilder private var effect: some View {
        // `effectPhase` runs −1…1 with Milo's breathing; effects drift with it.
        let drift = CGFloat(effectPhase) * s * 0.02
        switch pose.effect {
        case .none:
            EmptyView()
        case .zzz:
            glyph("z", size: 0.2).offset(x: s * 0.44, y: -s * 0.46 - drift)
            glyph("z", size: 0.15).offset(x: s * 0.57, y: -s * 0.6 - drift * 1.4)
            glyph("z", size: 0.11).offset(x: s * 0.66, y: -s * 0.71 - drift * 1.8)
        case .question:
            glyph("?", size: 0.3).rotationEffect(.degrees(12)).offset(x: s * 0.52, y: -s * 0.5 - drift)
        case .exclaim:
            glyph("!", size: 0.3).rotationEffect(.degrees(10)).offset(x: s * 0.54, y: -s * 0.5 - drift)
            Capsule().fill(colors.textTertiary).frame(width: s * 0.025, height: s * 0.08)
                .rotationEffect(.degrees(-38)).offset(x: -s * 0.5, y: -s * 0.46)
            Capsule().fill(colors.textTertiary).frame(width: s * 0.025, height: s * 0.06)
                .rotationEffect(.degrees(-62)).offset(x: -s * 0.58, y: -s * 0.34)
        case .dots:
            Circle().fill(colors.textTertiary.opacity(0.6)).frame(width: s * 0.05).offset(x: s * 0.4, y: -s * 0.47)
            Circle().fill(colors.textTertiary.opacity(0.8)).frame(width: s * 0.07).offset(x: s * 0.5, y: -s * 0.57 - drift)
            Circle().fill(colors.textTertiary).frame(width: s * 0.1).offset(x: s * 0.63, y: -s * 0.68 - drift * 1.5)
        case .sparkles:
            let pulse = 1 + CGFloat(effectPhase) * 0.12
            TwinkleShape().fill(MiloInk.spark).frame(width: s * 0.2, height: s * 0.2).scaleEffect(pulse)
                .offset(x: -s * 0.62, y: -s * 0.4)
            TwinkleShape().fill(MiloInk.sparkDeep).frame(width: s * 0.12, height: s * 0.12).scaleEffect(2 - pulse)
                .offset(x: s * 0.66, y: -s * 0.22)
            TwinkleShape().fill(MiloInk.spark).frame(width: s * 0.15, height: s * 0.15).scaleEffect(pulse)
                .offset(x: s * 0.52, y: -s * 0.6)
        case .soundWaves:
            ForEach(0 ..< 2, id: \.self) { index in
                Smile().stroke(
                    colors.textTertiary.opacity(1 - Double(index) * 0.35),
                    style: StrokeStyle(lineWidth: s * 0.028, lineCap: .round)
                )
                .frame(width: s * (0.16 + CGFloat(index) * 0.1), height: s * (0.035 + CGFloat(index) * 0.02))
                .rotationEffect(.degrees(-90))
                .offset(x: s * (0.6 + CGFloat(index) * 0.09) + drift, y: -s * 0.12)
            }
        case .shine:
            TwinkleShape().fill(MiloInk.spark).frame(width: s * 0.17, height: s * 0.17)
                .scaleEffect(1 + CGFloat(effectPhase) * 0.1)
                .offset(x: s * 0.5, y: -s * 0.46)
            TwinkleShape().fill(MiloInk.sparkDeep).frame(width: s * 0.08, height: s * 0.08).offset(x: s * 0.64, y: -s * 0.3)
        }
    }
}
