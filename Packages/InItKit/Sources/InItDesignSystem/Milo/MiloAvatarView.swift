import SwiftUI

/// Milo: one expressive pea.
///
/// This is the single renderer for the character. Every surface (onboarding, Today, a pod, a
/// leaderboard row, a share card) draws Milo through this view, so a personalised Milo looks the
/// same everywhere and at every size. The drawing is layered:
///
///     backdrop → wardrobe (behind) → feet → arms → body → garment → face → wardrobe (front) → effects
///
/// What Milo wears comes from `MiloStyle`; what Milo is doing comes from `MiloPose`. Movement is
/// sampled from a clock (`MiloPose.motion(at:)`), so it is identical for any renderer and stops
/// completely under Reduce Motion while the expression itself is kept.
///
/// The artwork is provisional pending founder approval of the final mascot; replacing it means
/// replacing this file and `MiloWardrobeLayers.swift`, not the call sites.
public struct MiloAvatarView: View {
    private let state: MiloAnimationState
    private let size: CGFloat
    private let explicitStyle: MiloStyle?
    private let showsBackdrop: Bool
    private let animated: Bool
    private let seed: Int
    private let grounded: Bool
    private let seated: Bool
    @Environment(\.miloStyle) private var environmentStyle
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var pop = false

    /// - Parameter style: `nil` wears the signed-in user's Milo from the environment.
    public init(expression: MiloExpression = .happy, size: CGFloat = 120, style: MiloStyle? = nil) {
        self.init(state: expression.animationState, size: size, style: style)
    }

    /// - Parameters:
    ///   - animated: pass `false` for grids and lists of many small Milos.
    ///   - seed: any stable number (a hash of the member's id). Keeps several Milos from moving in unison.
    ///   - grounded: draws a small shadow under Milo so he stands on something.
    ///   - seated: tucks the feet away, for a Milo sitting in a pod.
    public init(
        state: MiloAnimationState,
        size: CGFloat = 120,
        style: MiloStyle? = nil,
        showsBackdrop: Bool = false,
        animated: Bool = true,
        seed: Int = 0,
        grounded: Bool = false,
        seated: Bool = false
    ) {
        self.state = state
        self.size = size
        explicitStyle = style
        self.showsBackdrop = showsBackdrop
        self.animated = animated
        self.seed = seed
        self.grounded = grounded
        self.seated = seated
    }

    private var still: Bool {
        reduceMotion || !animated || scenePhase == .background
    }

    private var style: MiloStyle {
        explicitStyle ?? environmentStyle
    }

    /// The user's resting face replaces neutral states only; a celebration is still a celebration.
    private var shownState: MiloAnimationState {
        (state.isNeutral ? style.resting : nil) ?? state
    }

