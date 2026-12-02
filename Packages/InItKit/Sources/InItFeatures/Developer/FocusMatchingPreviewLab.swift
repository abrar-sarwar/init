#if DEBUG
    import InItCore
    import InItDesignSystem
    import InItFixtures
    import SwiftUI

    /// A clock the previews move by hand, so a session can be shown a few minutes in, or in its break, every time.
    final class PreviewFocusTime: FocusTimeSource, @unchecked Sendable {
        private let lock = NSLock()
        private var wall = DevelopmentFixtures.referenceDate
        private var mono: TimeInterval = 50_000

        func sample() -> ClockAnchor {
            lock.withLock { ClockAnchor(wall: wall, mono: mono) }
        }

        func advance(minutes: Double) {
            lock.withLock {
                wall = wall.addingTimeInterval(minutes * 60)
                mono += minutes * 60
            }
        }
    }

    /// Sample people, sessions and rooms for the Focus and matching previews. Everything is in memory and labelled as a sample:
    /// nothing here reads or writes real accounts, goals, rooms or history.
    @MainActor
    enum FocusPreviewKit {
        static let me = DevelopmentFixtures.currentUserID
        /// The four sample people from the starter communities, plus one more so a room can hold five.
        static var friends: [UserProfile] {
            var fifth = UserProfile(
                id: UserID(UUID(uuidString: "00000000-0000-4000-8000-000000000006")!), handle: "noor.reads", displayName: "Noor (sample)",
                interests: [.reading], onboardingCompletedAt: DevelopmentFixtures.referenceDate
            )
            fifth.miloAppearance = MiloAppearance(colorID: "mint", accessoryID: "glasses")
            return DevelopmentFixtures.sampleProfiles + [fifth]
        }

        static func baseDependencies(
            time: PreviewFocusTime,
            ledger: FocusLedger? = nil,
            withHistory: Bool = true
        ) async -> AppDependencies {
            var deps = AppDependencies.preview
            deps.focusTime = time
            deps.focusSessionStore = InMemoryActiveFocusSessionStore()
            deps.focusHistory = InMemoryFocusHistory(withHistory ? history(now: DevelopmentFixtures.referenceDate) : [])
            deps.focusRooms = ledger ?? FocusLedger { _, _ in FocusLedger.Access(isFriend: true, isCircleMember: true, isBlocked: false) }
            deps.friends = PreviewFriends()
            let study = Goal(
                ownerID: me, title: "Study for finals", category: .education,
                target: GoalTarget(metric: .duration, value: 7200, cadence: .daily), matchingConsent: .allowed
            )
            deps.goals = InMemoryGoalRepository(goals: [study])
            return deps
        }

        /// Twelve sessions over the last week, some of them shared.
        static func history(now: Date) -> [FocusSessionRecord] {
            let calendar = Calendar.current
            let ids = friends.map(\.id)
            let spec: [(day: Int, hour: Int, minutes: Int, env: FocusEnvironment, with: [Int])] = [
                (0, 21, 50, .rainyWindow, [0, 1]), (0, 9, 25, .cozyStudy, []), (1, 20, 90, .nightStudy, [1]), (
                    2,
                    21,
                    50,
                    .rainyWindow,
                    [0]
                ),
                (2, 10, 25, .cozyStudy, []), (3, 22, 45, .rainyWindow, []), (4, 21, 60, .rainyWindow, [0, 2]), (5, 14, 30, .matchaCafe, []),
                (5, 21, 50, .rainyWindow, [0]), (6, 20, 40, .cozyStudy, [1]), (1, 9, 25, .cozyStudy, []), (3, 9, 25, .cozyStudy, []),
            ]
            return spec.map { item in
                let start = calendar.startOfDay(for: now).addingTimeInterval(-Double(item.day) * 86_400 + Double(item.hour) * 3600)
                return FocusSessionRecord(
                    ownerID: me, kind: .quick, startedAt: start, endedAt: start.addingTimeInterval(Double(item.minutes) * 60),
                    focusedSeconds: Double(item.minutes) * 60, environment: item.env, companions: item.with.map { ids[$0] },
                    togetherSeconds: item.with.isEmpty ? 0 : Double(item.minutes) * 45, completedPlan: true
                )
            }
        }

        static func solo(plan: FocusPlan, elapsedMinutes: Double, environment: FocusEnvironment) async -> FocusSessionController {
            let time = PreviewFocusTime()
            let deps = await baseDependencies(time: time)
            let controller = FocusSessionController(dependencies: deps)
            await controller.load()
            controller.plan = plan
            controller.environment = environment
            controller.note = "Study for finals"
            await controller.start()
            time.advance(minutes: elapsedMinutes)
            await controller.refresh()
            return controller
        }

        /// A room of `friends` people (the viewer last), started `elapsed` minutes ago.
        static func room(
            friendCount: Int,
            plan: FocusPlan,
            elapsedMinutes: Double,
            environment: FocusEnvironment
        ) async -> FocusSessionController {
            let time = PreviewFocusTime()
            let ledger = FocusLedger { _, _ in FocusLedger.Access(isFriend: true, isCircleMember: true, isBlocked: false) }
            var deps = await baseDependencies(time: time, ledger: ledger)
            let people = Array(friends.prefix(max(1, friendCount)))
            let host = people[0]
            let wall = time.sample().wall
            let hostRoom = FocusRoom(
                hostID: host.id, title: "Late Night Lock In", access: .friends, startsAt: wall,
                plannedSeconds: plan.plannedFocusSeconds ?? plan.totalSeconds, pomodoro: plan.roomRhythm, createdAt: wall
            )
            _ = try? await ledger.open(hostRoom, intent: FocusIntent(sharedNote: "Chem notes"), viewer: host.id, now: wall)
            for (index, person) in people.dropFirst().enumerated() {
                _ = try? await ledger.join(
                    hostRoom.id,
                    intent: FocusIntent(sharedNote: nil),
                    viewer: person.id,
                    eventID: UUID(),
                    now: wall.addingTimeInterval(Double(index + 1) * 60)
                )
            }
            time.advance(minutes: elapsedMinutes)
            deps.profiles = InMemoryProfileRepository(profiles: [DevelopmentFixtures.currentProfile] + friends)
            let controller = FocusSessionController(dependencies: deps)
            await controller.load()
            controller.environment = environment
            if let summary = controller.joinable.first {
                await controller.join(summary)
            }
            await controller.refresh()
            await controller.refreshRoom()
            return controller
        }

        static func completion() -> FocusSessionController.Completion {
            let start = DevelopmentFixtures.referenceDate.addingTimeInterval(-3000)
            let record = FocusSessionRecord(
                ownerID: me, kind: .shared, startedAt: start, endedAt: DevelopmentFixtures.referenceDate, focusedSeconds: 3000,
                breakSeconds: 300, environment: .rainyWindow, companions: Array(friends.prefix(2).map(\.id)), togetherSeconds: 2700,
                completedPlan: true
            )
            let goal = Goal(
                ownerID: me,
                title: "Study for finals",
                category: .education,
                target: GoalTarget(metric: .duration, value: 7200, cadence: .daily)
            )
            let status = CommitmentStatus(
                goalID: goal.id, period: CommitmentPeriod(
                    kind: .day,
                    key: "d:2027-01-15",
                    start: start,
                    end: start.addingTimeInterval(86_400)
                ), state: .partial,
                accumulated: 4500, target: 7200, isBinary: false, completedAt: nil, nextCommitment: nil
            )
            let unlock = AchievementUnlock(
                achievementID: .focusTogether,
                unlockedAt: DevelopmentFixtures.referenceDate,
                definitionVersion: 1,
                visibility: .friends
            )
            return FocusSessionController.Completion(
                record: record, goal: goal, goalStatus: status, roomSeconds: 9000, participantCount: 3, endedEarly: false,
                unlocked: [unlock], wasTooShort: false
            )
        }

        // MARK: Matching

        static func matching() async -> (deps: AppDependencies, goal: Goal, matches: [GoalMatch]) {
            let discovery = InMemoryGoalDiscovery()
            var deps = AppDependencies.preview
            deps.goalDiscovery = discovery
            deps.matchDismissals = InMemoryMatchDismissalStore()
            deps.groupCommitments = InMemoryGroupCommitmentRepository()
            let goal = Goal(
                ownerID: me, title: "Start running", category: .fitness, target: GoalTarget(
                    metric: .completion,
                    value: 3,
                    cadence: .weekly
                ),
                matchingConsent: .allowed
            )
            deps.goals = InMemoryGoalRepository(goals: [goal])
            let theirs: [(Int, String, GoalTarget)] = [
                (0, "Run three times a week", GoalTarget(metric: .completion, value: 3, cadence: .weekly)),
                (2, "Run my first 5K", GoalTarget(metric: .quantity(unitLabel: "km"), value: 5, cadence: .total(deadline: nil))),
            ]
            for (index, title, target) in theirs {
                let person = friends[index]
                await discovery.addFriendship(me, person.id)
                let g = Goal(ownerID: person.id, title: title, category: .fitness, target: target, matchingConsent: .allowed)
                if let signal = DiscoverabilityPolicy
                    .signal(for: g, now: DevelopmentFixtures.referenceDate) {
                    await discovery.publish(signal)
                }
            }
            if let mine = DiscoverabilityPolicy.signal(for: goal, now: DevelopmentFixtures.referenceDate) {
                await discovery.publish(mine)
            }
            let matches = await GoalMatchingService(dependencies: deps).matches(for: goal)
            return (deps, goal, matches)
        }

        static func commonGround() async -> (deps: AppDependencies, circle: InItCore.Circle) {
            let discovery = InMemoryGoalDiscovery()
            var deps = AppDependencies.preview
            deps.goalDiscovery = discovery
            deps.groupCommitments = InMemoryGroupCommitmentRepository()
            let circle = InItCore.Circle(name: "Finals Crew", ownerID: me, memberCount: 7)
            let members = friends.map(\.id)
            await discovery.addCircle(circle.id, members: members + [me])
            let specs: [(Int, String, GoalCategory)] = [
                (0, "Run three times a week", .fitness), (1, "Go to the gym", .fitness), (2, "Study for finals", .education),
                (3, "Study two hours daily", .education), (4, "Learn Python", .programming),
            ]
            for (index, title, category) in specs {
                let g = Goal(
                    ownerID: members[index], title: title, category: category,
                    target: GoalTarget(metric: .completion, value: 3, cadence: .weekly), matchingConsent: .allowed
                )
                if let signal = DiscoverabilityPolicy
                    .signal(for: g, now: DevelopmentFixtures.referenceDate) {
                    await discovery.publish(signal)
                }
            }
            let mine = Goal(
                ownerID: me,
                title: "Learn Swift",
                category: .programming,
                target: GoalTarget(metric: .completion, value: 4, cadence: .weekly),
                matchingConsent: .allowed
            )
            deps.goals = InMemoryGoalRepository(goals: [mine])
            if let signal = DiscoverabilityPolicy
                .signal(for: mine, now: DevelopmentFixtures.referenceDate) {
                await discovery.publish(signal)
            }
            return (deps, circle)
        }
    }

    struct PreviewFriends: FriendRepository {
        func search(handle _: String, viewer _: UserID) async throws -> [FriendProfile] {
            []
        }

        func connections(viewer _: UserID) async throws -> [FriendConnection] {
            []
        }

        func apply(_: FriendshipAction, to _: UserID, viewer _: UserID) async throws {}
    }

    @MainActor
    struct FocusMatchingPreviewLab: View {
        @State private var route: Route?
        @Environment(\.colors) private var colors

        enum Route: String, Identifiable, CaseIterable {
            case goalMatch
            case invitation
            case circleGround
            case todayFocus
            case focusHome
            case activeSolo
            case environments
            case multiplayer
            case breakScreen
            case completion
            case analytics
            var id: String {
                rawValue
            }

            var title: String {
                switch self {
                case .goalMatch: "Goal match discovery"
                case .invitation: "Shared commitment invitation"
                case .circleGround: "Circle: things we have in common"
                case .todayFocus: "Today card: tap to enter Focus"
                case .focusHome: "Focus Home"
                case .activeSolo: "Active solo focus"
                case .environments: "Environment selection"
                case .multiplayer: "Multiplayer focus room"
                case .breakScreen: "Break screen"
                case .completion: "Session completion"
                case .analytics: "Focus analytics"
                }
            }
        }

        var body: some View {
            List {
                Section {
                    ForEach(Route.allCases) { item in
                        Button(item.title) { route = item }.accessibilityIdentifier("developer.focuslab.\(item.rawValue)")
                    }
                } footer: {
                    Text("Sample people and sample time on throw-away in-memory data. Nothing here touches your account, rooms or history.")
                }
            }
            .navigationTitle("Focus and matching")
            .fullScreenCoverOrSheet(isPresented: Binding(get: { route != nil }, set: {
                if !$0 {
                    route = nil
                }
            })) {
                if let route {
                    PreviewHost(route: route) { self.route = nil }
                }
            }
        }
    }

    @MainActor
    private struct PreviewHost: View {
        let route: FocusMatchingPreviewLab.Route
        let exit: () -> Void
        @State private var content: AnyView?
        @Environment(\.colors) private var colors

        var body: some View {
            VStack(spacing: 0) {
                Group {
                    if let content {
                        content
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                HStack {
                    Text("Preview · sample data").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    Spacer()
                    Button("Exit Preview", action: exit).font(Typography.caption.weight(.bold))
                        .accessibilityIdentifier("developer.preview.exit")
                }
                .padding(.horizontal, Spacing.screenMargin).padding(.vertical, Spacing.xs)
                .background(colors.surfaceTinted)
            }
            .task { content = await build() }
        }

        private func build() async -> AnyView {
            switch route {
            case .goalMatch:
                let m = await FocusPreviewKit.matching()
                return AnyView(GoalMatchDiscoveryView(viewModel: GoalMatchDiscoveryViewModel(
                    goal: m.goal,
                    matches: m.matches,
                    dependencies: m.deps
                )).environment(\.dependenciesForPreview, m.deps))
            case .invitation:
                let m = await FocusPreviewKit.matching()
                let model = GoalMatchDiscoveryViewModel(goal: m.goal, matches: m.matches, dependencies: m.deps)
                await model.load()
                model.skipToEnd()
                return AnyView(SharedCommitmentEditorView(viewModel: model))
            case .circleGround:
                let c = await FocusPreviewKit.commonGround()
                return AnyView(ScrollView { CircleCommonGroundSection(circle: c.circle, dependencies: c.deps).padding(Spacing.screenMargin)
                })
            case .todayFocus:
                let ledgerDeps = await FocusPreviewKit.baseDependencies(time: PreviewFocusTime())
                return AnyView(TodayFocusPreview(dependencies: ledgerDeps))
            case .focusHome:
                let c = await FocusPreviewKit.room(friendCount: 3, plan: .shared(minutes: 50), elapsedMinutes: 6, environment: .cozyStudy)
                // The viewer hasn't joined: show the home with a friend's room open.
                let time = PreviewFocusTime()
                let ledgerDeps = await FocusPreviewKit.baseDependencies(time: time)
                _ = c
                let home = FocusSessionController(dependencies: ledgerDeps)
                return AnyView(FocusHomeView(controller: home, dependencies: ledgerDeps, suggestions: [FocusSuggestion(
                    id: "s", headline: "Two friends are working on studying too.", detail: "Start a 50-minute studying session together?",
                    actionTitle: "Set up a room", plan: .shared(minutes: 50), roomTitle: "Studying session"
                )], friends: previewLobbyFriends))
            case .activeSolo:
                let c = await FocusPreviewKit.solo(plan: .quick(minutes: 25), elapsedMinutes: 8, environment: .cozyStudy)
                return AnyView(FocusSessionView(controller: c) {})
            case .environments:
                return AnyView(FocusEnvironmentPicker(
                    selection: .constant(.rainyWindow),
                    unlocked: [.cozyStudy, .rainyWindow, .minimal, .matchaCafe]
                ))
            case .multiplayer:
                let c = await FocusPreviewKit.room(friendCount: 4, plan: .shared(minutes: 50), elapsedMinutes: 14, environment: .nightStudy)
                return AnyView(FocusSessionView(controller: c) {})
            case .breakScreen:
                let c = await FocusPreviewKit.room(
                    friendCount: 3,
                    plan: .pomodoro(focusMinutes: 25, breakMinutes: 5, cycles: 4),
                    elapsedMinutes: 27,
                    environment: .matchaCafe
                )
                return AnyView(FocusSessionView(controller: c) {})
            case .completion:
                return AnyView(FocusCompletionView(completion: FocusPreviewKit.completion(), done: {}, another: {}))
            case .analytics:
                let stats = FocusStatsBuilder.stats(
                    from: FocusPreviewKit.history(now: DevelopmentFixtures.referenceDate),
                    now: DevelopmentFixtures.referenceDate
                )
                return AnyView(FocusStatsView(stats: stats, dependencies: .preview))
            }
        }
    }

    private struct DependenciesKey: EnvironmentKey {
        static let defaultValue: AppDependencies? = nil
    }

    extension EnvironmentValues {
        var dependenciesForPreview: AppDependencies? {
            get { self[DependenciesKey.self] }
            set { self[DependenciesKey.self] = newValue }
        }
    }
#endif

/// Today's Focus card with sample friends; tapping it opens the Focus place, the way it does on Today.
@MainActor
private struct TodayFocusPreview: View {
    let dependencies: AppDependencies
    @State private var open = false
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Today").font(Typography.hero).foregroundStyle(colors.textPrimary)
            FocusEntryButton(
                friends: previewLobbyFriends, hasRoomToJoin: true, isRunning: false,
                environment: .cozyStudy, onOpen: { open = true }
            )
            Spacer()
        }
        .padding(Spacing.screenMargin)
        .background(colors.background)
        .accessibilityIdentifier("screen.todayFocus")
        .fullScreenCoverOrSheet(isPresented: $open) {
            FocusHomeView(
                controller: FocusSessionController(dependencies: dependencies), dependencies: dependencies,
                friends: previewLobbyFriends
            )
        }
    }
}

/// Sample people for the Focus place: two focusing, one around.
private let previewLobbyFriends: [FocusLobbyFriend] = [
    FocusLobbyFriend(id: UserID(), name: "Maya Chen", isFocusing: true),
    FocusLobbyFriend(id: UserID(), name: "Sam Ortiz", isFocusing: true),
    FocusLobbyFriend(id: UserID(), name: "Priya Nair", isFocusing: false)
]
