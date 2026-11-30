import InItCore
import InItDesignSystem
import SwiftUI

/// Scene six: what a circle is, shown rather than explained.
///
/// Your Milo stands alone. An empty pod arrives. Your Milo hops in, then one example Milo joins,
/// then another, then another, each plainly a different character. By the end there is a small
/// pod and one sentence saying what it means.
///
/// The sequence is a handful of timed steps, never a gate: the main button works throughout, and
/// "Skip the animation" jumps straight to the finished picture. Under Reduce Motion the finished
/// picture is simply shown.
struct CirclesScene: View {
    let viewModel: OnboardingViewModel
    /// 0: alone · 1: the pod arrives · 2: you're in it · 3–5: example Milos join ·
    /// 6: together, with a short cheer · 7: settled
    @State private var step = 0
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let cheerStep = 6
    private static let lastStep = 7

    /// The whole pod is on screen and the explanation is showing.
    private var isFinished: Bool {
        step >= Self.cheerStep
    }

    private var me: PodMember {
        PodMember(id: "you", name: viewModel.firstName ?? "You", style: viewModel.style, isViewer: true)
    }

    /// Who is in the pod at this step. Your Milo stays in the middle as others arrive either side.
    private var members: [PodMember] {
        let samples = OnboardingSamples.members
        switch step {
        case ..<2: return []
        case 2: return [me]
        case 3: return [samples[0], me]
        case 4: return [samples[0], me, samples[1]]
        default: return [samples[0], me, samples[1], samples[2]]
        }
    }

    var body: some View {
        HeroScene {
            SpeechBubble(viewModel.line, tail: .bottom, emphasized: isFinished)
                .id(viewModel.line)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityIdentifier("onboarding.milo.line")
            stage
                .frame(height: 230)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isFinished
                    ? "Your Milo sitting in a pod with three example Milos, each one different"
                    : "Your Milo, about to join a pod")
            VStack(spacing: Spacing.sm) {
                Text("Circles bring people together around their goals. Everyone has their own Milo, and together you make a pod.")
                    .font(Typography.body)
                    .foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The other peas here are just drawings, not real people.")
                    .font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .opacity(isFinished ? 1 : 0)
            .accessibilityHidden(!isFinished)
            Button("Skip the animation") { finish() }
                .buttonStyle(.plain)
                .font(Typography.footnote)
                .foregroundStyle(colors.accentStrong)
                .frame(minHeight: Size.minimumTouchTarget)
                .opacity(isFinished ? 0 : 1)
                .disabled(isFinished)
                .accessibilityIdentifier("onboarding.circles.skip")
        }
        .animation(Motion.standard(reduceMotion: reduceMotion), value: step)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.line)
        .task { await play() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.scene.circles")
    }

    private var stage: some View {
        GeometryReader { proxy in
            let podWidth = min(proxy.size.width, 330)
            ZStack(alignment: .bottom) {
                if step >= 1 {
                    PodView(
                        members: members,
                        mood: step == Self.cheerStep ? .celebrating : .calm,
                        animated: !reduceMotion,
                        width: podWidth,
                        maximumPeaSize: 78
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, Spacing.sm)
                }
                if step < 2 {
                    MiloAvatarView(state : viewModel.animator.state, size: step == 0 ? 132 : 96, grounded: step == 0)
                        .offset(y: step == 0 ? -Spacing.xl: -104)
                        .transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
    }

    private func finish() {
        step = Self.lastStep
        viewModel.finishDialogue()
    }

    /// The timed walk through the steps. Cancelled with the view; skipping simply overtakes it.
    private func play() async {
        guard !reduceMotion else {
            finish()
            return
        }
        // The last pause is the cheer itself, after which everyone settles.
        let pauses: [Double] = [1.5, 0.9, 0.9, 0.75, 0.75, 0.6, 2.4]
        for pause in pauses {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, step < Self.lastStep else { return }
            step += 1
            if step == Self.cheerStep {
                viewModel.finishDialogue()
            }
        }
    }
}
