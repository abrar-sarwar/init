import InItCore
import InItDesignSystem
import SwiftUI

/// "The First Leaf": the reveal that follows the tour, and the way to claim the leaf.
///
/// Milo, bare-headed, with the leaf floating above him and the achievement beside it. Pressing
/// "Equip Leaf" sends the leaf onto his head, claims it for real (the achievement, the cosmetic and
/// the equipped look are saved, each only once) and Milo celebrates, then Today opens.
struct FirstLeafRevealView: View {
    let session: SessionController
    let onFinish: () -> Void

    private enum Phase { case offering, equipping, celebrating }

    @State private var phase: Phase = .offering
    @State private var floatUp = false
    @State private var leafLanded = false
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    private let miloSize: CGFloat = 190

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer(minLength: Spacing.lg)
            SpeechBubble(FirstLeaf.miloLine, tail: .bottom, emphasized: phase == .celebrating)
                .frame(maxWidth: 320)
                .accessibilityIdentifier("firstLeaf.line")
            stage
            achievement
            Spacer(minLength: 0)
            Button {
                Task { await equip() }
            } label: {
                Label(phase == .offering ? "Equip Leaf" : "Equipped", systemImage: phase == .offering ? "leaf.fill" : "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(phase != .offering)
            .accessibilityIdentifier("firstLeaf.equip")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.background.ignoresSafeArea())
        .miloHaptic(phase == .celebrating ? .success : nil, trigger: phase == .celebrating ? 1 : 0)
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { floatUp = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.firstLeaf")
    }

    /// Milo without the leaf, and the leaf: floating above him until it is put on.
    ///
    /// The leaf is an overlay on Milo himself, placed from the same numbers his own sprout uses
    /// (`MiloFigure`: just right of centre, `0.56 * size` above it). It hovers straight above that spot,
    /// then comes straight down onto it, so it never crosses his face and ends exactly where the real
    /// leaf appears when his saved look takes over.
    private var stage: some View {
        MiloAvatarView(
            state: phase == .celebrating ? .celebrating : (phase == .equipping ? .happy : .curious),
            size: miloSize,
            style: leafStyle,
            grounded: true
        )
        // The leaf is his own sprout: it hovers above his head (bobbing) and lands on it.
        .environment(\.miloLeafArrival, leafLanded ? 1 : (floatUp ? 0 : 0.1))
        .accessibilityElement()
        .accessibilityLabel(leafLanded ? "Milo with his first leaf" : "Milo, with the leaf above him")
        .accessibilityIdentifier("firstLeaf.leaf")
        .padding(.top, 70)
        .frame(height: miloSize + 90)
    }

    /// His look with the leaf: before it is claimed it hovers; once claimed it is his for good.
    private var leafStyle: MiloStyle {
        var look = session.profile?.miloAppearance ?? MiloAppearance()
        look.headLeafID = FirstLeaf.reward.id
        return MiloStyle(look)
    }

    private var achievement: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "leaf.fill")
                .font(.title2)
                .foregroundStyle(colors.accentStrong)
                .frame(width: 48, height: 48)
                .background(Circle().fill(colors.accent.opacity(0.3)))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Achievement unlocked").font(Typography.label).tracking(Typography.eyebrowTracking)
                    .foregroundStyle(colors.textTertiary)
                Text(FirstLeaf.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(FirstLeaf.detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("firstLeaf.achievement")
    }

    private func equip() async {
        guard phase == .offering else { return }
        phase = .equipping
        withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.65)) { leafLanded = true }
        // The leaf is claimed for real: achievement, cosmetic and equipped look, each saved once.
        await session.claimFirstLeaf()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 700))
        phase = .celebrating
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 900 : 1700))
        onFinish()
    }
}
