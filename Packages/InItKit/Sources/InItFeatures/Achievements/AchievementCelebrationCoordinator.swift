import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// What keeps a celebration waiting. A celebration never interrupts any of these.
public enum CelebrationDeferral: String, Hashable, Sendable {
    /// A focus session is running or its screen is open.
    case focusSession
    /// A sheet where the person is typing or choosing (a goal editor, a check-in).
    case editing
}

/// One unlock, ready to be shown.
public struct AchievementCelebration: Identifiable, Sendable, Hashable {
    public let unlock: AchievementUnlock
    public let definition: AchievementDefinition
    /// Names of the free cosmetics it hands out.
    public let rewardNames: [String]
    public let rewardRefs: [CosmeticRef]

    public var id: AchievementID {
        definition.id
    }
}

/// Queues unlock celebrations and decides when one may appear.
///
/// The queue is the ledger's `unseen` list, so a celebration survives a relaunch and is never lost
/// when the app closes first. One shows at a time. While any `CelebrationDeferral` is held, or the
/// focus probe says a session is running, nothing is presented; the moment the last hold is released
/// the next one appears. Dismissing marks it celebrated in the ledger, so it is shown once.
@MainActor
@Observable
public final class AchievementCelebrationCoordinator {
    public private(set) var current: AchievementCelebration?
    public private(set) var queue: [AchievementCelebration] = []
    private var holds: [CelebrationDeferral: Int] = [:]
    /// Ids dismissed in this session. A refresh that read the ledger before the `markCelebrated` write landed must not queue them again (an
    /// unlock is never earned twice, so the set is never trimmed).
    private var dismissing: Set<AchievementID> = []
    public private(set) var currentCircle: CircleAchievementCelebration?
    public private(set) var circleQueue: [CircleAchievementCelebration] = []
    /// Circle unlocks dismissed in this session, so a refresh that read the store before `markSeen` landed cannot queue them again.
    private var circleDismissing: Set<String> = []
    private var lastCircleCheck: Date?
    private let circleCheckInterval: TimeInterval
    private let dependencies: AppDependencies
    private let focusProbe: @MainActor () async -> Bool

    /// - Parameter focusProbe: whether a focus session is running right now. Defaults to the timer
    ///   store the focus screen writes to, so a session started elsewhere still holds celebrations back.
    /// - Parameter circleCheckInterval: the least time between two looks at what circles have earned (each look asks the server
    ///   to evaluate every circle), so opening the app twice in a minute is one look.
    public init(dependencies: AppDependencies, focusProbe: (@MainActor () async -> Bool)? = nil, circleCheckInterval: TimeInterval = 60) {
        self.circleCheckInterval = circleCheckInterval
        self.dependencies = dependencies
        self.focusProbe = focusProbe ?? { await FocusActivity.isSessionRunning(dependencies: dependencies) }
    }

    public var isDeferred: Bool {
        !holds.isEmpty
    }

    public var heldReasons: Set<CelebrationDeferral> {
        Set(holds.keys)
    }

    // MARK: Deferral

    public func hold(_ reason: CelebrationDeferral) {
        holds[reason, default: 0] += 1
    }

    public func release(_ reason: CelebrationDeferral) {
        guard let count = holds[reason] else { return }
        if count <= 1 {
            holds[reason] = nil
        } else {
            holds[reason] = count - 1
        }
        if holds.isEmpty {
            Task { await presentNext() }
        }
    }

    // MARK: Queue

    /// Reads what the ledger says is still unseen and shows the first when allowed. Call when the app
    /// becomes active and whenever something may have unlocked.
    public func refresh() async {
        let userID = dependencies.currentUserID
        let ledger = await dependencies.achievementLedger.ledger(for: userID)
        let known = Set(queue.map(\.id) + [current?.id].compactMap(\.self)).union(dismissing)
        for unlock in ledger.unseenUnlocks where !known.contains(unlock.achievementID) {
            guard let definition = AchievementCatalog.definition(unlock.achievementID) else {
                // A definition this build doesn't know (written by a newer one) can't be drawn; keep it unseen.
                continue
            }
            let rewards = dependencies.cosmetics.rewards(for: unlock.achievementID)
            queue.append(AchievementCelebration(
                unlock: unlock, definition: definition,
                rewardNames: rewards.compactMap { dependencies.cosmetics.item($0.slot, $0.id)?.name }.sorted(),
                rewardRefs: rewards.sorted { $0.description < $1.description }
            ))
        }
        queue.sort { ($0.unlock.unlockedAt, $0.id.rawValue) < ($1.unlock.unlockedAt, $1.id.rawValue) }
        await refreshCircleQueue()
        await presentNext()
    }

