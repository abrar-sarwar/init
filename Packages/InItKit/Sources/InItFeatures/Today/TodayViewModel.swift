import Foundation
import InItCore
import InItDesignSystem
import Observation

/// The daily dashboard: today's commitments, what's done, and what Milo has to say.
@MainActor
@Observable
public final class TodayViewModel {
    /// One day in the week strip.
    public struct Day: Identifiable, Sendable, Hashable {
        public let date: Date
        public let isToday: Bool
        public let isFuture: Bool
        /// Progress was recorded on this day, on any goal.
        public let hasProgress: Bool
        public var id: Date {
            date
        }
    }

    /// A circle the person belongs to, with what its members got done today.
    public struct CircleMoment: Identifiable, Sendable, Hashable {
        public let circle: InItCore.Circle
        public let pod: PodAssembler.Pod
        /// Commitments completed today on goals members chose to share with this circle.
        public let completedToday: Int
        public var id: CircleID {
            circle.id
        }

        public var line: String? {
            MiloMoments.circleLine(name: circle.name, completedToday: completedToday)
        }
    }

    /// Today in a few numbers, all read off the same snapshots the commitments below show.
    public struct Summary: Sendable, Hashable {
        /// Commitments in play, and how many have met their target for the current period.
        public var total = 0
        public var done = 0
        /// Average completion of every commitment's current period, 0...1.
        public var progress = 0.0
        /// Days this week on which anything was logged, up to today.
        public var activeDays = 0
        /// The longest run of met periods still going, and the commitment it belongs to.
        public var streak: Int?
        public var streakTitle: String?
        /// Weekly commitments: how many are done this week, out of how many.
        public var weeklyDone = 0
        public var weeklyTotal = 0
    }

