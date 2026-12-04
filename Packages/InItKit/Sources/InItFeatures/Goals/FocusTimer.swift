import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Persisted timer state, so a session survives backgrounding and relaunch. Elapsed time is always
/// computed from these timestamps; nothing depends on a timer having kept firing.
public struct FocusTimerState: Codable, Sendable, Equatable {
    public var goalID: GoalID
    /// When the current running stretch began; nil while paused.
    public var runningSince: Date?
    /// Seconds banked from earlier stretches.
    public var banked: TimeInterval
    public var mode: FocusSession.Mode
    /// When the session was first started.
    public var startedAt: Date?

    public init(
        goalID: GoalID,
        runningSince: Date?,
        banked: TimeInterval,
        mode: FocusSession.Mode = .stopwatch,
        startedAt: Date? = nil
    ) {
        self.goalID = goalID
        self.runningSince = runningSince
        self.banked = banked
        self.mode = mode
        self.startedAt = startedAt
    }

    private enum CodingKeys: String, CodingKey {
        case goalID
        case runningSince
        case banked
        case mode
        case startedAt
    }

    /// Sessions saved before countdown mode existed decode as stopwatch sessions.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        goalID = try c.decode(GoalID.self, forKey: .goalID)
        runningSince = try c.decodeIfPresent(Date.self, forKey: .runningSince)
        banked = try c.decode(TimeInterval.self, forKey: .banked)
        mode = try c.decodeIfPresent(FocusSession.Mode.self, forKey: .mode) ?? .stopwatch
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
    }

    public func elapsed(now: Date) -> TimeInterval {
        let raw = banked + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
        if case let .countdown(seconds) = mode {
            return min(raw, seconds)
        }
        return raw
    }

    public var isRunning: Bool {
        runningSince != nil
    }

    /// When a running countdown will reach zero. `nil` for stopwatch sessions and while paused.
    public var countdownEndsAt: Date? {
        guard case let .countdown(seconds) = mode, let runningSince else { return nil }
        return runningSince.addingTimeInterval(max(0, seconds - banked))
    }
}

public protocol FocusTimerStoring: Sendable {
    func load(goalID: GoalID) -> FocusTimerState?
    func save(_ state: FocusTimerState?, goalID: GoalID)
}

public struct UserDefaultsFocusTimerStore: FocusTimerStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ id: GoalID) -> String {
        "focusTimer.\(id.rawValue.uuidString)"
    }

    /// A running or paused timer is about one goal: when the account goes, so do the timers of its goals.
    public func removeTimers(for goalIDs: [GoalID]) {
        for id in goalIDs {
            defaults.removeObject(forKey: key(id))
        }
    }

    public func load(goalID: GoalID) -> FocusTimerState? {
        defaults.data(forKey: key(goalID)).flatMap { try? JSONDecoder().decode(FocusTimerState.self, from: $0) }
    }

    public func save(_ state: FocusTimerState?, goalID: GoalID) {
        if let state,
           let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: key(goalID))
        } else {
            defaults.removeObject(forKey: key(goalID))
        }
    }
}

@MainActor
@Observable
public final class FocusTimerViewModel {
    public let goal: Goal
    public private(set) var state: FocusTimerState?
    public private(set) var now: Date
    public private(set) var savedEntry: ProgressEntry?
    public private(set) var errorMessage: String?
    public private(set) var history: [FocusSession] = []
    /// True while a finish or cancel is being written. Other actions wait for it.
    public private(set) var isSaving = false
    /// Mode for the next session. Fixed once a session has started.
    public var selectedMode: FocusSession.Mode = .stopwatch
    private let store: any FocusTimerStoring
    private let commitments: CommitmentService
    private let trackingStore: any TrackingStore
    private let clock: () -> Date
    public static let minimumSeconds: TimeInterval = 60
    /// A single session is capped so a forgotten timer can't log a whole day.
    public static let maximumSeconds: TimeInterval = 4 * 3600
    public static let countdownPresets: [TimeInterval] = [15 * 60, 25 * 60, 45 * 60, 60 * 60]

    public init(
        goal: Goal,
        dependencies: AppDependencies,
        store: any FocusTimerStoring = UserDefaultsFocusTimerStore(),
        clock: @escaping () -> Date = Date.init
    ) {
        self.goal = goal
        self.store = store
        commitments = CommitmentService(dependencies: dependencies)
        trackingStore = dependencies.tracking.store
        self.clock = clock
        now = clock()
        state = store.load(goalID: goal.id)
        if let state {
            selectedMode = state.mode
        }
    }

    public var mode: FocusSession.Mode {
        state?.mode ?? selectedMode
    }

    public var elapsed: TimeInterval {
        min(Self.maximumSeconds, state?.elapsed(now: now) ?? 0)
    }

    public var isRunning: Bool {
        (state?.isRunning ?? false) && !isCountdownComplete
    }

