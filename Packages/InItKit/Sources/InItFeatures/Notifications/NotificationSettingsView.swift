import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class NotificationSettingsViewModel {
    public var preferences = NotificationPreferences()
    public private(set) var permission: ReminderAuthorization = .unavailable
    public private(set) var isLoaded = false
    @ObservationIgnored private let dependencies: AppDependencies
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func load() async {
        preferences = await dependencies.notificationBook.book(for: dependencies.currentUserID).preferences
        permission = await dependencies.systemNotifications?.authorization() ?? .unavailable
        isLoaded = true
    }

    /// Asked only because the person pressed "Turn on".
    public func requestPermission() async {
        guard let system = dependencies.systemNotifications else { return }
        permission = await system.requestAuthorization()
        if permission == .authorized {
            await NotificationSync(dependencies: dependencies).registerDevice()
        }
    }

    /// Saves on this device at once, then (shortly after the last change) on the server, and re-plans reminders.
    public func changed() {
        guard isLoaded else { return }
        let snapshot = preferences
        let dependencies = dependencies
        saveTask?.cancel()
        saveTask = Task {
            await dependencies.notificationBook.update(for: dependencies.currentUserID) { $0.preferences = snapshot }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await NotificationSync(dependencies: dependencies).savePreferences(snapshot)
            let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
            await GoalReminderService(dependencies: dependencies).refresh(goals, entries: [:])
        }
    }

    public func wait() async {
        await saveTask?.value
    }
}

/// Notification settings on one screen: what reaches you, how often, when it's quiet, and what's private.
@MainActor
public struct NotificationSettingsView: View {
    @State private var viewModel: NotificationSettingsViewModel
    @Environment(\.colors) private var colors
    @Environment(\.openURL) private var openURL

    public init(dependencies: AppDependencies) {
        _viewModel = State(initialValue: NotificationSettingsViewModel(dependencies: dependencies))
    }

    public var body: some View {
        @Bindable var model = viewModel
        Form {
            permissionSection
            Section {
                toggle("Friends", "Requests, messages, people you know joining", "person.2", $model.preferences.social)
                toggle("Circles", "Check-ins, milestones, invitations", "person.3", $model.preferences.circles)
                toggle("Goal reminders", "Only at the times you chose", "bell", $model.preferences.goalReminders)
                toggle("Milo", "When Milo has something for you", "leaf", $model.preferences.milo)
                toggle("Achievements", "Wins, streaks and unlocks", "flag", $model.preferences.achievements)
            } header: { Text("What reaches you") }
            Section {
                Picker("Reminders", selection: $model.preferences.reminderFrequency) {
                    ForEach(ReminderFrequency.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("notifications.settings.frequency")
                Toggle(isOn: quietBinding) { label("Quiet hours", nil, "moon") }
                    .accessibilityIdentifier("notifications.settings.quiet")
                if viewModel.preferences.quietHours.isEnabled {
                    HStack {
                        DatePicker("From", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute)
                        DatePicker("to", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute)
                    }
                    .font(Typography.footnote)
                }
                toggle("Daily summary", nil, "sun.max", $model.preferences.dailySummary)
                toggle("Weekly summary", nil, "calendar", $model.preferences.weeklySummary)
            } header: { Text("How often") } footer: {
                Text("Things that can wait are held until quiet hours end. Requests and reminders you set still arrive.")
            }
            Section {
                toggle("Show previews", "Message text and private goals on the lock screen", "eye", $model.preferences.sensitivePreviews)
                toggle(
                    "Comparisons",
                    "Lines like \u{201C}someone's catching up to you\u{201D}",
                    "chart.bar",
                    $model.preferences.competitive
                )
                toggle(
                    "Smart timing",
                    "InIt AI times and bundles nudges using only counts and hours. Never health data.",
                    "sparkles",
                    $model.preferences.recommendations
                )
            } header: { Text("Privacy and personalisation") }
        }
        .font(Typography.subheadline)
        .tint(colors.selected)
        .scrollContentBackground(.hidden)
        .background(colors.background)
        .navigationTitle("Notifications")
        .inlineTitle()
        .task { await viewModel.load() }
        .onChange(of: viewModel.preferences) { _, _ in viewModel.changed() }
        .accessibilityIdentifier("screen.notificationSettings")
    }

    @ViewBuilder
    private var permissionSection: some View {
        switch viewModel.permission {
        case .notDetermined:
            Section {
                Button { Task { await viewModel.requestPermission() } } label: {
                    label("Turn on notifications", "Only the ones you keep switched on below", "bell.badge")
                }
                .accessibilityIdentifier("notifications.settings.enable")
            }
        case .denied:
            Section {
                Button {
                    #if os(iOS)
                        if let url = URL(string: "app-settings:") {
                            openURL(url)
                        }
                    #endif
                } label: {
                    label("Notifications are off for InIt", "Turn them on in Settings to get these on your lock screen", "bell.slash")
                }
            }
        case .authorized, .unavailable:
            EmptyView()
        }
    }

    private var quietBinding: Binding<Bool> {
        Binding {
            viewModel.preferences.quietHours.isEnabled
        } set: { on in
            viewModel.preferences.quietHours = on ? QuietHours() : .off
        }
    }

    /// A minute of the day shown as a time today.
    private func minuteBinding(_ keyPath: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding {
            let minute = viewModel.preferences.quietHours[keyPath: keyPath]
            return calendar.date(byAdding: .minute, value: minute, to: calendar.startOfDay(for: Date())) ?? Date()
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            var quiet = viewModel.preferences.quietHours
            quiet[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            // Equal start and end would mean "off"; nudge the end by a minute instead.
            if quiet.startMinute == quiet.endMinute {
                quiet.endMinute = (quiet.endMinute + 1) % 1440
            }
            viewModel.preferences.quietHours = QuietHours(startMinute: quiet.startMinute, endMinute: quiet.endMinute)
        }
    }

    private func toggle(_ title: String, _ detail: String?, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { label(title, detail, symbol) }
            .accessibilityIdentifier("notifications.settings.\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    private func label(_ title: String, _ detail: String?, _ symbol: String) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: symbol)
                .font(Typography.footnoteStrong)
                .foregroundStyle(colors.selected)
                .frame(width: Spacing.xl)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Typography.subheadline.weight(.semibold)).foregroundStyle(colors.textPrimary)
                if let detail {
                    Text(detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
        }
    }
}
