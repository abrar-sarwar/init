import InItCore
import InItDesignSystem
import SwiftUI

/// What a finished session adds up to. Short and warm: Milo celebrates, the numbers count up, and the next step is one tap
/// away. Sessions that ended early are met kindly, and nothing earned is ever taken back.
@MainActor
struct FocusCompletionView: View {
    let completion: FocusSessionController.Completion
    let done: () -> Void
    let another: () -> Void
    @State private var shown = false
    @State private var counted: TimeInterval = 0
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    @Environment(\.miloStyle) private var miloStyle

    private var record: FocusSessionRecord {
        completion.record
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer(minLength: Spacing.md)
            MiloAvatarView(
                state: completion.wasTooShort ? .encouraging : .celebrating,
                size: 150,
                style: miloStyle,
                animated: !reduceMotion
            )
            .scaleEffect(shown || reduceMotion ? 1 : 0.7)
            .accessibilityHidden(true)
            VStack(spacing: Spacing.xs) {
                Text(headline).font(Typography.title).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                    .accessibilityIdentifier("focus.done.headline")
                Text(FocusStatsBuilder.duration(counted))
                    .font(.system(size: 64, weight: .heavy, design: .rounded)).monospacedDigit()
                    .foregroundStyle(colors.accentStrong).contentTransition(.numericText())
                    .accessibilityIdentifier("focus.done.duration")
                Text(subhead).font(Typography.subheadline).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
            }
            facts
            Spacer(minLength: Spacing.md)
            VStack(spacing: Spacing.sm) {
                Button("Start another") { another() }.buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("focus.done.another")
                HStack(spacing: Spacing.sm) {
                    ShareLink(item: shareText) { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.inIt(.secondary, fullWidth: true))
                    Button("Done") { done() }.buttonStyle(.inIt(.secondary, fullWidth: true)).accessibilityIdentifier("focus.done.close")
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.background.ignoresSafeArea())
        .onAppear {
            withAnimation(Motion.bouncy(reduceMotion: reduceMotion)) { shown = true }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9)) { counted = record.focusedSeconds }
            if reduceMotion {
                counted = record.focusedSeconds
            }
        }
        .sensoryFeedback(.success, trigger: shown)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.focusDone")
    }

    private var headline: String {
        if completion.wasTooShort {
            return "That was a short one"
        }
        if completion.endedEarly {
            return "Good stopping point"
        }
        return record.isShared ? "You locked in together" : "Locked in"
    }

    private var subhead: String {
        if completion.wasTooShort {
            return "Sessions under a minute aren't saved. Whenever you're ready."
        }
        if completion.endedEarly {
            return "What you did still counts."
        }
        return record.isShared ? "Focusing is easier with company." : "Quiet work is still work."
    }

    @ViewBuilder private var facts: some View {
        if !completion.wasTooShort {
            VStack(spacing: Spacing.sm) {
                if let goal = completion.goal, let status = completion.goalStatus {
                    row(symbol: "target", title: goal.title, detail: progressText(status))
                }
                if record.isShared {
                    let others = max(0, completion.participantCount - 1)
                    row(
                        symbol: "person.2", title: "With \(others) \(others == 1 ? "friend" : "friends")",
                        detail: "\(FocusStatsBuilder.duration(completion.roomSeconds ?? record.togetherSeconds)) focused together"
                    )
                }
                ForEach(completion.unlocked) { unlock in
                    if let copy = AchievementCatalog.copy(for: unlock.achievementID) {
                        row(symbol: "sparkles", title: "Unlocked: \(copy.title)", detail: copy.detail)
                            .accessibilityIdentifier("focus.done.unlock")
                    }
                }
                row(
                    symbol: record.environment.symbolName,
                    title: record.environment.title,
                    detail: record.breakSeconds > 0 ? "Plus \(FocusStatsBuilder.duration(record.breakSeconds)) of breaks" : "No breaks taken"
                )
            }
        }
    }

    private func progressText(_ status: CommitmentStatus) -> String {
        guard status.target > 0 else { return "Logged" }
        let done = FocusStatsBuilder.duration(status.accumulated), target = FocusStatsBuilder.duration(status.target)
        return status.state == .complete ? "Done for now: \(done) of \(target)" : "\(done) of \(target)"
    }

    private func row(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: symbol).foregroundStyle(colors.accentStrong).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary).lineLimit(1)
                Text(detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Spacer()
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .combine)
    }

    private var shareText: String {
        "I focused for \(FocusStatsBuilder.duration(record.focusedSeconds))\(record.isShared ? " with friends" : "") on InIt. We're in it together."
    }
}