    /// Looks at what the person's circles have earned and queues what this member has not been shown. Circle unlocks wait in
    /// the same line as personal ones: one at a time, never during a focus session or while editing.
    private func refreshCircleQueue() async {
        let now = dependencies.dateProvider.now()
        if let last = lastCircleCheck, now.timeIntervalSince(last) < circleCheckInterval {
            return
        }
        lastCircleCheck = now
        let pending = await CircleAchievementCenter(dependencies: dependencies).pending()
        // Worked out after the await: something may have been shown or dismissed while the server was asked.
        let known = Set(circleQueue.map(\.id) + [currentCircle?.id].compactMap(\.self)).union(circleDismissing)
        circleQueue.append(contentsOf: pending.filter { !known.contains($0.id) })
        circleQueue.sort { ($0.unlock.unlockedAt, $0.id) < ($1.unlock.unlockedAt, $1.id) }
    }

    private func presentNext() async {
        guard current == nil, currentCircle == nil, !queue.isEmpty || !circleQueue.isEmpty, !isDeferred else { return }
        if await focusProbe() {
            return
        }
        // Re-check: a hold may have been taken while the probe ran.
        guard current == nil, currentCircle == nil, !isDeferred else { return }
        if !queue.isEmpty {
            current = queue.removeFirst()
        } else if !circleQueue.isEmpty {
            currentCircle = circleQueue.removeFirst()
        }
    }

    /// The person saw their circle's unlock. It is never queued for them again.
    public func dismissCurrentCircle() async {
        guard let shown = currentCircle else { return }
        currentCircle = nil
        circleDismissing.insert(shown.id)
        await dependencies.circleCelebrations.markSeen([shown.id], viewer: dependencies.currentUserID)
        await presentNext()
    }

    /// The person saw it. It is never queued again.
    public func dismissCurrent() async {
        guard let shown = current else { return }
        current = nil
        dismissing.insert(shown.id)
        await dependencies.achievementLedger.update(for: dependencies.currentUserID) { ledger in
            ledger.markCelebrated(shown.id)
            return []
        }
        await presentNext()
    }
}

/// Whether a focus session is running, read from the same store the focus timer writes.
@MainActor
enum FocusActivity {
    static func isSessionRunning(dependencies: AppDependencies) async -> Bool {
        let now = dependencies.dateProvider.now()
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        let timer = UserDefaultsFocusTimerStore()
        return goals.contains { goal in
            guard let state = timer.load(goalID: goal.id), state.runningSince != nil,
                  state.elapsed(now: now) < FocusTimerViewModel.maximumSeconds else { return false }
            return state.countdownEndsAt.map { $0 > now } ?? true
        }
    }
}

// MARK: SwiftUI plumbing

private struct CelebrationCoordinatorKey: EnvironmentKey {
    static let defaultValue: AchievementCelebrationCoordinator? = nil
}

public extension EnvironmentValues {
    /// The app-wide celebration queue. `nil` in previews and tests that don't install one.
    var celebrationCoordinator: AchievementCelebrationCoordinator? {
        get { self[CelebrationCoordinatorKey.self] }
        set { self[CelebrationCoordinatorKey.self] = newValue }
    }
}

private struct CelebrationDeferralModifier: ViewModifier {
    let reason: CelebrationDeferral
    let isActive: Bool
    @Environment(\.celebrationCoordinator) private var coordinator
    @State private var holding = false

    func body(content: Content) -> some View {
        content
            .onAppear { update(isActive) }
            .onChange(of: isActive) { _, active in update(active) }
            .onDisappear { update(false) }
    }

    private func update(_ active: Bool) {
        guard let coordinator, active != holding else { return }
        holding = active
        active ? coordinator.hold(reason) : coordinator.release(reason)
    }
}

public extension View {
    /// Keeps achievement celebrations from appearing over this view while `isActive`.
    func deferAchievementCelebrations(_ reason: CelebrationDeferral, while isActive: Bool = true) -> some View {
        modifier(CelebrationDeferralModifier(reason: reason, isActive: isActive))
    }
}
