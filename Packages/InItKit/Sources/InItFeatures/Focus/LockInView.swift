import InItCore
import InItDesignSystem
import SwiftUI

/// Lock In: start a focus session, join a friend's, and see what it added up to.
@MainActor
public struct LockInView: View {
    @State private var viewModel: LockInViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.reducedMotionEnabled) private var reduceMotion

    public init(viewModel: LockInViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let finished = viewModel.finished {
                        summary(finished)
                    } else if viewModel.current != nil {
                        room
                    } else {
                        startForm
                        joinable
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.md)
            }
            .background(colors.background)
            .navigationTitle("Lock in")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Closing keeps the session running; it is picked up again from Today.
                    Button(viewModel.current == nil ? "Close" : "Minimise") { dismiss() }
                        .accessibilityIdentifier("lockin.close")
                }
            }
            .refreshable { await viewModel.load() }
        }
        .task { await viewModel.load() }
        .accessibilityIdentifier("screen.lockIn")
    }

    // MARK: Start

    private var startForm: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            MiloSays("Pick a length and I'll keep time with you.", state: .focused, size: Size.miloRow + Spacing.md)
            InItTextField(
                "What are you focusing on? (optional, shared)",
                text: $viewModel.note,
                systemImage: "text.bubble",
                identifier: "lockin.note"
            )
            HStack(spacing: Spacing.xs) {
                ForEach(LockInViewModel.Length.allCases) { length in
                    SelectableChip("\(length.rawValue) min", isSelected: viewModel.length == length) { viewModel.length = length }
                        .accessibilityIdentifier("lockin.length.\(length.rawValue)")
                }
            }
            if !viewModel.goals.isEmpty {
                Picker("Counts toward", selection: $viewModel.goalID) {
                    Text("No goal").tag(GoalID?.none)
                    ForEach(viewModel.goals) { goal in
                        Text(goal.title).tag(GoalID?.some(goal.id))
                    }
                }
                .font(Typography.body)
                .accessibilityIdentifier("lockin.goal")
                Text("Your goal stays private. Only the note above is shared.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
            if viewModel.canShare {
                HStack(spacing: Spacing.xs) {
                    ForEach(LockInViewModel.Audience.allCases) { audience in
                        SelectableChip(audience.title, isSelected: viewModel.audience == audience) { viewModel.audience = audience }
                            .accessibilityIdentifier("lockin.audience.\(audience.rawValue)")
                    }
                }
            } else {
                Text("Sessions are solo on this build: friends can join once you're signed in to InIt's servers.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
            }
            Button { Task { await viewModel.start() } } label: { Label("Start focusing", systemImage: "play.fill") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .disabled(viewModel.isWorking)
                .accessibilityIdentifier("lockin.start")
        }
    }

    @ViewBuilder private var joinable: some View {
        if !viewModel.joinable.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Friends focusing now")
                ForEach(viewModel.joinable, id: \.room.id) { summary in
                    FocusRoomRow(summary: summary, now: Date()) {
                        Task { await viewModel.join(summary) }
                    }
                }
            }
        }
    }

    // MARK: The room

    private var room: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: Spacing.xs) {
                    Text(viewModel.current?.room.title ?? "").font(Typography.headline).foregroundStyle(colors.textSecondary)
                    Text(clock(viewModel.remaining(at: context.date)))
                        .font(Typography.display).monospacedDigit().foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("lockin.clock")
                    Text(viewModel.isPaused ? "You're paused. Everyone else keeps going." : "Shared clock")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .task(id: Int(context.date.timeIntervalSince1970) / 15) {
                    // Every fifteen seconds, and as the clock runs out, read the room again from the server.
                    await viewModel.refreshCurrent()
                }
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader(
                    "In the room",
                    subtitle: "\(viewModel.people.filter { $0.participation.state != .left }.count) focusing together"
                )
                ForEach(viewModel.people) { person in
                    personRow(person)
                }
            }
            HStack(spacing: Spacing.sm) {
                Button { Task { await viewModel.togglePause() } } label: {
                    Label(viewModel.isPaused ? "Resume" : "Pause", systemImage: viewModel.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("lockin.pause")
                Button { Task { await viewModel.leave() } } label: { Label("Leave", systemImage: "door.left.hand.open") }
                    .buttonStyle(.inIt(.destructive, fullWidth: true))
                    .accessibilityIdentifier("lockin.leave")
            }
            .disabled(viewModel.isWorking)
        }
    }

    private func personRow(_ person: LockInViewModel.Person) -> some View {
        HStack(spacing: Spacing.md) {
            MiloAvatarView(
                state: person.participation.state == .paused ? .relaxed : .focused,
                size: Size.miloRow,
                animated: false,
                seed: person.id.description.hashValue
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(person.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                if let note = person.note {
                    Text(note).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Chip(stateWord(person.participation.state), tone: person.participation.state == .focusing ? .accent : .neutral)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lockin.person")
    }

    private func stateWord(_ state: FocusParticipation.State) -> String {
        switch state {
        case .focusing: "Focusing"
        case .paused: "Paused"
        case .left: "Left"
        }
    }

    private func clock(_ remaining: TimeInterval?) -> String {
        guard let remaining else { return "Open" }
        let total = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: Summary

    private func summary(_ finished: LockInViewModel.Finished) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            MiloSays(
                finished.participantCount > 1 ? "Nice session. You did that together." : "Nice session.",
                state: .proud,
                size: Size.miloRow + Spacing.md
            )
            HStack(spacing: Spacing.sm) {
                stat(minutes(finished.ownSeconds), "your focus")
                stat(minutes(finished.combinedSeconds), "combined")
                stat("\(finished.participantCount)", finished.participantCount == 1 ? "person" : "people")
            }
            if let goal = finished.goal {
                let line = finished.goalStatus.flatMap(CommitmentFormatter.headline) ?? "Logged to your goal"
                Label("\(goal.title): \(line)", systemImage: "checkmark.circle.fill")
                    .font(Typography.footnote).foregroundStyle(colors.success)
                    .accessibilityIdentifier("lockin.summary.goal")
            } else if finished.tooShortToLog {
                Text("Sessions under a minute aren't logged.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Button("Done") { viewModel.dismissFinished() }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("lockin.summary.done")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lockin.summary")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text(value).font(Typography.numeral).foregroundStyle(colors.textPrimary)
            Text(label).font(Typography.caption).foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func minutes(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded()))m"
    }
}

/// A joinable session: who started it, how long is left, how many are in. Never what anyone is
/// working on unless they chose to share it as the title.
struct FocusRoomRow: View {
    let summary: FocusRoomSummary
    let now: Date
    let onJoin: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            MiloAvatarView(state: .focused, size: Size.miloRow, animated: false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(summary.room.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                Text(detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
            Button("Join", action: onJoin)
                .buttonStyle(.inIt(.primary))
                .accessibilityIdentifier("lockin.join")
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lockin.room")
    }

    private var detail: String {
        var parts = ["\(summary.presentCount) focusing"]
        if let left = summary.remainingSeconds(now: now) {
            parts.append("\(Int((left / 60).rounded(.up))) min left")
        }
        return parts.joined(separator: " · ")
    }
}
