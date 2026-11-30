import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Persisted timer state, so a session survives backgrounding and relaunch.
public struct FocusTimerState: Codable, Sendable, Equatable {
    public var goalID: GoalID
    /// When the current running stretch began; nil while paused.
    public var runningSince: Date?
    /// Seconds banked from earlier stretches.
    public var banked: TimeInterval

    public func elapsed(now: Date) -> TimeInterval {
        banked + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    public var isRunning: Bool {
        runningSince != nil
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
    private let store: any FocusTimerStoring
    private let repository: any GoalRepository
    private let clock: () -> Date
    public static let minimumSeconds: TimeInterval = 60
    /// A single session is capped so a forgotten timer can't log a whole day.
    public static let maximumSeconds: TimeInterval = 4 * 3600

    public init(
        goal: Goal,
        dependencies: AppDependencies,
        store: any FocusTimerStoring = UserDefaultsFocusTimerStore(),
        clock: @escaping () -> Date = Date.init
    ) {
        self.goal = goal
        self.store = store
        repository = dependencies.goals
        self.clock = clock
        now = clock()
        state = store.load(goalID: goal.id)
    }

    public var elapsed: TimeInterval {
        min(Self.maximumSeconds, state?.elapsed(now: now) ?? 0)
    }

    public var isRunning: Bool {
        state?.isRunning ?? false
    }

    public var hasSession: Bool {
        state != nil
    }

    public var targetSeconds: TimeInterval {
        goal.target.value
    }

    public var progress: Double {
        targetSeconds > 0 ? min(1, elapsed / targetSeconds) : 0
    }

    public var clockText: String {
        let total = Int(elapsed)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public func tick() {
        now = clock()
    }

    public func start() {
        now = clock()
        var next = state ?? FocusTimerState(goalID: goal.id, runningSince: nil, banked: 0)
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

    public func discard() {
        state = nil
        store.save(nil, goalID: goal.id)
    }

    /// Ends the session and logs it. Sessions under a minute aren't logged.
    public func finish() async {
        now = clock()
        let seconds = elapsed
        guard seconds >= Self.minimumSeconds else {
            errorMessage = "Sessions under a minute aren't logged. Keep going or discard."
            return
        }
        let entry = ProgressEntry(goalID: goal.id, value: seconds.rounded(), recordedAt: now, source: .timer, note: "Focus session")
        do {
            try await repository.record(entry)
            savedEntry = entry
            discard()
            errorMessage = nil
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

    public init(viewModel: FocusTimerViewModel, onLogged: @escaping () -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onLogged = onLogged
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.xl) {
                Text(viewModel.goal.title).font(Typography.headline).foregroundStyle(colors.textSecondary).padding(.top, Spacing.lg)
                ZStack {
                    Circle().stroke(colors.accentSoft, lineWidth: 16)
                    Circle().trim(from: 0, to: viewModel.progress)
                        .stroke(
                            viewModel.progress >= 1 ? colors.success : colors.accentStrong,
                            style: StrokeStyle(lineWidth: 16, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.standard(reduceMotion: reduceMotion), value: viewModel.progress)
                    VStack(spacing: Spacing.xs) {
                        Text(viewModel.clockText).font(.system(size: 56, weight: .heavy, design: .rounded)).monospacedDigit()
                            .foregroundStyle(colors.textPrimary)
                            .accessibilityIdentifier("timer.clock")
                        Text("of \(Int(viewModel.targetSeconds / 60)) min").font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
                .frame(width: 260, height: 260)
                MiloAvatarView(expression: viewModel.progress >= 1 ? .cheering : (viewModel.isRunning ? .thinking : .happy), size: 56)
                if let message = viewModel.errorMessage {
                    NoticeBanner(message, kind: .info).padding(.horizontal, Spacing.screenMargin)
                }
                Spacer()
                VStack(spacing: Spacing.sm) {
                    Button(viewModel.isRunning ? "Pause" : (viewModel.hasSession ? "Resume" : "Start")) {
                        viewModel.isRunning ? viewModel.pause() : viewModel.start()
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("timer.toggle")
                    if viewModel.hasSession {
                        Button("Finish and log") { Task { await viewModel.finish()
                            if viewModel.savedEntry != nil {
                                onLogged()
                                dismiss()
                            }
                        } }
                        .buttonStyle(.inIt(.secondary, fullWidth: true))
                        .accessibilityIdentifier("timer.finish")
                        Button("Discard session") { viewModel.discard() }.buttonStyle(.inIt(.destructive, fullWidth: true))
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
            .background(colors.background)
            .navigationTitle("Focus timer")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task {
            while !Task.isCancelled {
                viewModel.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
