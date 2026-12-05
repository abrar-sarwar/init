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
/// The body outline and normalized attachment points are shared by every expression and outfit.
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
    @Environment(\.isOffScreen) private var isOffScreen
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
        reduceMotion || !animated || scenePhase == .background || isOffScreen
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
                    effectPhase: pose.effect == .none ? 0 : (sample.breath * 5).rounded() / 5,
                    stride: (sample.stride * 12).rounded() / 12,
                    gesture: (sample.gesture * 12).rounded() / 12,
                    // The stem trails his movement a little, and lifts with his breath.
                    lean: ((-sample.rotation * 1.4 + sample.breath * 4 + sample.lift * 60) * 2).rounded() / 2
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
