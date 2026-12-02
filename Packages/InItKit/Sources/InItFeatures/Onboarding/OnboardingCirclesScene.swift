import InItCore
import InItDesignSystem
import SwiftUI

/// "Different goals. Growing together."
///
/// The garden above tells it: other peas come in from either side, then everyone settles into one
/// pod. That plays once; coming back to this scene shows the pod already together. Below, the
/// three ways to grow, each with a small picture, are a choice and not a requirement: starting on
/// your own is a full answer, and nothing is shared or sent whichever is picked.
struct CirclesScene: View {
    let viewModel: OnboardingViewModel
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    var body: some View {
        OnboardingPage(
            "Different goals. Growing together.",
            subtitle: "Everyone works on their own thing, and cheers the others on."
        ) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                ForEach(ParticipationPreference.allCases, id: \.self) { option in
                    choice(option)
                }
            }
            Text("Illustrated peas, not real people. Nothing is shared and nobody is invited unless you choose to.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
        .task {
            guard !viewModel.hasSeenCircles else { return }
            // The other peas walk in first; then everyone comes together.
            try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 1.5))
            guard !Task.isCancelled else { return }
            viewModel.circlesArrived()
            viewModel.advanceDialogue()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.circles")
    }

    private func choice(_ option: ParticipationPreference) -> some View {
        let isSelected = viewModel.participation == option
        return Button { viewModel.choose(option) } label: {
            VStack(spacing: Spacing.xs) {
                ParticipationArt(option: option, style: viewModel.style)
                    .frame(height: 64)
                Text(Self.title(option))
                    .font(isSelected ? Typography.footnote.weight(.bold) : Typography.footnote)
                    .foregroundStyle(isSelected ? colors.textPrimary : colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity)
            .background(isSelected ? colors.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(isSelected ? colors.accentStrong : colors.border, lineWidth: isSelected ? 2 : Size.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(option))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("onboarding.participation.\(option.rawValue)")
    }

    static func title(_ option: ParticipationPreference) -> String {
        switch option {
        case .independently: "On my own"
        case .withFriends: "With friends"
        case .findCommunity: "With a Circle"
        }
    }
}

/// The little picture on each choice: one Milo, a pod of friends, or a couple of pods.
/// The other peas are illustrations, drawn in fixed sample looks; they are not people.
struct ParticipationArt: View {
    let option: ParticipationPreference
    let style: MiloStyle

    private var me: PodMember {
        PodMember(id: "you", name: "You", style: style, isViewer: true)
    }

    var body: some View {
        switch option {
        case .independently:
            MiloAvatarView(state: .happy, size: 46, style: style, animated: false, grounded: true)
        case .withFriends:
            // Two on the ground together. No pod, so nobody's feet hang out of anything.
            HStack(spacing: -6) {
                MiloAvatarView(state: .happy, size: 40, style: OnboardingSamples.members[0].style, animated: false, grounded: true)
                MiloAvatarView(state: .happy, size: 40, style: style, animated: false, grounded: true)
            }
        case .findCommunity:
            HStack(spacing: -10) {
                MiloAvatarView(state: .happy, size: 32, style: OnboardingSamples.members[1].style, animated: false, grounded: true)
                MiloAvatarView(state: .happy, size: 36, style: style, animated: false, grounded: true)
                MiloAvatarView(state: .happy, size: 32, style: OnboardingSamples.members[2].style, animated: false, grounded: true)
            }
        }
    }
}

/// How a participation choice is named outside onboarding (the chip on a profile). The choice
/// itself is made in `CirclesScene`; this keeps the wording other screens already show.
enum ParticipationScene {
    static func title(_ option: ParticipationPreference) -> String {
        switch option {
        case .independently: "Grow on my own"
        case .withFriends: "Grow with friends"
        case .findCommunity: "Find my people"
        }
    }
}