    public var body: some View {
        let style = style
        let pose = MiloPose(shownState)
        let side = size * (showsBackdrop && style.backdrop != .none ? 1.6 : 1.15)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { context in
            let sample = pose.motion(at: context.date.timeIntervalSinceReferenceDate, seed: seed, still: still)
            ZStack {
                if showsBackdrop {
                    MiloBackdropView(backdrop: style.backdrop, s: size)
                }
                if grounded {
                    Ellipse()
                        .fill(MiloInk.line.opacity(0.10))
                        .frame(width: size * (0.62 - 0.9 * sample.lift), height: size * 0.09)
                        .offset(y: size * 0.52)
                }
                MiloFigure(
                    style: style,
                    pose: pose,
                    size: size,
                    seated: seated,
                    blink: sample.isBlinking,
                    waveAngle: (sample.waveAngle / 2).rounded() * 2,
                    effectPhase: pose.effect == .none ? 0 : (sample.breath * 5).rounded() / 5
                )
                .equatable()
                .scaleEffect(
                    x: 1 + sample.squash - sample.breath * 0.006,
                    y: 1 - sample.squash + sample.breath * 0.014,
                    anchor: .bottom
                )
                .rotationEffect(.degrees(sample.rotation), anchor: .bottom)
                .offset(y: -sample.lift * size)
                .scaleEffect(pop ? 1.08 : 1, anchor: .bottom)
                MiloDecorationView(decoration: style.decoration, s: size, drifting: sample.breath > 0)
            }
            .frame(width: side, height: side)
        }
        .frame(width: side, height: side)
        .onChange(of: shownState) { _, _ in
            // A quick squish sells the change of expression. Skipped when nothing should move.
            guard !still else { return }
            pop = true
            withAnimation(Motion.bouncy(reduceMotion: reduceMotion)) { pop = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Milo")
        .accessibilityValue(shownState.displayName)
    }
}

// MARK: - Figure

/// The drawing itself, with everything that changes it. Equatable so a clock tick that changes
/// nothing visible (most of them) costs nothing.
struct MiloFigure: View, Equatable {
    let style: MiloStyle
    let pose: MiloPose
    let size: CGFloat
    let seated: Bool
    let blink: Bool
    let waveAngle: Double
    let effectPhase: Double
    /// Marks around Milo (a question mark, sleepy z's) follow the theme so they read on dark surfaces.
    /// His own face and body never change with the theme.
    @Environment(\.colors) private var colors

    /// Compares only what changes the drawing, so the environment value above doesn't defeat it.
    nonisolated static func == (lhs: MiloFigure, rhs: MiloFigure) -> Bool {
        lhs.style == rhs.style && lhs.pose == rhs.pose && lhs.size == rhs.size && lhs.seated == rhs.seated
            && lhs.blink == rhs.blink && lhs.waveAngle == rhs.waveAngle && lhs.effectPhase == rhs.effectPhase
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

    var body: some View {
        ZStack {
            MiloWardrobeLayer(layer: .back, style: style, s: s)
            if !seated {
                feet
            }
            if detail != .minimal {
                arms(front: false)
            }
            bodyShape
            MiloWardrobeLayer(layer: .garment, style: style, s: s)
                .mask(PeaBodyShape().frame(width: bodyWidth, height: bodyHeight))
            if pose.cheeks, detail == .full {
                cheeks
            }
            eyes
            if detail != .minimal {
                brows
            }
            mouth
            MiloWardrobeLayer(layer: .front, style: style, s: s, hidesShoes: seated)
            if detail != .minimal {
                arms(front: true)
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
            PeaBodyShape().fill(style.body.shade.color)
            // The main tone sits up and to the left, leaving a crescent of shade underneath.
            PeaBodyShape().fill(style.body.fill.color)
                .frame(width: bodyWidth * 0.95, height: bodyHeight * 0.94)
                .offset(x: -s * 0.022, y: -s * 0.028)
            if detail != .minimal {
                Ellipse().fill(style.body.light.color)
                    .frame(width: s * 0.17, height: s * 0.085)
                    .rotationEffect(.degrees(-38))
                    .offset(x: -s * 0.25, y: -s * 0.27)
                Circle().fill(style.body.light.color)
                    .frame(width: s * 0.04)
                    .offset(x: -s * 0.36, y: -s * 0.14)
            }
        }
        .frame(width: bodyWidth, height: bodyHeight)
        .clipShape(PeaBodyShape())
    }

    private var feet: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            Ellipse().fill(style.body.shade.color)
                .frame(width: s * 0.2, height: s * 0.115)
                .offset(x: CGFloat(side) * s * 0.19, y: s * 0.462)
        }
    }

    private var cheeks: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            Ellipse().fill(style.body.shade.color.opacity(0.75))
                .frame(width: s * 0.11, height: s * 0.065)
                .offset(x: CGFloat(side) * s * 0.285, y: s * 0.055)
        }
    }

    // MARK: Arms

