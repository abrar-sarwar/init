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

    /// One goal on a day other than today: what was asked of it and what was logged.
    public struct DayCommitment: Identifiable, Sendable, Hashable {
        public let goal: Goal
        public let day: CommitmentDay
        public var id: GoalID {
            goal.id
        }

        /// A past day something can still be logged for (a correction), or today.
        public var canLog: Bool {
            switch day.state {
            case .missed, .partial, .open: true
            case .completed: goal.target.metric != .completion
            case .rest, .upcoming, .quiet, .outside: false
            }
        }
    }

    public private(set) var state: LoadState<[GoalProgressItem]> = .idle
    /// The day picked on the week strip, when it isn't today. `nil` is today.
    public private(set) var selectedDay: Date?
    /// What the picked day held: every goal that had a commitment or any activity on it.
    public private(set) var dayPlan: [DayCommitment] = []
    /// The week the strip is showing, when it isn't the current one.
    private var weekAnchor: Date?
    private var entriesByGoal: [GoalID: [ProgressEntry]] = [:]
    private var goals: [Goal] = []
    /// Goals whose current period was recorded as complete by the most recent load.
    private var newlyCompleted: Set<GoalID> = []
    public private(set) var summary = Summary()
    /// An outcome and how its commitments are going today. Outcomes are never checked in themselves.
    public struct ObjectiveProgress: Identifiable, Equatable, Sendable {
        public let goal: Goal
        public let done: Int
        public let total: Int
        public var id: GoalID {
            goal.id
        }
    }

    /// Outcomes ("Lose weight") with commitments working toward them, shown apart from what is checked in.
    public private(set) var objectives: [ObjectiveProgress] = []
    /// The dashboard modules chosen for this account, with what each shows right now.
    public private(set) var modules: [DashboardModuleState] = []
    /// How the person arranged Today: section order, hidden sections, goals put first.
    public private(set) var layout = DashboardConfiguration()
    /// False until the stored layout has been read, so no section the person hid shows for a moment.
    public private(set) var isLayoutKnown = false
    /// The person's part in each shared circle goal they take part in.
    public private(set) var contributions: [CollectiveService.Contribution] = []
    /// The latest lines of the personal activity log.
    public private(set) var recentLog: [ActivityLogItem] = []
    /// Something in the app is waiting for the person (a join request, a circle milestone, unread messages).
    public private(set) var hasNotifications = false
    /// Friends who are online or focusing right now, as far as they share it. Never fabricated:
    /// empty without the backend or when nobody shares presence.
    public private(set) var activeFriends: [ActiveFriend] = []
    /// Focus sessions the person may join now.
    public private(set) var joinableFocus: [FocusRoomSummary] = []
    /// The session the person is in, when they minimised it.
    public private(set) var ongoingFocus: FocusRoomSummary?

    public struct ActiveFriend: Identifiable, Sendable, Hashable {
        public let profile: FriendProfile
        public let presence: FriendPresence
        public var id: UserID {
            profile.id
        }
    }

    public private(set) var encouragement: String?
    public private(set) var lastQuickCheckIn: GoalID?
    public private(set) var costumeCelebration: CostumeEntitlement?
    public private(set) var newGoalCostume: CostumeProgress?
    private var rewardCenter: RewardCenter {
        RewardCenter(dependencies: dependencies)
    }

    /// Bumped after every load so dependent sections (challenges) refresh with the goals.
    public private(set) var loadCount = 0
    /// Bumped when a background group-commitment sync finishes having sent something, so only that section reloads.
    public private(set) var groupSyncCount = 0
    private var groupSyncTask: Task<Void, Never>?
    /// One load at a time (see `load()`). Not shown anywhere, so changing them redraws nothing.
    @ObservationIgnored private var isLoadRunning = false
    @ObservationIgnored private var loadsAgain = false
    @ObservationIgnored private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    public private(set) var week: [Day] = []
    public private(set) var circleMoments: [CircleMoment] = []
    public private(set) var firstName: String?
    /// Milo's reaction to the most recent check-in. Replaces his standing line for a moment.
    public private(set) var reaction: MiloReaction?
    public private(set) var reactionCount = 0
    /// True while a check-in decides Milo's reaction itself, so the feed is read afterwards, not during load.
    private var holdsReactionFeed = false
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

    /// The tiles Today draws. Until the person chooses tiles themselves, one that only repeats a goal's own row is
    /// left out.
    public var visibleModules: [DashboardModuleState] {
        guard !layout.isCustomized else { return modules }
        let listed = Set(items.map(\.goal.id))
        return modules.filter { module in
            if case let .goal(id) = module.destination {
                return !listed.contains(id)
            }
            return true
        }
    }

    /// Commitments still open in their current period, most urgent (daily) first. A goal on a
    /// scheduled rest day, or outside its dates, is not "to go".
    public var open: [GoalProgressItem] {
        items.filter { !$0.snapshot.isComplete && !$0.isResting }
    }

    /// Open commitments that are waiting on the person: they can be checked in by hand right now.
    /// The "Check in" menu lists exactly these.
    public var needsAction: [GoalProgressItem] {
        open.filter { $0.policy.needsAction($0.commitment) }
    }

    /// Open commitments InIt is counting by itself (Apple Health, gym visits, the focus timer).
    public var trackedAutomatically: [GoalProgressItem] {
        open.filter(\.policy.isAutomatic)
    }

    /// What the check-in part of Today can truthfully say.
    public enum CheckInState: Equatable, Sendable {
        /// No goals yet (Today's own empty state covers it).
        case noGoals
        /// Nothing open: everything is done or resting.
        case allDone
        /// Something is waiting on the person (a check-in, or a focus session to run).
        case needsAction
        /// What's left is counted automatically, and every source it needs can deliver.
        case caughtUp
        /// What's left is automatic, but these sources can't bring readings right now.
        case trackingUnavailable([String])
    }

    /// Automatic sources the open goals rely on that can't deliver right now. Set by `load`.
    public private(set) var unavailableSources: [TrackingSourceID] = []

    public var checkInState: CheckInState {
        guard !items.isEmpty else { return .noGoals }
        guard !open.isEmpty else { return .allDone }
        // The focus timer counts by itself only while it runs: a focus goal still waits on the person.
        if !needsAction.isEmpty || open.contains(where: { $0.policy.input == .timer }) {
            return .needsAction
        }
        let affected = unavailableSources.filter { id in open.contains { $0.policy.source == id } }
        if !affected.isEmpty {
            return .trackingUnavailable(affected.compactMap { TrackingSource.source($0)?.title })
        }
        return .caughtUp
    }

    /// Goals nothing is asked of today: a scheduled rest day, not started yet, or ended.
    public var resting: [GoalProgressItem] {
        items.filter { !$0.snapshot.isComplete && $0.isResting }
    }

    public var now: Date {
        dependencies.dateProvider.now()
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

    /// Milo's daily check-in from InIt AI, when the person allows it and one arrived for today's state.
    /// `nil` keeps the built-in line. Today never waits for it.
    public private(set) var aiCheckIn: DailyCheckIn?
    private var checkInTask: Task<Void, Never>?
    /// What the current AI line was written from; a different state retires it at once, so it is never stale.
    private var checkInBasis: [GoalID: Bool] = [:]

    /// What Milo is saying right now: a reaction to something just done, or his line for the day.
    public var miloLine: String {
        reaction?.line ?? aiCheckIn?.line ?? MiloMoments.today(moment).line ?? MiloMoments.notStarted
    }

    /// Asks for the AI check-in in the background after the screen has loaded. Cached per day and per
    /// state in `DailyCheckInService`, so reopening Today or switching tabs makes no new request.
    private func refreshCheckIn(items: [GoalProgressItem], now: Date) {
        guard let ai = dependencies.ai else { return }
        let context = MiloContext(
            displayName: firstName ?? "",
            interests: [],
            goals: items.map { MiloContext.GoalState(goal: $0.goal, snapshot: $0.snapshot) },
            now: now
        )
        var scoped = context
        scoped.dueToday = Set(items.filter { !$0.isResting }.map(\.goal.id))
        let user = dependencies.currentUserID
        let basis = Dictionary(uniqueKeysWithValues: items.map { ($0.goal.id, $0.snapshot.isComplete) })
        if basis != checkInBasis {
            aiCheckIn = nil
            checkInBasis = basis
        }
        checkInTask?.cancel()
        checkInTask = Task { [weak self] in
            let line = await ai.dailyCheckIn.line(for: scoped, user: user)
            guard !Task.isCancelled else { return }
            self?.aiCheckIn = line
        }
    }

    private func restMilo() {
        animator.rest(in: MiloAnimationState(cue: MiloMoments.today(moment).cue.rawValue))
    }

    private func react(_ new: MiloReaction) {
        reaction = new
        reactionCount += 1
        animator.react(MiloAnimationState(cue: new.cue.rawValue))
    }

    /// A new badge and the item that comes with it are already shown by the achievement celebration
    /// overlay (which carries Milo's line and the item), so Today leaves those for the Milo screen and
    /// speaks about everything else.
    private static let isSpokenOnToday: @Sendable (PostedMiloReaction) -> Bool = { posted in
        switch posted.moment {
        case .achievementEarned, .cosmeticUnlocked: false
        default: true
        }
    }

    /// Returns Milo to his line for the day once a reaction has had its moment.
    public func settleReaction() {
        reaction = nil
        newGoalCostume = nil
        restMilo()
    }

    // MARK: Loading

    /// Loads run one at a time. A call that arrives while one is running waits for it and for one more pass started
    /// after it, so it sees what changed since; any number of such calls share that one pass. Before this, every
    /// trigger (an observer tick, a check-in, coming back to the app, a tab switch) ran its own full load at the same
    /// time as the others, and an older pass could finish last and put back what it read before the newest change.
    /// A call during the very first load still returns at once, as it always did.
    public func load() async {
        if case .loading = state {
            return
        }
        if isLoadRunning {
            loadsAgain = true
            await withCheckedContinuation { loadWaiters.append($0) }
            return
        }
        isLoadRunning = true
        repeat {
            loadsAgain = false
            await performLoad()
        } while loadsAgain
        isLoadRunning = false
        let waiters = loadWaiters
        loadWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func performLoad() async {
        if case .idle = state {
            state = .loading
        }
        // The layout lives on the device and doesn't depend on the goals: read it first, so a goals
        // fetch that fails or is slow never shows the sections the person hid.
        let layout = await DashboardService(dependencies: dependencies).configuration()
        if !isLayoutKnown {
            self.layout = layout
            isLayoutKnown = true
        }
        do {
            let now = dependencies.dateProvider.now()
            let goals = try await dependencies.goals.goals(ownedBy: dependencies.currentUserID)
            let dashboard = DashboardService(dependencies: dependencies)
            let chosen = await dashboard.modules(goals: goals)
            // Pull in anything automatic sources have seen since last time, including readings a
            // dashboard module shows without a goal behind it. Idempotent and quiet: sources that
            // aren't connected are simply skipped.
            // Group commitment days are sent after first paint (`startGroupSync`), never awaited here: a slow
            // or hung server must not hold Today back.
            await TrackingCoordinator(dependencies: dependencies).sync(
                alsoReading: Set(chosen.compactMap(\.kind.healthSource)), skipIfSyncedWithin: 120, sendingGroupDays: false
            )
            // Step goals made before a source could be chosen keep the original Health step sync.
            if let activity = dependencies.activity {
                await StepSync(tracking: activity, goals: dependencies.goals).sync(userID: dependencies.currentUserID, now: now)
            }
            let rewards = await rewardCenter.refresh()
            costumeCelebration = rewards.pendingCelebrations.first
            var items: [GoalProgressItem] = []
            var snapshots: [ProgressSnapshot] = []
            var entryDates: [Date] = []
            var entriesByGoal: [GoalID: [ProgressEntry]] = [:]
            let commitments = CommitmentService(dependencies: dependencies)
            var completedNow: Set<GoalID> = []
            for goal in goals {
                let entries = try await dependencies.goals.entries(for: goal.id)
                let snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)
                snapshots.append(snapshot)
                entryDates.append(contentsOf: entries.map(\.recordedAt))
                entriesByGoal[goal.id] = entries
                let status = commitments.calendar.status(for: goal, entries: entries, asOf: now)
                items.append(GoalProgressItem(goal: goal, snapshot: snapshot, commitment: status))
                // A period that reached its target is recorded once, however the progress arrived
                // (a tap, an import, a restore). Only a period recorded just now is news.
                // What a load finds complete arrived without a tap (an import, another device's restore): announce it.
                if await commitments.settle(goal, entries: entries, announce: true).contains(where: { $0.periodKey == status.period.key }) {
                    completedNow.insert(goal.id)
                }
            }
            newlyCompleted = completedNow
            // An outcome is measured by its commitments: it leaves the list of things to check in and the
            // day's numbers, and is shown with how its commitments are going instead.
            let objectiveIDs = Goal.objectiveIDs(in: goals)
            let objectiveProgress = goals.filter { objectiveIDs.contains($0.id) }.map { goal in
                let asked = items.filter { $0.goal.objectiveID == goal.id && !$0.isResting }
                return ObjectiveProgress(goal: goal, done: asked.filter(\.snapshot.isComplete).count, total: asked.count)
            }
            items.removeAll { objectiveIDs.contains($0.goal.id) }
            self.goals = goals
            // Which automatic sources can't bring readings, so "InIt is tracking the rest" is only said when true.
            let coordinator = TrackingCoordinator(dependencies: dependencies)
            var unavailable: [TrackingSourceID] = []
            for source in Set(goals.compactMap { TrackingPolicy(for: $0).source }).sorted(by: { $0.rawValue < $1.rawValue })
                where source != .focusTimer {
                if await coordinator.status(for: source)?.canDeliver != true {
                    unavailable.append(source)
                }
            }
            unavailableSources = unavailable
            self.entriesByGoal = entriesByGoal
            // Today's reminder for something already done is taken back, and the days ahead are kept planned.
            await GoalReminderService(dependencies: dependencies).refresh(goals, entries: entriesByGoal)
            items.sort { lhs, rhs in
                if lhs.snapshot.isComplete != rhs.snapshot.isComplete {
                    return !lhs.snapshot.isComplete
                }
                if lhs.goal.target.cadence.isRecurring != rhs.goal.target.cadence.isRecurring {
                    return lhs.goal.target.cadence.isRecurring
                }
                return lhs.goal.createdAt < rhs.goal.createdAt
            }
            // Goals the person put first lead each group; the rest keep the order above.
            items = layout.prioritized(items) { $0.goal.id }
            totalEntries = entryDates.count
            week = Self.week(containing: weekAnchor ?? now, today: now, entryDates: entryDates, calendar: dependencies.engine.calendar)
            // The day's numbers are about what is asked today: a goal on a rest day is neither done nor to go.
            summary = Self.summary(
                of: items.filter { !$0.isResting },
                week: Self.week(containing: now, entryDates: entryDates, calendar: dependencies.engine.calendar)
            )
            dayPlan = selectedDay.map { plan(for: $0, now: now) } ?? []
            let states = await dashboard.states(for: chosen, items: items)
            // Layout, tiles and goals change together, so Today never shows a new layout with old tiles.
            self.layout = layout
            modules = states
            objectives = objectiveProgress
            state = .loaded(items)
            loadCount += 1
            startGroupSync()
            if reaction == nil {
                restMilo()
            }
            if firstName == nil, let profile = try? await dependencies.profiles.profile(for: dependencies.currentUserID) {
                firstName = MiloInteractionEngine.firstName(from: profile.displayName)
            }
            refreshCheckIn(items: items, now: now)
            let suggestions = await (try? dependencies.milo.suggestions(for: goals, snapshots: snapshots)) ?? []
            encouragement = suggestions.first.map { "\($0.headline). \($0.body)" }
            // New unlocks are celebrated by the app-wide AchievementCelebrationCoordinator (queued, and
            // held back while a focus session or an editor is open), not by a card on this screen.
            let achievements = await AchievementCenter(dependencies: dependencies).refresh()
            // Milo's reactions to real events (a finished commitment, a milestone, a new badge or item,
            // a welcome back) were posted by the publisher and centers; Today only shows the oldest one.
            celebrationLog.info(
                "today load completedNow=\(completedNow.count) held=\(self.holdsReactionFeed) showing=\(self.reaction != nil)"
            )
            if !holdsReactionFeed, reaction == nil, completedNow.count > 1 {
                // Several commitments finished at once (an Apple Health sync, opening the app in the
                // evening): one celebration for all of them, not one per load until the queue drains.
                await dependencies.miloReactions.discard(keyPrefix: "complete:")
                react(Self.severalCompleted(completedNow.count, everything: open.isEmpty))
            } else if !holdsReactionFeed, reaction == nil, let posted = await dependencies.miloReactions.take(where: Self.isSpokenOnToday) {
                react(posted.reaction)
            }
            circleMoments = await loadCircleMoments(now: now)
            contributions = await CollectiveService(dependencies: dependencies).contributions()
            recentLog = await Array(ActivityLogService(dependencies: dependencies)
                .items(goals: goals, entries: entriesByGoal, earned: achievements.earned, now: now).prefix(5))
            let unread = await dependencies.notificationBook.book(for: dependencies.currentUserID).unreadCount
            hasNotifications = await NotificationsViewModel.needsAttention(
                NotificationsViewModel.items(dependencies: dependencies), unread: unread
            )
            await loadFriendsRightNow(now: now)
            // Today's progress reaches the challenges with friends the person has joined, once per entry.
            await GroupChallengeSync(dependencies: dependencies).sync()
        } catch {
            self.layout = layout
            state = .failed(message: "Couldn't load your goals. Check your connection and try again.")
        }
    }

    /// Sends group commitment days in the background: one at a time, cancellable, never part of the load. When it has
    /// sent something, `groupSyncCount` changes so the group section refreshes.
    public func startGroupSync() {
        guard groupSyncTask == nil else { return }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        groupSyncTask = Task { [weak self] in
            let report = await coordinator.sendGroupContributions(ignoringBackoff: false, window: 120)
            guard !Task.isCancelled else { return }
            await self?.groupSyncFinished(sent: report.sent)
        }
    }

    private func groupSyncFinished(sent: Int) {
        groupSyncTask = nil
        if sent > 0 {
            groupSyncCount += 1
            let viewer = dependencies.currentUserID
            let dependencies = dependencies
            Task { await CircleAchievementCenter.noteContribution(by: viewer, in: dependencies) }
        }
    }

    /// Stops a group sync that is still waiting on the network (Today left the screen).
    public func cancelGroupSync() {
        groupSyncTask?.cancel()
        groupSyncTask = nil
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
        week(containing: now, today: now, entryDates: entryDates, calendar: calendar)
    }

    /// The seven days of the week `anchor` falls in. `today` is marked wherever it is, so an
    /// earlier or later week shows no day as today.
    static func week(containing anchor: Date, today now: Date, entryDates: [Date], calendar: Calendar) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let start = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? calendar.startOfDay(for: anchor)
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

    /// How often the shared parts of Today (circle moments, group totals, friends right now) refresh while the app is
    /// in front, so friends' progress appears without reopening the app.
    public static let sharedRefreshInterval: Duration = .seconds(60)

    /// Whether Today is the tab in front. Set by the tab shell; a screen nobody is looking at isn't refreshed on a timer,
    /// because coming back to the tab loads it in full anyway.
    @ObservationIgnored public var isInFront = true

    /// Only what other people change: no reconciliation, no celebrations, no reminders. Cheap enough to run on a timer.
    public func refreshShared() async {
        guard case .loaded = state, isInFront else { return }
        let now = dependencies.dateProvider.now()
        circleMoments = await loadCircleMoments(now: now)
        contributions = await CollectiveService(dependencies: dependencies).contributions()
        await loadFriendsRightNow(now: now)
    }

    // MARK: Friends right now

    private func loadFriendsRightNow(now: Date) async {
        let me = dependencies.currentUserID
        let rooms = await (try? dependencies.focusRooms.rooms(visibleTo: me, now: now)) ?? []
        ongoingFocus = rooms.first { $0.isOpen && $0.participation(of: me).map { $0.state != .left } == true }
        joinableFocus = Array(rooms.filter { $0.isOpen && $0.participation(of: me) == nil && $0.room.hostID != me }.prefix(3))
        guard let friends = dependencies.friends, let presence = friends as? any FriendPresenceProviding else {
            activeFriends = []
            return
        }
        let connections = await (try? friends.connections(viewer: me)) ?? []
        let statuses = await (try? presence.presence(viewer: me)) ?? []
        let byID = Dictionary(statuses.map { ($0.userID, $0.status) }, uniquingKeysWith: { first, _ in first })
        let hidden = await dependencies.blocks.hidden(from: me)
        activeFriends = connections
            .filter { $0.status == .friends && !hidden.contains($0.person.id) }
            .compactMap { connection in
                guard let status = byID[connection.person.id], status == .online || status == .focusing else { return nil }
                return ActiveFriend(profile: connection.person, presence: status)
            }
            .sorted {
                ($0.presence == .focusing ? 0 : 1, $0.profile.displayName) < ($1.presence == .focusing ? 0 : 1, $1.profile.displayName)
            }
    }

    // MARK: Check-ins

    /// +1 / done for count and completion goals, straight from the row.
    ///
    /// A yes/no goal that is already answered for the period, or resting today, is left alone:
    /// the tap is taken as handled, nothing is written, and the row already says why.
    ///
    /// Taps that arrive while one for the same goal is still saving are absorbed: the person pressed
    /// once, the screen was slow. A goal InIt tracks by itself takes no tap at all, and a goal that is
    /// already complete for its period isn't offered an ordinary check-in again.
    public func quickCheckIn(_ goal: Goal) async -> Bool {
        let policy = TrackingPolicy(for: goal)
        guard policy.allowsManualCheckIn, !policy.isAutomatic || policy.input == .tap, !checkingIn.contains(goal.id) else { return true }
        checkingIn.insert(goal.id)
        defer { checkingIn.remove(goal.id) }
        let commitments = CommitmentService(dependencies: dependencies)
        let now = dependencies.dateProvider.now()
        if let status = items.first(where: { $0.goal.id == goal.id })?.commitment, status.isComplete, status.period.contains(now) {
            return true
        }
        guard let entry = CheckInViewModel.quickEntry(for: goal, now: now, calendar: commitments.calendar)
        else { return false }
        do {
            let logged = try await commitments.log(entry, for: goal)
            lastQuickCheckIn = goal.id
            await progressRecorded(on: goal, completedPeriod: logged.completedAPeriod)
            return true
        } catch is CommitmentError {
            await load()
            return true
        } catch {
            return false
        }
    }

    /// Goals with a quick check-in still saving.
    private var checkingIn: Set<GoalID> = []

    // MARK: Days

    /// Shows another day's commitments in place of today's. Passing today, or `nil`, goes back.
    public func select(_ date: Date?) {
        let calendar = dependencies.engine.calendar
        let now = dependencies.dateProvider.now()
        if let date, !calendar.isDate(date, inSameDayAs: now) {
            selectedDay = calendar.startOfDay(for: date)
            dayPlan = plan(for: date, now: now)
        } else {
            selectedDay = nil
            dayPlan = []
        }
    }

    /// Moves the week strip back or forward by whole weeks. Zero returns to the current week and to today.
    public func shiftWeek(by weeks: Int) {
        let calendar = dependencies.engine.calendar
        let now = dependencies.dateProvider.now()
        if weeks == 0 {
            weekAnchor = nil
            select(nil)
        } else {
            let from = weekAnchor ?? now
            let moved = calendar.date(byAdding: .weekOfYear, value: weeks, to: from) ?? from
            weekAnchor = calendar.isDate(moved, equalTo: now, toGranularity: .weekOfYear) ? nil : moved
        }
        let dates = entriesByGoal.values.flatMap { $0.map(\.recordedAt) }
        week = Self.week(containing: weekAnchor ?? now, today: now, entryDates: dates, calendar: calendar)
    }

    /// True while the strip shows the week today is in.
    public var isShowingCurrentWeek: Bool {
        weekAnchor == nil
    }

    /// "Sunday, November 29" for the picked day.
    public var selectedDayTitle: String? {
        selectedDay?.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// Every goal that had a commitment, a rest day or any activity on `date`.
    private func plan(for date: Date, now: Date) -> [DayCommitment] {
        let calendar = dependencies.engine.commitments
        // Midday, so a goal counted in another time zone is asked about the same calendar date.
        let deviceCalendar = dependencies.engine.calendar
        let moment = deviceCalendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        return goals.compactMap { goal in
            guard let day = calendar.day(for: goal, entries: entriesByGoal[goal.id] ?? [], on: moment, asOf: now) else { return nil }
            switch day.state {
            case .outside, .quiet: return nil
            case .completed, .partial, .rest, .missed, .upcoming, .open: return DayCommitment(goal: goal, day: day)
            }
        }
    }

    public func goalCreated(_ goal: Goal) async {
        await load()
        guard await rewardCenter.claimCreationCelebration(for: goal) else { return }
        let costume = await rewardCenter.progress(for: goal)
        newGoalCostume = costume?.isUnlocked == false ? costume : nil
        react(MiloReaction(line: "Goal set! Let's get to it.", cue: .celebrating, haptic: .light))
    }

    public func acknowledgeCostume() async {
        guard let costumeCelebration else { return }
        await rewardCenter.markCelebrated(costumeCelebration)
        self.costumeCelebration = await rewardCenter.current().pendingCelebrations.first
    }

    /// Reloads after progress was recorded anywhere (a row, the check-in sheet, a timer) and lets
    /// Milo react to what actually changed.
    /// - Parameter completedPeriod: the write that just happened recorded the period as complete
    ///   (`CommitmentService.Logged`). That record is written once per period, so this is true once,
    ///   and it is what Milo celebrates. Without it the load below would find the period already
    ///   recorded and the finish would go uncelebrated.
    public func progressRecorded(on goal: Goal, completedPeriod: Bool = false) async {
        let wasComplete = items.first { $0.goal.id == goal.id }?.snapshot.isComplete ?? false
        let hadEntries = totalEntries
        holdsReactionFeed = true
        await load()
        holdsReactionFeed = false
        guard let item = items.first(where: { $0.goal.id == goal.id }) else { return }
        // Completing is celebrated when the period is recorded as complete, which happens once.
        // Removing an entry and logging it again shows the goal as done without a second cheer.
        let completed = !wasComplete && item.snapshot.isComplete && (completedPeriod || newlyCompleted.contains(goal.id))
        celebrationLog.info(
            "check-in wasComplete=\(wasComplete) isComplete=\(item.snapshot.isComplete) recordedPeriod=\(completedPeriod) celebrate=\(completed)"
        )
        let checkIn = MiloMoments.checkIn(.init(
            isFirstEver: hadEntries == 0 && totalEntries > 0,
            completedGoal: completed,
            completedEverything: completed && open.isEmpty,
            goalTitle: goal.title
        ))
        if completed || hadEntries == 0 {
            // The check-in line already celebrates this finish; the feed's duplicate is dropped.
            await dependencies.miloReactions.discard(keyPrefix: "complete:")
            react(checkIn)
        } else if let posted = await dependencies.miloReactions.take(where: Self.isSpokenOnToday) {
            // A progress milestone, a new badge or a new item says more than "every bit counts".
            react(posted.reaction)
        } else {
            react(checkIn)
        }
    }

    static func severalCompleted(_ count: Int, everything: Bool) -> MiloReaction {
        let line = everything ? MiloMoments
            .checkIn(.init(isFirstEver: false, completedGoal: true, completedEverything: true, goalTitle: "")).line
            : "\(count) goals done at once. Look at you."
        return MiloReaction(line: line, cue: .celebrating, haptic: .success, flourish: .confetti)
    }

    public static func canQuickCheckIn(_ goal: Goal) -> Bool {
        switch goal.target.metric {
        case .count, .completion: true
        case .duration, .quantity: false
        }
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