    public var hasSession: Bool {
        state != nil
    }

    public var targetSeconds: TimeInterval {
        if case let .countdown(seconds) = mode {
            return seconds
        }
        return goal.target.value
    }

    public var isCountdown: Bool {
        if case .countdown = mode {
            return true
        }
        return false
    }

    public var isCountdownComplete: Bool {
        guard case let .countdown(seconds) = mode, hasSession else { return false }
        return elapsed >= seconds
    }

    public var progress: Double {
        targetSeconds > 0 ? min(1, elapsed / targetSeconds) : 0
    }

    /// Counts up for a stopwatch, down for a countdown.
    public var clockText: String {
        let total = Int(isCountdown ? max(0, targetSeconds - elapsed).rounded(.up) : elapsed)
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }

    public func tick() {
        now = clock()
    }

    public func loadHistory() async {
        history = await trackingStore.focusSessions(goalID: goal.id)
    }

    public func start() {
        now = clock()
        guard !isCountdownComplete else { return }
        var next = state ?? FocusTimerState(goalID: goal.id, runningSince: nil, banked: 0, mode: selectedMode, startedAt: now)
        if next.runningSince == nil {
            next.runningSince = now
        }
        state = next
        store.save(next, goalID: goal.id)
    }

    public func pause() {
        now = clock()
        guard var next = state, next.isRunning else { return }
        next.banked = min(Self.maximumSeconds, next.elapsed(now: now))
        next.runningSince = nil
        state = next
        store.save(next, goalID: goal.id)
    }

    /// One id per session (goal + start), so history is updated rather than appended on a retry.
    static func sessionID(_ goalID: GoalID, _ started: Date) -> UUID {
        StableID.uuid("focus-session|\(goalID.rawValue.uuidString)|\(Int(started.timeIntervalSince1970))")
    }

    /// Clears the session without recording anything.
    public func discard() {
        state = nil
        store.save(nil, goalID: goal.id)
    }

    /// Ends the session without logging progress. It is kept in the history as cancelled.
    public func cancel() async {
        now = clock()
        guard let current = state, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let seconds = elapsed
        discard()
        errorMessage = nil
        if seconds >= 1 {
            await trackingStore.append(FocusSession(
                id: Self.sessionID(goal.id, current.startedAt ?? now),
                goalID: goal.id, mode: current.mode, startedAt: current.startedAt ?? now.addingTimeInterval(-seconds),
                endedAt: now, seconds: seconds.rounded(), outcome: .cancelled
            ))
            await loadHistory()
        }
    }

    /// Ends the session and logs it. Sessions under a minute aren't logged.
    public func finish() async {
        now = clock()
        guard let current = state, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let seconds = elapsed
        guard seconds >= Self.minimumSeconds else {
            errorMessage = "Sessions under a minute aren't logged. Keep going or cancel."
            return
        }
        // The entry id comes from the session's start, so a retry after a failed save (or a double
        // tap) replaces the same entry instead of logging the session twice.
        let started = current.startedAt ?? now.addingTimeInterval(-seconds)
        let entry = ProgressEntry(
            id: ProgressEntryID(StableID.uuid("focus|\(goal.id.rawValue.uuidString)|\(Int(started.timeIntervalSince1970))")),
            goalID: goal.id,
            value: seconds.rounded(),
            // A countdown that ran out while the app was closed happened when it ended, not when the
            // app was next opened (which could be the following day).
            recordedAt: isCountdownComplete ? min(now, current.countdownEndsAt ?? now) : now,
            source: .timer,
            note: "Focus session"
        )
        do {
            let recorded = try await commitments.record(entry, for: goal)
            savedEntry = recorded
            discard()
            errorMessage = nil
            await trackingStore.append(FocusSession(
                id: Self.sessionID(goal.id, started),
                goalID: goal.id, mode: current.mode, startedAt: started, endedAt: now,
                seconds: seconds.rounded(), outcome: .logged, entryID: recorded.id
            ))
            await loadHistory()
        } catch {
            errorMessage = "Couldn't save the session. It's still here; try again."
        }
    }
}

@MainActor
public struct FocusTimerView: View {
    @State private var viewModel: FocusTimerViewModel
    private let onLogged: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showHistory = false

    public init(viewModel: FocusTimerViewModel, onLogged: @escaping () -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onLogged = onLogged
    }