    /// Arms are short rounded limbs in the body's shade. Most sit behind the body and peek out at
    /// the sides; a few poses bring a hand in front.
    @ViewBuilder
    private func arms(front: Bool) -> some View {
        switch pose.arms {
        case .hidden:
            EmptyView()
        case .rest:
            if !front {
                arm(side: 1, degrees: 156)
                arm(side: -1, degrees: 156)
            }
        case .open:
            if !front {
                arm(side: 1, degrees: 118)
                arm(side: -1, degrees: 118)
            }
        case .bothUp:
            if !front {
                arm(side: 1, degrees: 34)
                arm(side: -1, degrees: 34)
            }
        case .oneUp:
            if !front {
                arm(side: 1, degrees: 28)
                arm(side: -1, degrees: 156)
            }
        case .wave:
            if !front {
                arm(side: 1, degrees: waveAngle)
                arm(side: -1, degrees: 156)
            }
        case .chin:
            if front {
                hand(x: 0.17, y: 0.2)
            } else {
                arm(side: -1, degrees: 156)
            }
        case .hips:
            // Hands on hips: each arm is a loop behind the body, so only the elbow shows.
            if !front {
                akimbo(side: 1)
                akimbo(side: -1)
            }
        }
    }

    /// A limb anchored at the shoulder. `degrees` is measured from straight up, opening outward.
    private func arm(side: CGFloat, degrees: Double, length: CGFloat = 0.27) -> some View {
        Capsule().fill(style.body.shade.color)
            .frame(width: s * 0.125, height: s * length)
            .rotationEffect(.degrees(degrees * Double(side)), anchor: .bottom)
            .offset(x: side * s * 0.43, y: s * (0.06 - length / 2))
    }

    /// A bent arm with the hand on the hip: a ring tucked behind the body's edge.
    private func akimbo(side: CGFloat) -> some View {
        Ellipse().strokeBorder(style.body.shade.color, lineWidth: s * 0.105)
            .frame(width: s * 0.36, height: s * 0.42)
            .rotationEffect(.degrees(Double(side) * 14))
            .offset(x: side * s * 0.47, y: s * 0.13)
    }

    /// A hand resting on the body. The darker rim keeps it from reading as a spot.
    private func hand(x: CGFloat, y: CGFloat) -> some View {
        Circle().fill(style.body.shade.color)
            .overlay(Circle().strokeBorder(style.body.shade.mixed(with: ColorValue(hex: 0x222622), by: 0.22).color, lineWidth: s * 0.014))
            .frame(width: s * 0.15)
            .offset(x: x * s, y: y * s)
    }

    // MARK: Face

    private var eyeY: CGFloat {
        -s * 0.07
    }

