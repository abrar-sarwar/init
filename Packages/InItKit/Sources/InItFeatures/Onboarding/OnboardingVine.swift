import InItCore
import InItDesignSystem
import SwiftUI

/// The same seed, stem and leaves at both the progress strip and the illustrated scene scale.
struct OnboardingVine: View {
    let scene: OnboardingScene
    let interests: [GoalCategory]
    let hasGoal: Bool
    var isScene = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private var growth: CGFloat {
        switch scene {
        case .meetMilo: 0
        case .name: 0.19
        case .interests: interests.isEmpty ? 0.32 : 0.48
        case .firstGoal: hasGoal ? 0.68 : 0.53
        case .appleHealth: 0.74
        case .circles: 0.83
        case .participation: 0.91
        case .ready: 1
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let point: (CGFloat, CGFloat) -> CGPoint = { CGPoint(x: $0 * width, y: $1 * height) }
            let stem = Path { path in
                path.move(to: point(0.06, 0.76))
                path.addCurve(to: point(0.42, 0.50), control1: point(0.18, 0.73), control2: point(0.28, 0.33))
                path.addCurve(to: point(0.71, 0.63), control1: point(0.52, 0.64), control2: point(0.61, 0.79))
                path.addCurve(to: point(0.95, 0.24), control1: point(0.82, 0.46), control2: point(0.84, 0.27))
            }
            ZStack {
                stem.trim(from: 0, to: growth)
                    .stroke(colors.accentStrong, style: StrokeStyle(lineWidth: isScene ? Spacing.xxs : Size.hairline, lineCap: .round))
                LeafShape()
                    .fill(colors.accentStrong)
                    .frame(width: isScene ? Spacing.lg : Spacing.sm, height: isScene ? Spacing.md : Spacing.xs)
                    .rotationEffect(.degrees(70))
                    .position(point(0.06, 0.76))
                leaf(at: point(0.23, 0.39), turning: -32, open: growth >= 0.32)
                leaf(at: point(0.39, 0.66), turning: 133, open: growth >= 0.48)
                leaf(at: point(0.54, 0.55), turning: -51, open: hasGoal && growth >= 0.68)
                leaf(at: point(0.73, 0.72), turning: 153, open: growth >= 0.83)
                leaf(at: point(0.86, 0.37), turning: -58, open: growth >= 0.91)
                leaf(at: point(0.95, 0.21), turning: 3, open: growth >= 1)
            }
        }
        .frame(height: isScene ? Size.miloStage : Size.minimumTouchTarget)
        .allowsHitTesting(false)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: growth)
        .accessibilityElement()
        .accessibilityLabel("Onboarding progress")
        .accessibilityValue("Step \(scene.index + 1) of \(OnboardingScene.allCases.count)")
        .accessibilityHidden(isScene)
    }

    private func leaf(at point: CGPoint, turning: Double, open: Bool) -> some View {
        LeafShape()
            .fill(colors.selected)
            .frame(width: isScene ? Spacing.xxl : Spacing.md, height: isScene ? Spacing.xl : Spacing.sm)
            .rotationEffect(.degrees(turning))
            .scaleEffect(open ? 1 : 0.1, anchor: .bottomLeading)
            .opacity(open ? 1 : 0)
            .position(point)
    }
}
