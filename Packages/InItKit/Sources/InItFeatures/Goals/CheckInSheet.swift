import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct CheckInSheet: View {
    @State private var viewModel: CheckInViewModel
    private let onSaved: (ProgressEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: CheckInViewModel, onSaved: @escaping (ProgressEntry) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    HStack(spacing: Spacing.md) {
                        IconBadge(systemImage: viewModel.goal.category.symbolName, tint: viewModel.goal.category.badgeTint)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(viewModel.goal.title).font(Typography.title3).foregroundStyle(colors.textPrimary)
                            Text(ProgressFormatter.target(viewModel.goal)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        MiloAvatarView(state: .encouraging, size: Size.miloRow + Spacing.lg, animated: false)
                            .accessibilityHidden(true)
                    }
                    if let reason = viewModel.lockedReason {
                        // Already answered for that day: said plainly, with when the next one opens.
                        NoticeBanner(reason, kind: .success)
                            .accessibilityIdentifier("checkin.locked")
                    } else {
                        valueEditor
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("When").font(Typography.headline)
                        DatePicker("When", selection: $viewModel.recordedAt, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("Note (optional)").font(Typography.headline)
                        InItTextField("How did it go?", text: $viewModel.note, systemImage: "text.bubble")
                    }
                    HStack(spacing: Spacing.sm) {
                        EvidenceBadge(.selfReported)
                        Text("Self-reported check-ins count fully. Evidence labels are about data, never trust.")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            // Pinned, so the number pad (which has no Done key) never covers it.
            .safeAreaInset(edge: .bottom) { saveBar }
            .navigationTitle("Check in")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await viewModel.refreshStatus() }
        .deferAchievementCelebrations(.editing)
        .onChange(of: viewModel.recordedAt) { _, _ in Task { await viewModel.refreshStatus() } }
    }

    private var saveBar: some View {
        VStack(spacing: Spacing.sm) {
            if let message = viewModel.errorMessage {
                NoticeBanner(message, kind: .error)
            }
            Button {
                Task {
                    if let entry = await viewModel.save() {
                        onSaved(entry)
                        NotificationEventBridge.shared.confirm(MicroFeedback("Logged.", symbolName: "checkmark"))
                        dismiss()
                    }
                }
            } label: {
                HStack {
                    if viewModel.isSaving {
                        ProgressView().tint(colors.textOnAccent)
                    }
                    Text("Log it")
                }
            }
            .buttonStyle(.inIt(.primary, fullWidth: true))
            .disabled(viewModel.isSaving || viewModel.lockedReason != nil)
            .accessibilityIdentifier("checkin.save")
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.sm)
        .background(colors.background)
    }

    private var valueEditor: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("How much?").font(Typography.headline)
            switch viewModel.goal.target.metric {
            case .count where viewModel.isSingleTap:
                // A goal that counts days: the day counts once, so there's no amount to choose.
                Text("Counts this day toward \(CommitmentFormatter.periodWord(viewModel.goalPeriod))'s goal.")
                    .font(Typography.body).foregroundStyle(colors.textSecondary)
                    .accessibilityIdentifier("checkin.oncePerDay")
            case .count:
                Stepper(value: $viewModel.count, in: 1 ... 99) {
                    Text("\(viewModel.count) \(viewModel.unitLabel)").font(Typography.numeral)
                }
                .accessibilityIdentifier("checkin.count")
            case .duration:
                DurationPresetChips(minutes: $viewModel.minutes)
                Stepper(value: $viewModel.minutes, in: 1 ... 600, step: 5) {
                    Text("\(viewModel.minutes) minutes").font(Typography.numeral)
                }
            case .quantity:
                InItTextField(viewModel.unitLabel.capitalized, text: $viewModel.quantityText, systemImage: "number").numberPad()
                    .accessibilityIdentifier("checkin.quantity")
            case .completion:
                Toggle(isOn: $viewModel.completed) { Text("Done for this period").font(Typography.bodyEmphasis) }.tint(colors.accentStrong)
            }
        }
    }
}

/// The check-in sheet's quick durations. Seven chips are wider than any phone, so they wrap instead
/// of widening the whole sheet past both edges of the screen.
struct DurationPresetChips: View {
    static let presets = [5, 10, 15, 20, 30, 45, 60]
    @Binding var minutes: Int

    var body: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(Self.presets, id: \.self) { preset in
                SelectableChip("\(preset)m", isSelected: minutes == preset) { minutes = preset }
            }
        }
    }
}
