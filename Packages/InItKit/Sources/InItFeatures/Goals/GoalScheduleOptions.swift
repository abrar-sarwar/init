import InItCore
import InItDesignSystem
import SwiftUI

/// When a goal applies: which days, from when until when, reminders, and its time zone.
///
/// Lives under "More options", so the short form stays short. Every part is optional: a goal left
/// alone here is on every day, ongoing, with no reminders, in the time zone it was made in.
@MainActor
struct GoalScheduleOptions: View {
    @Bindable var viewModel: GoalEditorViewModel
    @State private var newReminder = Calendar.autoupdatingCurrent.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
    @Environment(\.colors) private var colors

    /// Weekdays in the order this calendar's week runs, with their short names.
    private var orderedWeekdays: [(number: Int, name: String)] {
        let calendar = Calendar.autoupdatingCurrent
        let symbols = calendar.veryShortWeekdaySymbols
        let names = calendar.weekdaySymbols
        return (0 ..< 7).map { offset in
            let number = (calendar.firstWeekday - 1 + offset) % 7 + 1
            return (number, "\(symbols[number - 1])|\(names[number - 1])")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if viewModel.cadence == .daily {
                days
            }
            dates
            reminders
            timeZone
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goal.schedule")
    }

    // MARK: Days

    private var days: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            FlowLayout(spacing: Spacing.xs) {
                ForEach(GoalEditorViewModel.DayPattern.allCases) { pattern in
                    SelectableChip(pattern.title, isSelected: viewModel.dayPattern == pattern) { viewModel.dayPattern = pattern }
                        .accessibilityIdentifier("goal.schedule.pattern.\(pattern.rawValue)")
                }
            }
            switch viewModel.dayPattern {
            case .everyDay:
                EmptyView()
            case .chosenDays:
                HStack(spacing: Spacing.xs) {
                    ForEach(orderedWeekdays, id: \.number) { weekday in
                        let parts = weekday.name.split(separator: "|")
                        let isOn = viewModel.weekdays.contains(weekday.number)
                        Button { viewModel.toggleWeekday(weekday.number) } label: {
                            Text(String(parts[0]))
                                .font(Typography.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: Size.minimumTouchTarget)
                                .foregroundStyle(isOn ? colors.textOnSelected : colors.textPrimary)
                                .background(isOn ? colors.selected : colors.surface, in: Circle())
                                .overlay(Circle().strokeBorder(isOn ? Color.clear : colors.border, lineWidth: Size.hairline))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(parts[1]))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("goal.schedule.weekday.\(weekday.number)")
                    }
                }
                Text("The other days are rest days: nothing is expected on them and nothing is missed.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            case .everyFewDays:
                Stepper(value: $viewModel.dayInterval, in: 2 ... GoalSchedule.maximumDayInterval) {
                    Text("Every \(viewModel.dayInterval) days").font(Typography.body)
                }
                .accessibilityIdentifier("goal.schedule.interval")
            }
        }
    }

    // MARK: Dates

    private var dates: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            DatePicker(
                "Starts",
                selection: Binding(get: { viewModel.startDate ?? Date() }, set: { viewModel.startDate = $0 }),
                displayedComponents: .date
            )
            .font(Typography.body)
            .accessibilityIdentifier("goal.schedule.start")
            // A one-time goal ends at its deadline, which has its own row above.
            if viewModel.cadence != .total {
                if viewModel.endDate != nil {
                    DatePicker(
                        "Ends",
                        selection: Binding(get: { viewModel.endDate ?? Date() }, set: { viewModel.endDate = $0 }),
                        in: (viewModel.startDate ?? Date())...,
                        displayedComponents: .date
                    )
                    .font(Typography.body)
                    .accessibilityIdentifier("goal.schedule.end")
                    Button("No end date") { viewModel.endDate = nil }
                        .buttonStyle(.inItTertiary)
                        .accessibilityIdentifier("goal.schedule.end.clear")
                } else {
                    HStack {
                        Text("Ends").font(Typography.body).foregroundStyle(colors.textPrimary)
                        Spacer(minLength: Spacing.sm)
                        Text("Ongoing").font(Typography.body).foregroundStyle(colors.textSecondary)
                        Button("Set") {
                            viewModel.endDate = Calendar.autoupdatingCurrent.date(
                                byAdding: .day,
                                value: 30,
                                to: viewModel.startDate ?? Date()
                            )
                        }
                        .buttonStyle(.inItTertiary)
                        .accessibilityLabel("Set an end date")
                        .accessibilityIdentifier("goal.schedule.end.set")
                    }
                }
            }
        }
    }

    // MARK: Reminders

    private var reminders: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Reminders").font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textSecondary)
            if !viewModel.reminders.isEmpty {
                FlowLayout(spacing: Spacing.xs) {
                    ForEach(viewModel.reminders) { time in
                        Button { viewModel.removeReminder(time) } label: {
                            Chip(Self.label(time), systemImage: "xmark", tone: .accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove the \(Self.label(time)) reminder")
                        .accessibilityIdentifier("goal.schedule.reminder.\(time.id)")
                    }
                }
            }
            if viewModel.canAddReminder {
                HStack(spacing: Spacing.sm) {
                    DatePicker("Time", selection: $newReminder, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .accessibilityIdentifier("goal.schedule.reminder.time")
                    Button("Add reminder") {
                        let parts = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: newReminder)
                        Task { await viewModel.addReminder(hour: parts.hour ?? 18, minute: parts.minute ?? 0) }
                    }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("goal.schedule.reminder.add")
                    Spacer(minLength: 0)
                }
            }
            if let note = viewModel.reminderNote {
                Text(note).font(Typography.caption).foregroundStyle(colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("goal.schedule.reminder.note")
            }
        }
    }

    static func label(_ time: ReminderTime) -> String {
        let date = Calendar.autoupdatingCurrent.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Time zone

    private var timeZone: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text("Days are counted in").font(Typography.body).foregroundStyle(colors.textPrimary)
                Spacer(minLength: Spacing.sm)
                Text(viewModel.timeZoneName).font(Typography.body).foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("goal.schedule.zone")
            }
            if let device = viewModel.deviceTimeZoneIfDifferent {
                Button("Use \(GoalEditorViewModel.name(of: device)) instead") { viewModel.useDeviceTimeZone() }
                    .buttonStyle(.inItTertiary)
                    .accessibilityIdentifier("goal.schedule.zone.device")
                Text("A day already completed stays completed: changing the zone never opens it a second time.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
        }
    }
}