    public private(set) var state: LoadState<[GoalProgressItem]> = .idle
    public private(set) var summary = Summary()
    /// The dashboard modules chosen for this account, with what each shows right now.
    public private(set) var modules: [DashboardModuleState] = []
    /// The person's part in each shared circle goal they take part in.
    public private(set) var contributions: [CollectiveService.Contribution] = []
    /// The latest lines of the personal activity log.
    public private(set) var recentLog: [ActivityLogItem] = []
    /// The first interest on the profile: a better starting category for a new goal than a fixed one.
    public private(set) var primaryInterest: GoalCategory?
    /// Something in the app is waiting for the person (a join request, a circle milestone, unread messages).
    public private(set) var hasNotifications = false
    public private(set) var encouragement: String?
    public private(set) var lastQuickCheckIn: GoalID?
    /// Achievements earned since the last look, waiting to be celebrated.
    public private(set) var celebration: [Achievement] = []
    /// Bumped after every load so dependent sections (challenges) refresh with the goals.
    public private(set) var loadCount = 0
    public private(set) var week: [Day] = []
    public private(set) var circleMoments: [CircleMoment] = []
    public private(set) var firstName: String?
    /// Milo's reaction to the most recent check-in. Replaces his standing line for a moment.
    public private(set) var reaction: MiloReaction?
    public private(set) var reactionCount = 0
    public let animator: MiloAnimator
    public let greeting: String
    private let dependencies: AppDependencies
    private var totalEntries = 0

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        greeting = Self.greeting(for: dependencies.dateProvider.now())
        animator = MiloAnimator(resting: .happy)
    }

    public var items: [GoalProgressItem] {
        state.value ?? []
    }

    /// Commitments still open in their current period, most urgent (daily) first.
    public var open: [GoalProgressItem] {
        items.filter { !$0.snapshot.isComplete }
    }

    public var done: [GoalProgressItem] {
        items.filter(\.snapshot.isComplete)
    }

    public var completedCount: Int {
        done.count
    }

    public var dateLine: String {
        dependencies.dateProvider.now().formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// "Good morning, Sam." when the name is known.
    public var personalGreeting: String {
        firstName.map { "\(greeting), \($0)." } ?? "\(greeting)."
    }

    // MARK: Milo

    /// The facts Milo's standing line is chosen from. Nothing here is estimated.
    public var moment: TodayMoment {
        let hour = dependencies.engine.calendar.component(.hour, from: dependencies.dateProvider.now())
        let openDaily = open.filter { $0.goal.target.cadence == .daily }.count
        return TodayMoment(commitments: items.count, completed: completedCount, hour: hour, openDaily: openDaily)
    }

    /// What Milo is saying right now: a reaction to something just done, or his line for the day.
    public var miloLine: String {
        reaction?.line ?? MiloMoments.today(moment).line ?? MiloMoments.notStarted
    }

    private func restMilo() {
        animator.rest(in: MiloAnimationState(cue: MiloMoments.today(moment).cue.rawValue))
    }

    private func react(_ new: MiloReaction) {
        reaction = new
        reactionCount += 1
        animator.react(MiloAnimationState(cue: new.cue.rawValue))
    }

    /// Returns Milo to his line for the day once a reaction has had its moment.
    public func settleReaction() {
        reaction = nil
        restMilo()
    }

    // MARK: Loading

    public func load() async {
        if case .loading = state {
            return
        }
        if case .idle = state {
            state = .loading
        }
        do {
            let now = dependencies.dateProvider.now()
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            let dashboard = DashboardService(dependencies: dependencies)
            let chosen = await dashboard.modules(goals: goals)
            // Pull in anything automatic sources have seen since last time, including readings a
            // dashboard module shows without a goal behind it. Idempotent and quiet: sources that
            // aren't connected are simply skipped.
            await TrackingCoordinator(dependencies: dependencies).sync(alsoReading: Set(chosen.compactMap(\.kind.healthSource)))
            // Step goals made before a source could be chosen keep the original Health step sync.
            if let activity = dependencies.activity {
                await StepSync(tracking: activity, goals: dependencies.goals).sync(userID: dependencies.currentUserID, now: now)
            }
            var items: [GoalProgressItem] = []
            var snapshots: [ProgressSnapshot] = []
            var entryDates: [Date] = []
            var entriesByGoal: [GoalID: [ProgressEntry]] = [:]
            for goal in goals {
                let entries = try await dependencies.goals.entries(for: goal.id)
                let snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)
                snapshots.append(snapshot)
                entryDates.append(contentsOf: entries.map(\.recordedAt))
                entriesByGoal[goal.id] = entries
                items.append(GoalProgressItem(goal: goal, snapshot: snapshot))
            }
            items.sort { lhs, rhs in
                if lhs.snapshot.isComplete != rhs.snapshot.isComplete {
                    return !lhs.snapshot.isComplete
                }
                if lhs.goal.target.cadence.isRecurring != rhs.goal.target.cadence.isRecurring {
                    return lhs.goal.target.cadence.isRecurring
                }
                return lhs.goal.createdAt < rhs.goal.createdAt
            }
            totalEntries = entryDates.count
            week = Self.week(containing: now, entryDates: entryDates, calendar: dependencies.engine.calendar)
            summary = Self.summary(of: items, week: week)
            modules = await dashboard.states(for: chosen, items: items)
            state = .loaded(items)
            loadCount += 1
            if reaction == nil {
                restMilo()
            }
            if firstName == nil || primaryInterest == nil,
               let profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID) {
                firstName = MiloInteractionEngine.firstName(from: profile.displayName)
                primaryInterest = profile.interests.first
            }
            let suggestions = await (try? dependencies.milo.suggestions(for: goals, snapshots: snapshots)) ?? []
            encouragement = suggestions.first.map { "\($0.headline). \($0.body)" }
            let achievements = await AchievementCenter(dependencies: dependencies).refresh()
            for achievement in achievements.newlyEarned where !celebration.contains(achievement) {
                celebration.append(achievement)
            }
            circleMoments = await loadCircleMoments(now: now)
            contributions = await CollectiveService(dependencies: dependencies).contributions()
            recentLog = await Array(ActivityLogService(dependencies: dependencies)
                .items(goals: goals, entries: entriesByGoal, earned: achievements.earned, now: now).prefix(5))
            hasNotifications = await NotificationsViewModel.needsAttention(NotificationsViewModel.items(dependencies: dependencies))
        } catch {
            state = .failed(message: "Couldn't load your goals. Check your connection and try again.")
        }
    }

    static func summary(of items: [GoalProgressItem], week: [Day]) -> Summary {
        var summary = Summary()
        summary.total = items.count
        summary.done = items.filter(\.snapshot.isComplete).count
        summary.progress = items.isEmpty ? 0 : items.reduce(0) { $0 + $1.snapshot.completionFraction } / Double(items.count)
        summary.activeDays = week.filter { $0.hasProgress && !$0.isFuture }.count
        if let best = items.max(by: { ($0.snapshot.currentStreak ?? 0) < ($1.snapshot.currentStreak ?? 0) }),
           let streak = best.snapshot.currentStreak, streak > 0 {
            summary.streak = streak
            summary.streakTitle = best.goal.title
        }
        let weekly = items.filter { $0.goal.target.cadence == .weekly }
        summary.weeklyTotal = weekly.count
        summary.weeklyDone = weekly.filter(\.snapshot.isComplete).count
        return summary
    }

    /// The seven days of the current week, marking today and the days progress was recorded.
    static func week(containing now: Date, entryDates: [Date], calendar: Calendar) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        let active = Set(entryDates.map { calendar.startOfDay(for: $0) })
        return (0 ..< 7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return Day(date: date, isToday: date == today, isFuture: date > today, hasProgress: active.contains(date))
        }
    }

    // MARK: Circles

    /// Pods for the circles the person is in, with a count of what was completed today on goals
    /// their members explicitly shared with that circle. Private goals are never read here.
    private func loadCircleMoments(now: Date) async -> [CircleMoment] {
        guard let manager = dependencies.circleManager else { return [] }
        let circles = await (try? dependencies.circles.circles(containing: dependencies.currentUserID)) ?? []
        let assembler = PodAssembler(dependencies: dependencies)
        let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
        let today = dependencies.engine.calendar.startOfDay(for: now)
        var moments: [CircleMoment] = []
        // Today stays light: the first few circles, most recently created first.
        for circle in circles.sorted(by: { $0.createdAt > $1.createdAt }).prefix(3) {
            let pod = await assembler.pod(for: circle, limit: 5)
            var completed = 0
            for memberID in await manager.members(of: circle.id).prefix(PodAssembler.loadLimit) where !hidden.contains(memberID) {
                let shared = await ((try? dependencies.goals.goals(ownedBy: memberID)) ?? [])
                    .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) }
                for goal in shared {
                    let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
                    // "Completed today" means it became complete today: done now, and still open if
                    // today's entries are left out. A weekly goal finished yesterday is not counted
                    // again, and an entry dated in the future never counts (the engine ignores it).
                    guard dependencies.engine.snapshot(for: goal, entries: entries, asOf: now).isComplete else { continue }
                    let before = dependencies.engine.snapshot(for: goal, entries: entries.filter { $0.recordedAt < today }, asOf: now)
                    if !before.isComplete {
                        completed += 1
                    }
                }
            }
            moments.append(CircleMoment(circle: circle, pod: pod, completedToday: completed))
        }
        return moments
    }

    // MARK: Celebrations

    public func dismissCelebration() {
        celebration = []
    }

    /// Names of the free cosmetics the pending achievements unlocked.
    public var celebrationRewards: [String] {
        celebration.flatMap { achievement in
            dependencies.cosmetics.items.filter { $0.unlock == .achievement(achievement.id) }.map(\.name)
        }
    }

    // MARK: Check-ins

    /// +1 / done for count and completion goals, straight from the row.
    public func quickCheckIn(_ goal: Goal) async -> Bool {
        guard let entry = CheckInViewModel.quickEntry(for: goal, now: dependencies.dateProvider.now()) else { return false }
        do {
            try await dependencies.goals.record(entry)
            lastQuickCheckIn = goal.id
            await progressRecorded(on: goal)
            return true
        } catch {
            return false
        }
    }

    /// Reloads after progress was recorded anywhere (a row, the check-in sheet, a timer) and lets
    /// Milo react to what actually changed.
    public func progressRecorded(on goal: Goal) async {
        let wasComplete = items.first { $0.goal.id == goal.id }?.snapshot.isComplete ?? false
        let hadEntries = totalEntries
        await load()
        guard let item = items.first(where: { $0.goal.id == goal.id }) else { return }
        react(MiloMoments.checkIn(.init(
            isFirstEver: hadEntries == 0 && totalEntries > 0,
            completedGoal: !wasComplete && item.snapshot.isComplete,
            completedEverything: !wasComplete && item.snapshot.isComplete && open.isEmpty,
            goalTitle: goal.title
        )))
    }

    public static func canQuickCheckIn(_ goal: Goal) -> Bool {
        CheckInViewModel.quickEntry(for: goal) != nil
    }

    static func greeting(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        switch calendar.component(.hour, from: date) {
        case 5 ..< 12: "Good morning"
        case 12 ..< 17: "Good afternoon"
        case 17 ..< 22: "Good evening"
        default: "Hello"
        }
    }
}