    private var eyes: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            eye(side: CGFloat(side))
                .offset(x: CGFloat(side) * s * 0.15 + gaze.width, y: eyeY + gaze.height)
        }
    }

    private var gaze: CGSize {
        switch pose.eyes {
        case .lookUp: CGSize(width: s * 0.012, height: -s * 0.022)
        case .lookSide: CGSize(width: -s * 0.024, height: 0)
        default: .zero
        }
    }

    private var resolvedEyes: MiloPose.Eyes {
        guard blink else { return pose.eyes }
        switch pose.eyes {
        case .open, .wide, .lookUp, .lookSide, .determined: return .closed
        default: return pose.eyes
        }
    }

    @ViewBuilder
    private func eye(side: CGFloat) -> some View {
        let line = MiloInk.line
        switch resolvedEyes {
        case .closed:
            Smile().stroke(line, style: StrokeStyle(lineWidth: s * 0.028, lineCap: .round))
                .frame(width: s * 0.095, height: s * 0.018)
        case .sleepy:
            Capsule().fill(line).frame(width: s * 0.105, height: s * 0.028)
                .rotationEffect(.degrees(Double(side) * 7))
        case .arcs:
            Smile().stroke(line, style: StrokeStyle(lineWidth: s * 0.032, lineCap: .round))
                .frame(width: s * 0.105, height: s * 0.045)
                .scaleEffect(y: -1)
        case .stars:
            TwinkleShape().fill(line).frame(width: s * 0.16, height: s * 0.16)
        case .wide:
            ZStack {
                Circle().fill(line).frame(width: s * 0.14)
                if detail != .minimal {
                    Circle().fill(MiloInk.glint).frame(width: s * 0.046).offset(x: s * 0.024, y: -s * 0.03)
                    Circle().fill(MiloInk.glint).frame(width: s * 0.02).offset(x: -s * 0.028, y: s * 0.032)
                }
            }
        case .determined:
            openEye(width: 0.086, height: 0.112)
                .mask(Rectangle().frame(width: s * 0.14, height: s * 0.112).offset(y: s * 0.034))
        case .open, .lookUp, .lookSide:
            openEye(width: 0.084, height: 0.122)
        }
    }

    private func openEye(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Ellipse().fill(MiloInk.line).frame(width: s * width, height: s * height)
            if detail != .minimal {
                Circle().fill(MiloInk.glint).frame(width: s * 0.032)
                    .offset(x: s * 0.014 + gaze.width * 0.4, y: -s * 0.03 + gaze.height * 0.4)
            }
        }
    }

    @ViewBuilder private var brows: some View {
        let brow = Capsule().fill(MiloInk.line).frame(width: s * 0.09, height: s * 0.024)
        switch pose.brows {
        case .none:
            EmptyView()
        case .raised:
            brow.offset(x: -s * 0.15, y: -s * 0.19)
            brow.rotationEffect(.degrees(-8)).offset(x: s * 0.155, y: -s * 0.225)
        case .lifted:
            brow.rotationEffect(.degrees(-9)).offset(x: -s * 0.155, y: -s * 0.215)
            brow.rotationEffect(.degrees(9)).offset(x: s * 0.155, y: -s * 0.215)
        case .worried:
            brow.rotationEffect(.degrees(-15)).offset(x: -s * 0.155, y: -s * 0.2)
            brow.rotationEffect(.degrees(15)).offset(x: s * 0.155, y: -s * 0.2)
        case .determined:
            brow.rotationEffect(.degrees(5)).offset(x: -s * 0.15, y: -s * 0.168)
            brow.rotationEffect(.degrees(-5)).offset(x: s * 0.15, y: -s * 0.168)
        }
    }

    @ViewBuilder private var mouth: some View {
        let line = MiloInk.line
        let stroke = StrokeStyle(lineWidth: s * 0.032, lineCap: .round)
        let y = s * 0.105
        switch pose.mouth {
        case .soft:
            Smile().stroke(line, style: stroke).frame(width: s * 0.11, height: s * 0.038).offset(y: y)
        case .smile:
            Smile().stroke(line, style: stroke).frame(width: s * 0.17, height: s * 0.065).offset(y: y)
        case .grin:
            Smile().stroke(line, style: stroke).frame(width: s * 0.24, height: s * 0.085).offset(y: y)
        case .openSmile:
            OpenMouth().fill(line)
                .frame(width: s * 0.2, height: s * 0.1)
                .overlay(alignment: .bottom) {
                    if detail == .full {
                        Ellipse().fill(MiloInk.tongue).frame(width: s * 0.11, height: s * 0.06).offset(y: s * 0.022)
                    }
                }
                .clipShape(OpenMouth())
                .offset(y: y + s * 0.02)
        case .flat:
            Capsule().fill(line).frame(width: s * 0.09, height: s * 0.03).offset(y: y + s * 0.01)
        case .sideFlat:
            Capsule().fill(line).frame(width: s * 0.085, height: s * 0.03).rotationEffect(.degrees(-9))
                .offset(x: s * 0.045, y: y + s * 0.012)
        case .smallO:
            Ellipse().fill(line).frame(width: s * 0.06, height: s * 0.072).offset(y: y + s * 0.015)
        case .wobble:
            Wobble().stroke(line, style: stroke).frame(width: s * 0.12, height: s * 0.03).offset(y: y + s * 0.015)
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

#if os(iOS)
    #Preview("Milo") {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: Spacing.xl) {
                ForEach(MiloAnimationState.allCases) { MiloAvatarView(state: $0, size: 64) }
                ForEach(MiloStyle.bodyColors) { MiloAvatarView(size: 64, style: MiloStyle(colorID: $0.id)) }
                ForEach(MiloStyle.Hat.allCases) { MiloAvatarView(size: 64, style: MiloStyle(hatID: $0.rawValue)) }
            }
            .padding()
        }
        .theme(.matcha)
    }
#endif
