import InItCore
import InItDesignSystem
import SwiftUI

public extension AchievementDefinition {
    /// Big enough for the full-screen moment: the rarest tiers, a streak of a month or more, a hundred of something.
    /// Everything else gets the regular celebration card, so this stays special.
    var isMajorMilestone: Bool {
        // Effort, not rarity: a rare unlock that takes one step (being early, meeting Milo) gets the ordinary card.
        (rarity >= .epic && target > 1) || (rule == .streak && target >= 30) || (category == .consistency && target >= 100)
    }
}

/// Level 4: the cinematic moment for something genuinely big. The screen goes deep forest green, the number climbs, Milo
/// arrives celebrating, leaves fall, and a card holds what was done, with an optional share. One tap to go on. With
/// Reduce Motion everything is simply there, without movement.
@MainActor
public struct MilestoneCelebrationView: View {
    let eyebrow: String
    let number: Int?
    let unit: String
    let title: String
    let detail: String
    let miloLine: String
    let shareText: String
    let onDone: () -> Void

    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @State private var stage = 0
    @State private var shown = 0

    public init(
        eyebrow: String = "Milestone", number: Int?, unit: String, title: String, detail: String, miloLine: String,
        shareText: String, onDone: @escaping () -> Void
    ) {
        self.eyebrow = eyebrow
        self.number = number
        self.unit = unit
        self.title = title
        self.detail = detail
        self.miloLine = miloLine
        self.shareText = shareText
        self.onDone = onDone
    }

    public var body: some View {
        // Short screens (iPhone SE): a smaller number and Milo, so everything fits between the status bar and the
        // buttons. Measured, not guessed from the device.
        GeometryReader { proxy in
            content(compact: proxy.size.height < 700)
        }
    }

    private func content(compact: Bool) -> some View {
        let miloSize = compact ? Size.miloCompanion : Size.miloStage
        return ZStack {
            backdrop
            VStack(spacing: compact ? Spacing.md : Spacing.lg) {
                Spacer(minLength: Spacing.xl)
                Text(eyebrow)
                    .font(Typography.label).tracking(Typography.eyebrowTracking).textCase(.uppercase)
                    .foregroundStyle(colors.textOnSelected.opacity(0.75))
                    .opacity(stage >= 1 ? 1 : 0)
                if let number {
                    VStack(spacing: 0) {
                        Text("\(shown)")
                            .font(Typography.hero(size: compact ? 84 : 112))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(shown)))
                            .foregroundStyle(colors.textOnSelected)
                        Text(unit)
                            .font(Typography.title3)
                            .foregroundStyle(colors.textOnSelected.opacity(0.85))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(number) \(unit)")
                    .scaleEffect(stage >= 1 || reduceMotion ? 1 : 0.7)
                    .opacity(stage >= 1 ? 1 : 0)
                }
                ZStack {
                    ConfettiBurst(isActive: stage >= 2 && !reduceMotion, spread: 190, pieceCount: 36)
                        .allowsHitTesting(false)
                    MiloAvatarView(state: .celebrating, size: miloSize, animated: !reduceMotion)
                        .accessibilityHidden(true)
                }
                // Celebrating, his arms and sprout reach above his body: the extra height keeps them inside his own
                // space instead of over the caption above.
                .frame(height: miloSize * 1.45, alignment: .bottom)
                .offset(y: stage >= 2 || reduceMotion ? 0 : 60)
                .opacity(stage >= 2 ? 1 : 0)
                // Milo's own words, right under him with the tail pointing at him; the card below holds the facts. (The
                // bubble used to sit inside the card, its tail poking into the card's text and Milo standing on its edge.)
                SpeechBubble(miloLine, tail: .top, emphasized: true)
                    .opacity(stage >= 2 ? 1 : 0)
                card
                    .offset(y: stage >= 3 || reduceMotion ? 0 : 40)
                    .opacity(stage >= 3 ? 1 : 0)
                Spacer(minLength: Spacing.md)
                actions
                    .opacity(stage >= 3 ? 1 : 0)
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.lg)
            .frame(maxWidth: 460)
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: stage == 1)
        .sensoryFeedback(.success, trigger: stage == 3)
        .task { await play() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("milestone.celebration")
    }

    private var backdrop: some View {
        ZStack {
            colors.background
            RadialGradient(
                colors: [colors.accentStrong.opacity(0.9), colors.selected],
                center: .init(x: 0.5, y: 0.32), startRadius: 10, endRadius: 520
            )
        }
        .ignoresSafeArea()
        .opacity(stage >= 0 ? 1 : 0)
    }

    private var card: some View {
        VStack(spacing: Spacing.sm) {
            Text(title)
                .font(Typography.title2).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
            Text(detail)
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity)
        .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .shadow(color: colors.shadow, radius: Elevation.floatingShadowRadius, y: Elevation.floatingShadowY)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            Button("Keep going", action: onDone)
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("milestone.celebration.dismiss")
            ShareLink(item: shareText) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.inIt(.secondary, fullWidth: true))
            .accessibilityIdentifier("milestone.celebration.share")
        }
    }

    /// Stages: the colour, then the number climbing, then Milo, then the card.
    private func play() async {
        guard !reduceMotion else {
            stage = 3
            shown = number ?? 0
            return
        }
        withAnimation(.easeOut(duration: 0.35)) { stage = 0 }
        try? await Task.sleep(for: .milliseconds(200))
        withAnimation(Motion.bouncy(reduceMotion: false)) { stage = 1 }
        if let number {
            // About 0.8 s however big the number: a handful of steps, then the exact value.
            let steps = min(number, 12)
            for step in 1 ... max(steps, 1) {
                try? await Task.sleep(for: .milliseconds(65))
                withAnimation(.snappy(duration: 0.12)) { shown = number * step / max(steps, 1) }
            }
            shown = number
        }
        try? await Task.sleep(for: .milliseconds(150))
        withAnimation(Motion.bouncy(reduceMotion: false)) { stage = 2 }
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(Motion.standard(reduceMotion: false)) { stage = 3 }
    }
}

extension MilestoneCelebrationView {
    /// The full-screen moment for an achievement unlock.
    init(celebration: AchievementCelebration, onDone: @escaping () -> Void) {
        let definition = celebration.definition
        let isStreak = definition.rule == .streak
        self.init(
            eyebrow: isStreak ? "Streak" : "Milestone",
            // A number only where its unit is certain: days for a streak, commitments for consistency.
            number: definition.target > 1 && (isStreak || definition.category == .consistency) ? definition.target : nil,
            unit: isStreak ? "days in a row" : "commitments kept",
            title: definition.title,
            detail: definition.detail,
            miloLine: definition.miloLine,
            shareText: "I reached \u{201C}\(definition.title)\u{201D} in InIt. \(definition.detail)",
            onDone: onDone
        )
    }
}
