import InItCore
import InItDesignSystem
import SwiftUI

/// One action Milo offers, drawn natively with InIt's own numbers (never the model's words).
/// State-changing actions show exactly what will change and wait for the person's tap; read-only ones just show.
@MainActor
struct MiloActionCard: View {
    let action: MiloAction
    let state: MiloActionState
    let relatedFriends: Int?
    let confirm: () -> Void
    let dismiss: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Card(style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    IconBadge(systemImage: symbol, tint: tint, size: 30)
                    Text(eyebrow).eyebrowStyle().foregroundStyle(colors.textTertiary)
                }
                content
                footer
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("milo.action.\(action.kind.rawValue)")
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch action {
        case let .adjustGoal(_, title, from, to, reason):
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            HStack(spacing: Spacing.sm) {
                figure(MiloNumbers.target(from), caption: "Now", emphasised: false)
                Image(systemName: "arrow.right").font(Typography.headline).foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
                figure(MiloNumbers.target(to), caption: "Suggested", emphasised: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Target \(MiloNumbers.target(from)) now. Suggested \(MiloNumbers.target(to)).")
            Text(reason).font(Typography.caption).foregroundStyle(colors.textSecondary)
        case let .weeklySummary(summary):
            if summary.lines.isEmpty {
                Text("No commitments to sum up yet.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
            VStack(spacing: Spacing.xs) {
                ForEach(summary.lines) { line in
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: line.isMet ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(line.isMet ? colors.accent : colors.textTertiary)
                            .accessibilityHidden(true)
                        Text(line.title).font(Typography.subheadline).foregroundStyle(colors.textPrimary).lineLimit(1)
                        Spacer(minLength: Spacing.sm)
                        Text(line.figure).font(Typography.subheadline.monospacedDigit()).foregroundStyle(colors.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(line.title): \(line.figure)\(line.isMet ? ", on track" : "")")
                }
            }
            Text(
                "\(summary.entries) \(summary.entries == 1 ? "check-in" : "check-ins") on \(summary.activeDays) \(summary.activeDays == 1 ? "day" : "days") in the last seven"
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        case let .addReminder(_, title, time):
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            FlowLayout(spacing: Spacing.xs) {
                Chip(MiloViewModel.clock(time), systemImage: "bell")
                Chip("On this goal's days", systemImage: "calendar")
            }
            Text("A notification on this phone. Change or remove it on the goal any time.")
                .font(Typography.caption).foregroundStyle(colors.textSecondary)
        case let .startFocus(minutes, _, goalTitle):
            Text("\(minutes) minutes of focus").font(Typography.headline).foregroundStyle(colors.textPrimary)
            if let goalTitle {
                Chip(goalTitle, systemImage: "target")
            }
            Text("Opens the focus timer. It starts when you tap Start.").font(Typography.caption).foregroundStyle(colors.textSecondary)
        case let .sharedGoal(_, title):
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            if let relatedFriends, relatedFriends > 0 {
                Text("\(relatedFriends) \(relatedFriends == 1 ? "person" : "people") you know chose to share something similar.")
                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Text("Start a shared commitment with a circle. You choose who's invited.")
                .font(Typography.caption).foregroundStyle(colors.textSecondary)
        case .showAchievements:
            Text("Everything you've earned so far.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        case .createGoal:
            Text("Tell me what you want to work on and I'll draft a goal you can edit.")
                .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
        }
    }

    private func figure(_ value: String, caption: String, emphasised: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(caption).font(Typography.caption).foregroundStyle(colors.textTertiary)
            Text(value).font(emphasised ? Typography.headline : Typography.subheadline)
                .foregroundStyle(emphasised ? colors.textPrimary : colors.textSecondary)
                .strikethrough(!emphasised && state.isDone, color: colors.textTertiary)
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        switch state {
        case .offered:
            if let primary {
                HStack(spacing: Spacing.sm) {
                    Button(primary, action: confirm)
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("milo.action.confirm")
                    Button("Not now", action: dismiss)
                        .buttonStyle(.inItSecondary)
                        .accessibilityIdentifier("milo.action.dismiss")
                }
            }
        case .working:
            ProgressView().frame(maxWidth: .infinity)
        case let .done(note):
            Chip(note, systemImage: "checkmark", tone: .success)
        case .dismissed:
            Chip("Left as it is", systemImage: "xmark", tone: .neutral)
        case let .failed(note):
            Text(note).font(Typography.caption).foregroundStyle(colors.textSecondary)
                .accessibilityIdentifier("milo.action.failed")
        }
    }

    private var primary: String? {
        switch action {
        case let .adjustGoal(_, _, _, to, _): "Change to \(MiloNumbers.amount(to.value, metric: to.metric))"
        case .addReminder: "Set reminder"
        case .startFocus: "Open focus"
        case .sharedGoal: "Choose a circle"
        case .showAchievements: "Open"
        case .createGoal: "Set up a goal"
        case .weeklySummary: nil
        }
    }

    private var eyebrow: String {
        switch action {
        case .adjustGoal: "Suggested change"
        case .weeklySummary: "Your week, from what you logged"
        case .addReminder: "Reminder"
        case .startFocus: "Focus"
        case .sharedGoal: "Do it together"
        case .showAchievements: "Achievements"
        case .createGoal: "New goal"
        }
    }

    private var symbol: String {
        switch action {
        case .adjustGoal: "slider.horizontal.3"
        case .weeklySummary: "calendar"
        case .addReminder: "bell.fill"
        case .startFocus: "timer"
        case .sharedGoal: "person.2.fill"
        case .showAchievements: "rosette"
        case .createGoal: "plus"
        }
    }

    private var tint: BadgeTint {
        switch action {
        case .adjustGoal, .createGoal: .green
        case .weeklySummary: .sky
        case .addReminder: .butter
        case .startFocus: .lavender
        case .sharedGoal: .mint
        case .showAchievements: .coral
        }
    }
}

private extension MiloActionState {
    var isDone: Bool {
        if case .done = self {
            return true
        }
        return false
    }
}

/// Three dots that breathe while Milo thinks. Still when Reduce Motion is on.
struct ThinkingDots: View {
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate * 3) % 3
            HStack(spacing: Spacing.xxs) {
                ForEach(0 ..< 3, id: \.self) { index in
                    Circle()
                        .fill(colors.textTertiary)
                        .frame(width: Spacing.xs, height: Spacing.xs)
                        .opacity(reduceMotion || index == phase ? 1 : 0.35)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