    public var body: some View {
        NavigationStack {
            // The ring is a fixed size: with a session's three buttons, a notice or large text, a compact
            // phone has less height than this needs, so it scrolls instead of spilling past both edges.
            ScrollsWhenNeeded {
                VStack(spacing: Spacing.xl) {
                    Text(viewModel.goal.title).font(Typography.headline).foregroundStyle(colors.textSecondary).padding(.top, Spacing.lg)
                    ZStack {
                        Circle().stroke(colors.progressTrack, lineWidth: Spacing.lg)
                        Circle().trim(from: 0, to: viewModel.progress)
                            .stroke(
                                viewModel.progress >= 1 ? colors.success : colors.progress,
                                style: StrokeStyle(lineWidth: Spacing.lg, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.progress)
                        VStack(spacing: Spacing.xs) {
                            // Milo keeps you company inside the ring: focused while it runs, never impatient.
                            MiloAvatarView(
                                state: viewModel.progress >= 1 ? .celebrating : (viewModel.isRunning ? .focused : .encouraging),
                                size: Size.miloCompanion - Spacing.md
                            )
                            .accessibilityHidden(true)
                            Text(viewModel.clockText).font(Typography.display).monospacedDigit()
                                .foregroundStyle(colors.textPrimary)
                                .accessibilityIdentifier("timer.clock")
                            Text(viewModel
                                .isCountdownComplete ? "Time's up" :
                                (viewModel
                                    .isCountdown ? "left of \(Int(viewModel.targetSeconds / 60)) min" :
                                    "of \(Int(viewModel.targetSeconds / 60)) min"))
                                .font(Typography.subheadline)
                                .foregroundStyle(colors.textSecondary)
                                .accessibilityIdentifier("timer.caption")
                        }
                    }
                    .frame(width: Size.timerRing, height: Size.timerRing)
                    if !viewModel.hasSession {
                        modePicker
                    }
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .info).padding(.horizontal, Spacing.screenMargin)
                    }
                    Spacer()
                    VStack(spacing: Spacing.sm) {
                        if !viewModel.isCountdownComplete {
                            Button(viewModel.isRunning ? "Pause" : (viewModel.hasSession ? "Resume" : "Start")) {
                                viewModel.isRunning ? viewModel.pause() : viewModel.start()
                            }
                            .buttonStyle(.inIt(.primary, fullWidth: true))
                            .accessibilityIdentifier("timer.toggle")
                        }
                        if viewModel.hasSession {
                            Button("Finish and log") { Task { await viewModel.finish()
                                if viewModel.savedEntry != nil {
                                    onLogged()
                                    dismiss()
                                }
                            } }
                            .buttonStyle(.inIt(.secondary, fullWidth: true))
                            .accessibilityIdentifier("timer.finish")
                            Button("Cancel session") { Task { await viewModel.cancel() } }
                                .buttonStyle(.inIt(.destructive, fullWidth: true))
                                .accessibilityIdentifier("timer.cancel")
                        }
                        HStack(spacing: Spacing.xs) {
                            EvidenceBadge(.deviceCorroborated)
                            Text("Timed on this device.").font(Typography.caption).foregroundStyle(colors.textTertiary)
                        }
                    }
                    .padding(.horizontal, Spacing.screenMargin)
                    .padding(.bottom, Spacing.lg)
                }
                .frame(maxWidth: .infinity)
            }
            .background(colors.background)
            .navigationTitle("Focus timer")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel("Session history")
                        .accessibilityIdentifier("timer.history")
                }
            }
            .sheet(isPresented: $showHistory) { historySheet }
        }
        .task { await viewModel.loadHistory() }
        .deferAchievementCelebrations(.focusSession)
        .task {
            while !Task.isCancelled {
                viewModel.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var modePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                SelectableChip("Stopwatch", systemImage: "stopwatch", isSelected: viewModel.selectedMode == .stopwatch) {
                    viewModel.selectedMode = .stopwatch
                }
                .accessibilityIdentifier("timer.mode.stopwatch")
                ForEach(FocusTimerViewModel.countdownPresets, id: \.self) { seconds in
                    SelectableChip(
                        "\(Int(seconds / 60)) min",
                        systemImage: "timer",
                        isSelected: viewModel.selectedMode == .countdown(seconds: seconds)
                    ) {
                        viewModel.selectedMode = .countdown(seconds: seconds)
                    }
                    .accessibilityIdentifier("timer.mode.countdown.\(Int(seconds / 60))")
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
    }

    private var historySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    if viewModel.history.isEmpty {
                        EmptyState(systemImage: "clock", title: "No sessions yet", message: "Finished and cancelled sessions show up here.")
                    }
                    ForEach(viewModel.history) { session in
                        Card(padding: Spacing.md) {
                            HStack(spacing: Spacing.md) {
                                VStack(alignment: .leading, spacing: Spacing.xxs) {
                                    Text("\(max(1, Int((session.seconds / 60).rounded()))) min").font(Typography.bodyEmphasis)
                                    Text(session.endedAt.formatted(date: .abbreviated, time: .shortened)).font(Typography.caption)
                                        .foregroundStyle(colors.textSecondary)
                                }
                                Spacer(minLength: 0)
                                Chip(
                                    session.outcome == .logged ? "Logged" : "Cancelled",
                                    systemImage: session.outcome == .logged ? "checkmark" : "xmark",
                                    tone: session.outcome == .logged ? .success : .neutral
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Session history")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHistory = false } } }
        }
    }
}
