import InItCore
import InItDesignSystem
import SwiftUI

/// A single illustrated vine that stays in place while Milo's scenes change.
struct OnboardingVine: View {
    let scene: OnboardingScene
    let interests: [GoalCategory]
    let hasGoal: Bool
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    private var progress: CGFloat {
        CGFloat(scene.index + 1) / CGFloat(OnboardingScene.allCases.count)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let bed = height * 0.64
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(colors.backgroundSoft)
                    .frame(width: Spacing.xxxl, height: Spacing.sm)
                    .position(x: Spacing.md, y: bed)
                Image(systemName: scene == .meetMilo ? "oval.fill" : "smallcircle.filled.circle")
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(colors.accentStrong)
                    .position(x: Spacing.md, y: bed - Spacing.xxs)
                let vine = Path { path in
                    path.move(to: CGPoint(x: Spacing.md, y: bed))
                    path.addCurve(
                        to: CGPoint(x: width - Spacing.sm, y: height * 0.32),
                        control1: CGPoint(x: width * 0.27, y: -height * 0.14),
                        control2: CGPoint(x: width * 0.62, y: height * 1.46)
                    )
                }
                vine.stroke(colors.border, style: StrokeStyle(lineWidth: Size.hairline, lineCap: .round))
                vine.trimmedPath(from: 0, to: progress)
                    .stroke(colors.accentStrong, style: StrokeStyle(lineWidth: Spacing.xxs, lineCap: .round))
                ForEach(0 ..< min(interests.count, 4), id: \.self) { index in
                    Image(systemName: "leaf.fill")
                        .font(Typography.caption)
                        .foregroundStyle(index.isMultiple(of: 2) ? colors.accentStrong : colors.success)
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -18 : 43))
                        .position(
                            x: width * (0.27 + CGFloat(index) * 0.095),
                            y: height * (index.isMultiple(of: 2) ? 0.4 : 0.7)
                        )
                        .opacity(scene.index >= OnboardingScene.interests.index ? 1 : 0)
                }
                if hasGoal, scene.index >= OnboardingScene.firstGoal.index {
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(Typography.caption)
                        .foregroundStyle(colors.accentStrong)
                        .position(x: width * 0.59, y: height * 0.58)
                }
                if scene.index >= OnboardingScene.circles.index {
                    Image(systemName: "leaf.circle.fill")
                        .font(Typography.title3)
                        .foregroundStyle(colors.accentStrong)
                        .position(x: width * 0.79, y: height * 0.51)
                }
            }
        }
        .frame(height: Size.minimumTouchTarget)
        .allowsHitTesting(false)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: scene)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: interests)
        .accessibilityElement()
        .accessibilityLabel("Onboarding progress")
        .accessibilityValue("Step \(scene.index + 1) of \(OnboardingScene.allCases.count)")
    }
}
