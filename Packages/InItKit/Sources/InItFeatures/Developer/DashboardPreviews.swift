#if DEBUG
    import Foundation
    import InItCore
    import InItFixtures

    /// Today as a few different people would see it. Every scenario is a disposable account on
    /// in-memory stores: nothing here can read or change the signed-in account.
    enum TodayPreviewScenario: String, CaseIterable, Identifiable {
        case empty = "Empty Today"
        case typical = "Typical day"
        case fitness = "Fitness dashboard"
        case nutrition = "Nutrition dashboard"
        case academic = "Academic dashboard"
        case multipleGoals = "Multiple goals"
        case costumeDay29 = "Costume: day 29 of 30"
        case costumeUnlock = "Costume unlock"
        case missingData = "Missing tracking data"

        var id: Self {
            self
        }
    }

    /// One circle in different shapes: how many people, how far the garden has grown, how the week is going.
    enum CirclePreviewScenario: String, CaseIterable, Identifiable {
        case oneMember = "Circle with one member"
        case fiveMembers = "Circle with five members"
        case large = "Large circle"
        case seed = "Garden: seed"
        case sprout = "Garden: sprout"
        case vine = "Garden: growing vine"
        case pod = "Garden: shared pod"
        case garden = "Garden: flowering garden"
        case partial = "Partial shared goal"
        case completed = "Completed shared goal"

        var id: Self {
            self
        }

        /// Members besides the viewer.
        var otherMembers: Int {
            switch self {
            case .oneMember: 0
            case .large: 29
            default: 4
            }
        }

        /// Finished weeks the garden starts with.
        var finishedWeeks: Int {
            switch self {
            case .sprout: CircleGrowthStage.sprout.threshold + 1
            case .vine: CircleGrowthStage.vine.threshold + 3
            case .pod, .completed, .large: CircleGrowthStage.pod.threshold + 4
            case .garden: CircleGrowthStage.garden.threshold + 6
            case .fiveMembers, .partial: CircleGrowthStage.vine.threshold
            case .oneMember, .seed: 0
            }
        }

        /// How many of the people taking part have finished their week.
        func finished(of participants: Int) -> Int {
            switch self {
            case .completed: participants
            case .seed, .oneMember: 0
            default: participants / 2
            }
        }
    }

    /// A circle's stores for a preview: its own membership book, so real circles are never touched.
    actor PreviewCircles: CircleManaging {
        private var circles: [CircleID: InItCore.Circle] = [:]
        private var members: [CircleID: [(UserID, CircleMembershipRole)]] = [:]

        func add(_ circle: InItCore.Circle, members list: [(UserID, CircleMembershipRole)]) {
            var stored = circle
            stored.memberCount = list.count
            circles[circle.id] = stored
            members[circle.id] = list
        }

        func circles(containing userID: UserID) async throws -> [InItCore.Circle] {
            circles.values.filter { circle in members[circle.id]?.contains { $0.0 == userID } == true }
        }

        func discoverableCircles() async throws -> [InItCore.Circle] {
            []
        }

        func circle(id: CircleID) async throws -> InItCore.Circle {
            guard let circle = circles[id] else { throw RepositoryError.notFound }
            return circle
        }

        func create(_ circle: InItCore.Circle, ownerID: UserID) async throws {
            add(circle, members: [(ownerID, .owner)])
        }

        func update(_ circle: InItCore.Circle, by _: UserID) async throws {
            circles[circle.id] = circle
        }

        func inviteCode(for _: CircleID, requestedBy _: UserID) async -> String? {
            nil
        }

        func membership(of userID: UserID, in circleID: CircleID) async -> CircleMembershipStatus {
            members[circleID]?.first { $0.0 == userID }.map { .member($0.1) } ?? .notMember
        }

        func members(of circleID: CircleID) async -> [UserID] {
            members[circleID]?.map(\.0) ?? []
        }

        func join(circleID: CircleID, userID: UserID) async throws {
            guard members[circleID]?.contains(where: { $0.0 == userID }) != true else { return }
            members[circleID, default: []].append((userID, .member))
            circles[circleID]?.memberCount = members[circleID]?.count ?? 0
        }

        func requestToJoin(circleID: CircleID, userID: UserID) async throws {
            try await join(circleID: circleID, userID: userID)
        }

        func pendingRequests(for _: CircleID, requestedBy _: UserID) async -> [UserID] {
            []
        }

        func resolveRequest(circleID _: CircleID, userID _: UserID, approve _: Bool, by _: UserID) async throws {}

        func redeemInvite(code _: String, userID _: UserID) async throws -> InItCore.Circle {
            throw RepositoryError.notFound
        }

        func leave(circleID: CircleID, userID: UserID) async throws {
            members[circleID]?.removeAll { $0.0 == userID }
            circles[circleID]?.memberCount = members[circleID]?.count ?? 0
        }

        func removeMember(circleID: CircleID, userID: UserID, by _: UserID) async throws {
            try await leave(circleID: circleID, userID: userID)
        }
    }

    /// Builds the isolated world behind one preview.
    @MainActor
    struct DashboardPreview {
        let dependencies: AppDependencies
        /// The circle to open, for circle scenarios.
        let circle: InItCore.Circle?

        private static let sampleLooks: [MiloAppearance] = [
            MiloAppearance(colorID: "peach", accessoryID: "glasses"),
            MiloAppearance(colorID: "sky", hatID: "beanie"),
            MiloAppearance(colorID: "lilac", accessoryID: "headphones"),
            MiloAppearance(colorID: "butter", accessoryID: "bow"),
            MiloAppearance(colorID: "berry"),
        ]

        private static func goal(
            _ owner: UserID,
            _ title: String,
            _ category: GoalCategory,
            _ metric: GoalMetric,
            _ value: Double,
            _ cadence: GoalCadence = .daily,
            source: TrackingSourceID? = nil,
            now: Date
        ) -> Goal {
            var goal = Goal(
                ownerID: owner,
                title: title,
                category: category,
                target: GoalTarget(metric: metric, value: value, cadence: cadence),
                tracking: source == nil ? .manual : .automaticWhenAuthorized,
                trackingSource: source,
                createdAt: now.addingTimeInterval(-21 * 86_400)
            )
            goal.trackingSince = source == nil ? nil : goal.createdAt
            return goal
        }

        static func previewDependencies(user: UserID, circles: PreviewCircles) -> AppDependencies {
            dependencies(
                user: user,
                interests: [],
                goals: [],
                entries: [],
                tracking: TrackingServices(store: InMemoryTrackingStore()),
                circles: circles
            )
        }

        private static func dependencies(
            user: UserID,
            interests: [GoalCategory],
            goals: [Goal],
            entries: [ProgressEntry],
            tracking: TrackingServices,
            circles: PreviewCircles? = nil,
            profiles: [UserProfile] = []
        ) -> AppDependencies {
            let me = UserProfile(
                id: user,
                handle: "alex.preview",
                displayName: "Alex Green",
                interests: interests,
                onboardingCompletedAt: Date()
            )
            let repository = InMemoryGoalRepository(goals: goals, entries: entries)
            var isolated = AppDependencies(
                currentUserID: user,
                goals: repository,
                circles: circles ?? InMemoryCircleRepository(),
                profiles: InMemoryProfileRepository(profiles: [me] + profiles),
                auth: FixedSessionAuthRepository(session: AuthSession(userID: user, email: nil, expiresAt: nil)),
                milo: FixtureMiloGuidance(),
                buildInfo: BuildInfo(
                    environmentName: "dashboard preview",
                    isDevelopment: true,
                    version: "preview",
                    build: "preview",
                    backendDescription: "Isolated development fixtures"
                ),
                circleManager: circles,
                goalMaintenance: repository
            )
            isolated.tracking = tracking
            isolated.achievements = InMemoryAchievementRepository()
            isolated.collective = InMemoryCollectiveRepository()
            isolated.nutrition = InMemoryNutritionRepository()
            isolated.dashboards = InMemoryDashboardStore()
            isolated.blocks = InMemoryBlockRepository()
            isolated.onboardingDrafts = InMemoryOnboardingDraftStore()
            return isolated
        }

        // MARK: Today

        /// - Parameters:
        ///   - now: the moment the preview's data is built around.
        ///   - calendar: the calendar its days are counted in.
        ///   - freezesClock: when true the preview account's clock stays at `now`, so what Today shows
        ///     depends only on these arguments. Tests pass true; in the app a preview follows real time.
        static func today(
            _ scenario: TodayPreviewScenario,
            now: Date = Date(),
            calendar: Calendar = .autoupdatingCurrent,
            freezesClock: Bool = false
        ) async -> DashboardPreview {
            let user = UserID()
            func ago(_ days: Double, _ hours: Double = 1) -> Date {
                let wholeDays = Int(days)
                let day = calendar.date(byAdding: .day, value: -wholeDays, to: now) ?? now
                let offset = ((days - Double(wholeDays)) * 24 + hours) * 3600
                return max(calendar.startOfDay(for: day), day.addingTimeInterval(-offset))
            }
            let store = InMemoryTrackingStore()
            var tracking = TrackingServices(store: store, sampleProvider: SampleHealthTrackingProvider())
            var goals: [Goal] = []
            var entries: [ProgressEntry] = []
            var interests: [GoalCategory] = []
            func log(_ goal: Goal, _ value: Double, daysAgo: [Double], source: ProgressSource = .manual) {
                entries += daysAgo.map { ProgressEntry(goalID: goal.id, value: value, recordedAt: min(ago($0), now), source: source) }
            }

            switch scenario {
            case .empty:
                interests = [.reading]
            case .typical:
                interests = [.reading, .fitness, .finance]
                let read = goal(user, "Read 20 pages", .reading, .count(unitLabel: "pages"), 20, now: now)
                let run = goal(user, "Run 3 times", .fitness, .count(unitLabel: "runs"), 3, .weekly, now: now)
                let save = goal(user, "Save for a bike", .finance, .quantity(unitLabel: "dollars"), 600, .total(deadline: nil), now: now)
                goals = [read, run, save]
                log(read, 20, daysAgo: [0, 1, 2, 3])
                log(run, 1, daysAgo: [0.2, 2])
                log(save, 150, daysAgo: [4, 11])
            case .fitness:
                interests = [.fitness, .sleep]
                goals = [
                    goal(user, "8,000 steps", .fitness, .count(unitLabel: "steps"), 8000, source: .healthSteps, now: now),
                    goal(user, "Three workouts", .fitness, .count(unitLabel: "workouts"), 3, .weekly, source: .healthWorkouts, now: now),
                    goal(user, "Sleep 7 hours", .sleep, .duration, 7 * 3600, source: .healthSleep, now: now),
                ]
                // Labelled sample readings stand in for Apple Health, as they do in development builds.
                await store.setUsesSampleData(true)
            case .nutrition:
                interests = [.wellness]
                let cook = goal(user, "Cook at home", .hobby, .count(unitLabel: "meals"), 4, .weekly, now: now)
                goals = [cook]
                log(cook, 1, daysAgo: [0.1, 1])
            case .academic:
                interests = [.education, .programming, .reading]
                let study = goal(user, "Study 45 minutes", .education, .duration, 45 * 60, source: .focusTimer, now: now)
                let ship = goal(
                    user,
                    "Ship the portfolio site",
                    .programming,
                    .count(unitLabel: "milestones"),
                    5,
                    .total(deadline: nil),
                    now: now
                )
                let read = goal(user, "Read 15 pages", .reading, .count(unitLabel: "pages"), 15, now: now)
                goals = [study, ship, read]
                log(study, 25 * 60, daysAgo: [0], source: .timer)
                log(ship, 1, daysAgo: [3, 9])
                log(read, 9, daysAgo: [0.1])
                let ended = min(ago(0), now)
                await store.append(FocusSession(
                    goalID: study.id, mode: .stopwatch, startedAt: ended.addingTimeInterval(-25 * 60), endedAt: ended, seconds: 25 * 60,
                    outcome: .logged, entryID: entries.first { $0.goalID == study.id }?.id
                ))
            case .multipleGoals:
                interests = [.reading, .music, .fitness, .finance, .relationships]
                let specs: [(String, GoalCategory, GoalMetric, Double, GoalCadence, [Double])] = [
                    ("Read 20 pages", .reading, .count(unitLabel: "pages"), 20, .daily, [0, 1, 2]),
                    ("Practice guitar", .music, .duration, 20 * 60, .daily, [1]),
                    ("Stretch", .wellness, .completion, 1, .daily, [0]),
                    ("Run 3 times", .fitness, .count(unitLabel: "runs"), 3, .weekly, [0.3, 2, 4]),
                    ("Call home", .relationships, .completion, 1, .weekly, []),
                    ("Save for a bike", .finance, .quantity(unitLabel: "dollars"), 600, .total(deadline: nil), [5]),
                    ("Finish the course", .education, .count(unitLabel: "lessons"), 24, .total(deadline: nil), [1, 2, 3, 6]),
                ]
                for spec in specs {
                    let made = goal(user, spec.0, spec.1, spec.2, spec.3, spec.4, now: now)
                    goals.append(made)
                    log(
                        made,
                        spec.2 == .duration ? spec.3 : (spec.2 == .completion ? 1 : max(1, spec.3 / (spec.4 == .daily ? 1 : 3))),
                        daysAgo: spec.5
                    )
                }
            case .costumeDay29, .costumeUnlock:
                // 29 kept days are already credited. On day 30 today's practice is logged too.
                interests = [.music]
                let guitar = goal(user, "Practice guitar", .music, .duration, 20 * 60, now: now)
                goals = [guitar]
                if scenario == .costumeUnlock {
                    log(guitar, 20 * 60, daysAgo: [0])
                }
            case .missingData:
                interests = [.fitness, .sleep]
                goals = [
                    goal(user, "8,000 steps", .fitness, .count(unitLabel: "steps"), 8000, source: .healthSteps, now: now),
                    goal(user, "Sleep 7 hours", .sleep, .duration, 7 * 3600, source: .healthSleep, now: now),
                ]
                // Asked, and Health has nothing to give: the tiles must say so rather than show zeros.
                tracking.providers = [ScriptedAppleHealthProvider(status: .requested)]
            }

            var isolated = dependencies(user: user, interests: interests, goals: goals, entries: entries, tracking: tracking)
            if freezesClock {
                isolated.dateProvider = FixedDateProvider(now)
                isolated.engine = ProgressionEngine(calendar: calendar)
            }
            switch scenario {
            case .nutrition:
                await isolated.nutrition.setTarget(
                    NutritionTarget(energyKilocalories: 2100, proteinGrams: 110, waterMilliliters: 2000),
                    for: user
                )
                let start = calendar.startOfDay(for: now)
                let meals: [(String, MealKind, Double, Double, Double)] = [
                    ("Oats and berries", .breakfast, 420, 18, 0.25),
                    ("Chicken wrap", .lunch, 640, 42, 0.5)
                ]
                for meal in meals {
                    let time = max(start, min(now.addingTimeInterval(-60), start.addingTimeInterval(meal.4 * 86_400)))
                    try? await isolated.nutrition.save(NutritionEntry(
                        ownerID: user, name: meal.0, meal: meal.1, energyKilocalories: meal.2, proteinGrams: meal.3, consumedAt: time,
                        createdAt: time
                    ))
                }
                let drink = max(start, min(now.addingTimeInterval(-30), start.addingTimeInterval(0.4 * 86_400)))
                try? await isolated.nutrition.save(NutritionEntry(
                    ownerID: user, name: "Water", meal: .drink, waterMilliliters: 750, consumedAt: drink, createdAt: drink
                ))
                await isolated.dashboards.save(
                    DashboardConfiguration(
                        modules: [.caloriesRemaining, .protein, .water, .nutrition].map { DashboardModule($0) }, isCustomized: true
                    ),
                    for: user
                )
            case .costumeDay29, .costumeUnlock:
                let recent = Set((1 ..< ConsistencyEngine.requiredDays).map { DayKey(ago(Double($0)), calendar: calendar) })
                await isolated.rewards.credit([.musician: recent], to: user, today: DayKey(now, calendar: calendar), now: now)
            case .missingData:
                await isolated.nutrition.setTarget(NutritionTarget(energyKilocalories: 2000), for: user)
                await isolated.dashboards.save(
                    DashboardConfiguration(
                        modules: [.steps, .sleep, .workouts, .caloriesRemaining, .focusTime].map { DashboardModule($0) }, isCustomized: true
                    ),
                    for: user
                )
            default:
                break
            }
            return DashboardPreview(dependencies: isolated, circle: nil)
        }

        // MARK: Circles

        static func circle(_ scenario: CirclePreviewScenario, now: Date = Date()) async -> DashboardPreview {
            let user = UserID()
            let others = (0 ..< scenario.otherMembers).map { _ in UserID() }
            let circle = InItCore.Circle(
                name: "Page Turners",
                tagline: "A few pages, most days",
                visibility: .private,
                ownerID: user,
                focusCategories: [.reading]
            )
            let book = PreviewCircles()
            await book.add(circle, members: [(user, .owner)] + others.map { ($0, .member) })

            // Everyone reads, each at their own pace: the point of counting by completion.
            let targets: [Double] = [20, 10, 40, 15, 30]
            var goals: [Goal] = []
            var entries: [ProgressEntry] = []
            let everyone = [user] + others
            let participants = Array(everyone.prefix(max(1, min(everyone.count, 12))))
            let finished = scenario.finished(of: participants.count)
            for (index, owner) in participants.enumerated() {
                let pages = targets[index % targets.count]
                var commitment = goal(owner, "Read \(Int(pages)) pages", .reading, .count(unitLabel: "pages"), pages * 5, .weekly, now: now)
                commitment.visibility = .circles
                commitment.sharedWith = [circle.id]
                goals.append(commitment)
                // The first `finished` people are done; the rest are partway, or have not logged yet.
                let share = index < finished ? 1.0 : (index % 3 == 2 ? 0 : 0.4)
                if share > 0 {
                    entries.append(ProgressEntry(goalID: commitment.id, value: pages * 5 * share, recordedAt: now.addingTimeInterval(-90)))
                }
            }
            let profiles = others.enumerated().map { index, id in
                var profile = UserProfile(
                    id: id,
                    handle: "example\(index + 1)",
                    displayName: "Example \(index + 1) (sample)",
                    onboardingCompletedAt: now
                )
                profile.miloAppearance = sampleLooks[index % sampleLooks.count]
                return profile
            }
            let isolated = dependencies(
                user: user, interests: [.reading], goals: goals, entries: entries,
                tracking: TrackingServices(store: InMemoryTrackingStore()), circles: book, profiles: profiles
            )
            let shared = CircleGoal(
                circleID: circle.id,
                title: "Read a little, most days",
                category: .reading,
                createdBy: user,
                createdAt: now.addingTimeInterval(-60 * 86_400)
            )
            await isolated.collective.save(shared)
            for commitment in goals {
                await isolated.collective.add(CommitmentShare(
                    circleID: circle.id, circleGoalID: shared.id, goalID: commitment.id, ownerID: commitment.ownerID,
                    sharedAt: now.addingTimeInterval(-30 * 86_400)
                ))
            }
            // Earlier weeks the garden already grew through, so each stage can be looked at.
            var earned: [String: Date] = [:]
            for index in 0 ..< scenario.finishedWeeks {
                earned["preview|\(index)"] = now.addingTimeInterval(-Double(index + 7) * 86_400)
            }
            await isolated.collective.saveGrowth(CircleGrowth(finishedWeeks: earned), for: circle.id)
            let stored = await (try? book.circle(id: circle.id)) ?? circle
            return DashboardPreview(dependencies: isolated, circle: stored)
        }
    }
#endif
