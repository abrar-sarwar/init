import InItCore
import InItDesignSystem
import SwiftUI

extension CommitmentFormatter {
    /// "25 min", "3 runs", "12 pages": an amount in the goal's own unit. Empty for a yes/no goal.
    static func amount(_ value: Double, of goal: Goal) -> String {
        switch goal.target.metric {
        case .completion: ""
        case .duration: "\(Int((value / 60).rounded())) min"
        case let .count(unit), let .quantity(unit): "\(value.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
        }
    }

    /// The chip colour for a day. A day with nothing logged is neutral, never a warning.
    static func tone(_ state: CommitmentDay.State) -> Chip.Tone {
        switch state {
        case .completed: .success
        case .partial, .open: .accent
        case .upcoming: .info
        case .rest, .missed, .quiet, .outside: .neutral
        }
    }
}

/// One goal on a day other than today: what the day held, and a way to log it if it can still be.
struct DayCommitmentRow: View {
    let commitment: TodayViewModel.DayCommitment
    let onLog: () -> Void
    @Environment(\.colors) private var colors

    private var amountLine: String? {
        let goal = commitment.goal
        guard goal.target.metric != .completion else { return nil }
        let logged = CommitmentFormatter.amount(commitment.day.amount, of: goal)
        // A day's target only means something for a goal that resets every day.
        guard goal.target.cadence == .daily else { return commitment.day.amount > 0 ? logged : nil }
        return "\(logged) of \(CommitmentFormatter.amount(goal.target.value, of: goal))"
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            IconBadge(
                systemImage: commitment.goal.category.symbolName,
                tint: commitment.goal.category.badgeTint,
                size: Size.miloRow,
                isSelected: commitment.day.state == .completed
            )
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(commitment.goal.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    .multilineTextAlignment(.leading)
                FlowLayout(spacing: Spacing.sm) {
                    Chip(CommitmentFormatter.dayState(commitment.day.state), tone: CommitmentFormatter.tone(commitment.day.state))
                    if let amountLine {
                        Text(amountLine).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if commitment.canLog {
                Button("Log", action: onLog)
                    .buttonStyle(.inItTertiary)
                    .accessibilityLabel("Log \(commitment.goal.title) for this day")
                    .accessibilityIdentifier("today.day.log")
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .accessibilityElement(children: .contain)
    }
}

/// A goal's calendar: where the current commitment stands, and a month of days showing which were
/// completed, partly done, rest days, scheduled with nothing logged, or still to come.
///
/// Days with nothing logged are drawn plainly. Nothing here is coloured as a failure, and a rest
/// day is its own state rather than an empty one.
@MainActor
struct GoalCalendarCard: View {
    let goal: Goal
    let entries: [ProgressEntry]
    let now: Date
    let commitments: CommitmentCalendar
    /// Called with midday of a past day the person wants to log (a correction to the history).
    var onLog: ((Date) -> Void)?
    @State private var monthOffset = 0
    @Environment(\.colors) private var colors

    private var calendar: Calendar {
        commitments.ownCalendar(for: goal)
    }

    private var status: CommitmentStatus {
        commitments.status(for: goal, entries: entries, asOf: now)
    }

    private var month: DateInterval {
        let anchor = calendar.date(byAdding: .month, value: monthOffset, to: now) ?? now
        return calendar.dateInterval(of: .month, for: anchor) ?? DateInterval(
            start: calendar.startOfDay(for: anchor),
            duration: 30 * 86_400
        )
    }

    private var monthTitle: String {
        var style = Date.FormatStyle(date: .complete, time: .omitted)
        style.timeZone = calendar.timeZone
        return month.start.formatted(style.weekday(.omitted).day(.omitted).month(.wide).year())
    }

    /// Weekday initials in the order this calendar's week runs.
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        return (0 ..< 7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }

    private var days: [CommitmentDay] {
        commitments.days(for: goal, entries: entries, in: month, asOf: now)
    }

    /// Empty cells before the 1st so each date sits under its weekday.
    private var leadingBlanks: Int {
        (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: 7)

    var body: some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                current
                Rectangle().fill(colors.border).frame(height: Size.hairline).accessibilityHidden(true)
                monthHeader
                grid
                legend
                if goal.target.cadence != .daily {
                    periods
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.calendar")
    }

    // MARK: Where it stands now

    private var current: some View {
        let status = status
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(CommitmentFormatter.periodTitle(status.period, timeZone: calendar.timeZone).uppercased())
                .eyebrowStyle().foregroundStyle(colors.textTertiary)
                .accessibilityIdentifier("goal.calendar.period")
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(CommitmentFormatter.headline(status) ?? openLine(status))
                    .font(Typography.headline)
                    .foregroundStyle(status.isComplete ? colors.success : colors.textPrimary)
                    .accessibilityIdentifier("goal.calendar.status")
                Spacer(minLength: 0)
                if let next = CommitmentFormatter.next(status, now: now, calendar: calendar) {
                    Text(next).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        .accessibilityIdentifier("goal.calendar.next")
                }
            }
            if !status.isBinary {
                ProgressBar(progress: status.fraction)
                Text(amounts(status)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("goal.calendar.amounts")
            }
            Text(CommitmentFormatter.schedule(goal, calendar: calendar)).font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private func openLine(_ status: CommitmentStatus) -> String {
        status.isBinary ? "Not done yet \(CommitmentFormatter.periodWord(status.period))" : "In progress \(CommitmentFormatter.periodWord(status.period))"
    }

    /// "Target 20 pages · 8 pages done · 12 pages to go"
    private func amounts(_ status: CommitmentStatus) -> String {
        var parts = [
            "Target \(CommitmentFormatter.amount(status.target, of: goal))",
            "\(CommitmentFormatter.amount(status.accumulated, of: goal)) done"
        ]
        if status.remaining > 0 {
            parts.append("\(CommitmentFormatter.amount(status.remaining, of: goal)) to go")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: The month

    private var monthHeader: some View {
        HStack(spacing: Spacing.sm) {
            Text(monthTitle).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("goal.calendar.month")
            Spacer(minLength: 0)
            Button { monthOffset -= 1 } label: { Image(systemName: "chevron.left") }
                .buttonStyle(RoundIconButtonStyle(.soft, diameter: Size.minimumTouchTarget - Spacing.sm))
                .accessibilityLabel("Previous month")
                .accessibilityIdentifier("goal.calendar.previous")
            Button { monthOffset += 1 } label: { Image(systemName: "chevron.right") }
                .buttonStyle(RoundIconButtonStyle(.soft, diameter: Size.minimumTouchTarget - Spacing.sm))
                .accessibilityLabel("Next month")
                .accessibilityIdentifier("goal.calendar.next.month")
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: Spacing.xs) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol).font(Typography.label).foregroundStyle(colors.textTertiary).accessibilityHidden(true)
            }
            ForEach(0 ..< leadingBlanks, id: \.self) { _ in
                Color.clear.frame(height: Size.minimumTouchTarget - Spacing.sm).accessibilityHidden(true)
            }
            ForEach(days) { day in
                dayCell(day)
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ day: CommitmentDay) -> some View {
        let label = dayLabel(day)
        let face = DayFace(day: day, number: calendar.component(.day, from: day.date))
        // An earlier day that can still take an entry is a button; the rest are just the calendar.
        if let onLog, canLog(day) {
            Button { onLog(day.date.addingTimeInterval(12 * 3600)) } label: { face }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityHint("Logs progress for this day")
                .accessibilityIdentifier("goal.calendar.day.\(day.key)")
        } else {
            face
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier("goal.calendar.day.\(day.key)")
        }
    }

    private func canLog(_ day: CommitmentDay) -> Bool {
        guard day.date <= now else { return false }
        switch day.state {
        case .missed, .partial, .open: return true
        case .completed: return goal.target.metric != .completion
        case .quiet: return goal.target.cadence != .daily
        case .rest, .upcoming, .outside: return false
        }
    }

    private func dayLabel(_ day: CommitmentDay) -> String {
        var style = Date.FormatStyle(date: .complete, time: .omitted)
        style.timeZone = calendar.timeZone
        var parts = [day.date.formatted(style.weekday(.wide).month(.wide).day().year(.omitted)), CommitmentFormatter.dayState(day.state)]
        if day.isToday {
            parts.append("today")
        }
        let amount = CommitmentFormatter.amount(day.amount, of: goal)
        if day.amount > 0, !amount.isEmpty {
            parts.append(amount)
        }
        return parts.joined(separator: ", ")
    }

    private var legend: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(legendStates, id: \.self) { state in
                HStack(spacing: Spacing.xs) {
                    DayFace(day: CommitmentDay(date: now, key: "legend", state: state, amount: 0, isToday: false), number: nil)
                        .frame(width: Spacing.lg, height: Spacing.lg)
                    Text(CommitmentFormatter.dayState(state)).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var legendStates: [CommitmentDay.State] {
        var states: [CommitmentDay.State] = [.completed, .partial]
        if goal.target.cadence == .daily {
            if goal.schedule?.hasRestDays == true || goal.schedule?.dayInterval != nil {
                states.append(.rest)
            }
            states += [.missed, .upcoming]
        }
        return states
    }

    // MARK: Weeks and months

    /// For a weekly, monthly or one-time goal the commitment is the period, so each one is listed.
    private var periods: some View {
        let summaries = commitments.periods(for: goal, entries: entries, in: month, asOf: now)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(summaries) { summary in
                HStack(spacing: Spacing.sm) {
                    Text(CommitmentFormatter.periodTitle(summary.period, timeZone: calendar.timeZone))
                        .font(Typography.footnote).foregroundStyle(colors.textPrimary)
                    Spacer(minLength: 0)
                    if goal.target.metric != .completion {
                        Text(
                            "\(CommitmentFormatter.amount(summary.accumulated, of: goal)) of \(CommitmentFormatter.amount(summary.target, of: goal))"
                        )
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    Chip(Self.word(summary.state), tone: Self.tone(summary.state))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("goal.calendar.period.\(summary.period.key)")
            }
        }
    }

    static func word(_ state: CommitmentPeriodSummary.State) -> String {
        switch state {
        case .completed: "Completed"
        case .partial: "Some progress"
        case .missed: "Nothing logged"
        case .open: "Open"
        case .upcoming: "Coming up"
        }
    }

    static func tone(_ state: CommitmentPeriodSummary.State) -> Chip.Tone {
        switch state {
        case .completed: .success
        case .partial, .open: .accent
        case .upcoming: .info
        case .missed: .neutral
        }
    }
}

/// One day drawn as a small round face: filled when completed, lightly filled when partly done,
/// soft for a rest day, outlined when scheduled, and ringed when it is today.
private struct DayFace: View {
    let day: CommitmentDay
    /// The day of the month. `nil` draws the bare shape, for the legend.
    let number: Int?
    @Environment(\.colors) private var colors

    private var fill: Color {
        switch day.state {
        case .completed: colors.selected
        case .partial: colors.accentSoft
        case .rest: colors.backgroundSoft
        case .missed, .upcoming, .open, .quiet, .outside: .clear
        }
    }

    private var text: Color {
        switch day.state {
        case .completed: colors.textOnSelected
        case .partial: colors.accentStrong
        case .missed, .open: colors.textPrimary
        case .rest, .upcoming, .quiet: colors.textTertiary
        case .outside: colors.textDisabled
        }
    }

    private var outlined: Bool {
        switch day.state {
        case .missed, .upcoming, .open: true
        case .completed, .partial, .rest, .quiet, .outside: false
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(fill)
            if outlined {
                Circle().strokeBorder(
                    colors.border,
                    style: StrokeStyle(lineWidth: Size.hairline, dash: day.state == .upcoming ? [3, 3] : [])
                )
            }
            if day.isToday {
                Circle().strokeBorder(colors.accentStrong, lineWidth: Spacing.xxs)
            }
            if let number {
                Text("\(number)").font(Typography.numeralSmall).foregroundStyle(text)
            } else if day.state == .rest {
                Image(systemName: "moon.fill").font(Typography.label).foregroundStyle(colors.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: number == nil ? nil : Size.minimumTouchTarget - Spacing.sm)
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Circle())
    }
}
