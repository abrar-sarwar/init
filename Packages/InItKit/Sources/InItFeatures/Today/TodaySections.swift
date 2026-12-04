import InItCore
import InItDesignSystem
import SwiftUI

// The small pieces Today is built from. Compact by design: a number, what it counts, and at most
// one line of context.

/// One of the three figures under Milo: a value, a caption, optionally a ring or a symbol.
struct TodayStat: View {
    let value: String
    let label: String
    var progress: Double?
    var systemImage: String?
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            if let progress {
                ProgressRing(progress: progress, size: Size.iconBadge - Spacing.sm, lineWidth: Spacing.xs + Spacing.xxs)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    if let systemImage {
                        Image(systemName: systemImage).font(Typography.footnote).foregroundStyle(colors.warning)
                    }
                    Text(value).font(Typography.title3).monospacedDigit().foregroundStyle(colors.textPrimary)
                }
                Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }
}

/// The full-width Check in button on Today, saying how many commitments are still waiting.
struct CheckInBarLabel: View {
    let detail: String
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "checkmark.circle.fill").font(Typography.title3)
            Text("Check in").font(Typography.headline)
            Spacer(minLength: Spacing.xs)
            Text(detail).font(Typography.subheadline)
        }
        .foregroundStyle(colors.textOnAccent)
        .padding(.horizontal, Spacing.md)
        .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget + Spacing.md)
        .background(colors.accentStrong, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

/// An outcome on Today: its name and how its commitments are going. It opens the goal; there is nothing to check in.
struct ObjectiveRow: View {
    let progress: TodayViewModel.ObjectiveProgress
    @Environment(\.colors) private var colors

    private var fraction: Double {
        progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
    }

    private var detail: String {
        progress.total == 0 ? "Nothing asked of it today" : "\(progress.done) of \(progress.total) commitments done today"
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            IconBadge(systemImage: progress.goal.category.symbolName, tint: progress.goal.category.badgeTint, size: Size.miloRow)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(progress.goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                ProgressView(value: fraction).tint(colors.accentStrong)
                Text(detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Image(systemName: "chevron.right").font(Typography.footnoteStrong).foregroundStyle(colors.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(progress.goal.title), \(detail)")
        .accessibilityHint("Opens the goal")
    }
}

/// One dashboard module. A real value is set large; anything else is said in words, never as a zero.
struct ModuleTile: View {
    let state: DashboardModuleState
    @Environment(\.colors) private var colors

    private var hasValue: Bool {
        state.status == .value
    }

    private var statusSymbol: String? {
        switch state.status {
        case .value, .noData: nil
        case .needsConnection: "link"
        case .needsSetup: "plus.circle"
        case .unavailable: "exclamationmark.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: state.symbolName).font(Typography.footnote).foregroundStyle(colors.accentStrong)
                Text(state.title).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                if let statusSymbol {
                    Image(systemName: statusSymbol).font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(state.headline)
                    .font(hasValue ? Typography.title3 : Typography.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(hasValue ? colors.textPrimary : colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !state.unit.isEmpty {
                    Text(state.unit).font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1)
                }
            }
            if let progress = state.progress {
                ProgressBar(progress: progress, height: Spacing.xs)
            }
            Text(state.detail)
                .font(Typography.caption)
                .foregroundStyle(colors.textTertiary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget * 2 + Spacing.md, alignment: .topLeading)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.title): \(state.headline) \(state.unit). \(state.detail)")
    }
}

/// The person's part in one shared circle goal, beside how the circle is doing. Fractions only.
struct ContributionCard: View {
    let contribution: CollectiveService.Contribution
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                CircleAvatar(contribution.circle, size: .tiny)
                Text(contribution.circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                Chip(contribution.stage.title, systemImage: "leaf", tone: .accent)
            }
            Text(contribution.sharedGoal.title).font(Typography.subheadline).foregroundStyle(colors.textSecondary).lineLimit(1)
            bar("You", contribution.mine, detail: contribution.commitments.map(\.title).joined(separator: ", "))
            if let circle = contribution.circleFraction {
                bar("Circle", circle, detail: "\(contribution.participantCount) taking part")
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .contentShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func bar(_ label: String, _ fraction: Double, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(label).font(Typography.caption).foregroundStyle(colors.textPrimary)
                Text(detail).font(Typography.caption).foregroundStyle(colors.textTertiary).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(Int((fraction * 100).rounded()))%").font(Typography.numeralSmall).foregroundStyle(colors.textPrimary)
            }
            ProgressBar(progress: fraction, height: Spacing.xs)
        }
    }
}

/// One line of the activity log, as Today shows it.
struct LogLine: View {
    let item: ActivityLogItem
    let calendar: Calendar
    let now: Date
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Image(systemName: item.kind.symbolName)
                .font(Typography.footnote)
                .foregroundStyle(colors.accentStrong)
                .frame(width: Size.iconBadge - Spacing.md, height: Size.iconBadge - Spacing.md)
                .background(colors.backgroundSoft, in: Circle())
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textPrimary).lineLimit(1)
                Text("\(item.provenance) · \(Self.when(item.timestamp, calendar: calendar, now: now))")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary).lineLimit(1)
            }
            Spacer(minLength: Spacing.xs)
            if let value = Self.value(item.measure) {
                Text(value).font(Typography.numeralSmall).foregroundStyle(colors.textPrimary).lineLimit(1)
            }
        }
        .padding(.vertical, Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    static func value(_ measure: ActivityLogItem.Measure) -> String? {
        switch measure {
        case let .count(value, unit):
            let number = value.formatted(.number.precision(.fractionLength(0 ... 1)))
            return unit.isEmpty ? number : "\(number) \(unit)"
        case let .seconds(seconds): return DashboardService.duration(seconds)
        case let .kilocalories(value): return "\(value.formatted(.number.precision(.fractionLength(0)))) kcal"
        case .none: return nil
        }
    }

    /// "9:41 AM" today, "Yesterday", otherwise the day and month.
    static func when(_ date: Date, calendar: Calendar, now: Date) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return "Yesterday"
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
