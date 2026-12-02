import Foundation
import InItCore
import Testing

@Suite("Goal matching")
struct GoalMatchingTests {
    private let me = UserID()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func goal(
        _ title: String,
        category: GoalCategory = .fitness,
        metric: GoalMetric = .completion,
        value: Double = 3,
        cadence: GoalCadence = .weekly,
        consent: MatchingConsent = .allowed,
        owner: UserID? = nil,
        bound: TargetBound = .atLeast
    ) -> Goal {
        Goal(
            ownerID: owner ?? me, title: title, category: category,
            target: GoalTarget(metric: metric, value: value, cadence: cadence, bound: bound),
            matchingConsent: consent
        )
    }

    private func features(
        _ title: String,
        category: GoalCategory = .fitness,
        metric: GoalMetric = .completion,
        value: Double = 3,
        cadence: GoalCadence = .weekly
    ) -> GoalFeatures {
        GoalFeatureExtractor.features(for: goal(title, category: category, metric: metric, value: value, cadence: cadence))
    }

    private func compare(_ a: GoalFeatures, _ b: GoalFeatures) -> GoalMatchEvidence {
        GoalMatchingEngine.compare(a, b)
    }

    // MARK: Taxonomy

    @Test("no alias belongs to two activities")
    func aliasesAreUnambiguous() {
        #expect(GoalFeatureExtractor.ambiguousAliases.isEmpty, "\(GoalFeatureExtractor.ambiguousAliases)")
    }

    @Test("wording varies, the activity is recognised", arguments: [
        ("Start running", "running"), ("Run my first 5K", "running"), ("Run three times weekly", "running"),
        ("Go to the gym", "gym"), ("Build muscle", "muscle"), ("Study for finals", "studying"),
        ("Study two hours daily", "studying"), ("Learn Python", "learn-code"), ("Practice coding", "coding"),
        ("Read more books", "reading"), ("Read 20 pages daily", "reading"), ("Improve my cardio", "cardio"),
        ("Couch to 5K", "running"), ("Bike to work", "cycling"), ("Practice guitar", "instrument"),
    ])
    func recognises(title: String, concept: String) {
        #expect(GoalFeatureExtractor.concepts(in: title).first == concept, "\(title)")
    }

    @Test("a title that names nothing falls back to its category, or is not matchable")
    func fallbacks() {
        #expect(features("Get it done", category: .reading).primary?.id == "reading")
        #expect(features("Do the thing", category: .other).primary == nil)
    }

    @Test("sessions per week are read from the words")
    func sessions() {
        #expect(GoalFeatureExtractor.sessionsPerWeek(in: "Run three times a week") == 3)
        #expect(GoalFeatureExtractor.sessionsPerWeek(in: "gym 4x weekly") == 4)
        #expect(GoalFeatureExtractor.sessionsPerWeek(in: "Run twice a week") == 2)
        #expect(GoalFeatureExtractor.sessionsPerWeek(in: "Read every day") == 7)
        #expect(GoalFeatureExtractor.sessionsPerWeek(in: "Learn Python") == nil)
    }

    // MARK: Relations

    @Test("different wording for the same activity is compatible, never called identical without a known size")
    func sameActivityDifferentWords() {
        let e = compare(
            features("Start running"),
            features("Run my first 5K", metric: .quantity(unitLabel: "km"), value: 5, cadence: .total(deadline: nil))
        )
        #expect(e.relation == .compatible)
        #expect(e.score >= GoalMatchingEngine.suggestionThreshold)
    }

    @Test("the same activity measured the same way at a similar size is identical")
    func identical() {
        let a = features("Run", metric: .count(unitLabel: "runs"), value: 3)
        let b = features("Go running", metric: .count(unitLabel: "runs"), value: 3)
        #expect(compare(a, b).relation == .identical)
        let far = features("Go running", metric: .count(unitLabel: "runs"), value: 6)
        #expect(compare(a, far).relation == .compatible, "the same activity at a different size is compatible only")
    }

    @Test("the table of examples: each pair is compatible")
    func exampleTable() {
        let pairs: [(GoalFeatures, GoalFeatures)] = [
            (features("Go to the gym"), features("Build muscle")),
            (
                features("Study for finals", category: .education),
                features("Study two hours daily", category: .education, metric: .duration, value: 120, cadence: .daily)
            ),
            (features("Learn Python", category: .programming), features("Practice coding", category: .programming)),
            (
                features("Read more books", category: .reading),
                features("Read 20 pages daily", category: .reading, metric: .count(unitLabel: "pages"), value: 20, cadence: .daily)
            ),
            (features("Improve my cardio"), features("Run three times weekly")),
        ]
        for (a, b) in pairs {
            let e = compare(a, b)
            #expect(
                e.relation >= .compatible && e.score >= GoalMatchingEngine.suggestionThreshold,
                "\(a.concepts) vs \(b.concepts): \(e.relation) \(e.score)"
            )
            #expect(compare(b, a).relation == e.relation, "symmetric")
        }
    }

    @Test("a family-level concept scores higher with its own activities than a sibling does")
    func parentChild() {
        let cardioToRun = compare(features("Improve my cardio"), features("Run three times weekly"))
        let runToCycle = compare(features("Run three times weekly"), features("Bike three times weekly"))
        #expect(cardioToRun.score > runToCycle.score)
    }

    @Test("loosely related goals are never offered as suggestions")
    func looselyRelated() {
        let e = compare(features("Run three times weekly"), features("Go to the gym"))
        #expect(e.relation == .related)
        #expect(e.score < GoalMatchingEngine.suggestionThreshold)
        #expect(e.score >= GoalMatchingEngine.commonGroundThreshold)
    }

    @Test("unrelated goals do not match at all")
    func unrelated() {
        #expect(compare(features("Run three times weekly"), features("Read more books", category: .reading)).relation == .none)
    }

    @Test("a limit never matches a target to reach")
    func limits() {
        let limit = GoalFeatureExtractor.features(for: goal("Run less", metric: .count(unitLabel: "runs"), bound: .atMost))
        #expect(compare(limit, features("Run three times weekly")).relation == .none)
    }

    @Test("an optional semantic model can raise unrelated-looking text, and absent it nothing changes")
    func semanticHook() {
        struct Always: SemanticSimilarityProviding {
            func similarity(between a: String, and b: String) -> Double? {
                0.95
            }
        }
        let a = features("Run three times weekly"), b = features("Learn Python", category: .programming)
        #expect(GoalMatchingEngine.compare(a, b).relation == .none)
        let withModel = GoalMatchingEngine.compare(a, b, semantic: Always())
        #expect(withModel.relation == .compatible)
        #expect(withModel.score < 0.6, "a model alone never clears the suggestion threshold")
    }

    // MARK: Privacy

    @Test("nothing is published without explicit consent")
    func consentRequired() {
        #expect(DiscoverabilityPolicy.signal(for: goal("Run", consent: .unset), now: now) == nil)
        #expect(DiscoverabilityPolicy.signal(for: goal("Run", consent: .declined), now: now) == nil)
        #expect(DiscoverabilityPolicy.signal(for: goal("Run", consent: .allowed), now: now) != nil)
    }

    @Test("a published signal holds derived meaning, not the person's words")
    func signalHoldsNoWords() throws {
        let g = goal("Run my first 5K for Dad's memorial", consent: .allowed)
        let signal = try #require(DiscoverabilityPolicy.signal(for: g, now: now))
        let encoded = try String(decoding: JSONEncoder().encode(signal), as: UTF8.self)
        #expect(!encoded.contains("Dad"))
        #expect(!encoded.contains("memorial"))
        #expect(signal.features.label == "Running")
    }

    @Test("sensitive goals are undiscoverable by default and, with consent, carry no amounts")
    func sensitive() {
        let recovery = goal("Stay sober", category: .recovery, consent: .unset)
        #expect(DiscoverabilityPolicy.signal(for: recovery, now: now) == nil)
        let weight = goal(
            "Lose 10 lbs",
            category: .fitness,
            metric: .quantity(unitLabel: "lbs"),
            value: 10,
            cadence: .total(deadline: nil),
            consent: .allowed
        )
        let features = GoalFeatureExtractor.features(for: weight)
        #expect(features.isSensitive)
        #expect(MatchingConsent.suggestedDefault(for: .fitness, title: "Lose 10 lbs") == .unset)
        if let signal = DiscoverabilityPolicy.signal(for: weight, now: now) {
            #expect(signal.features.weeklyAmount == nil)
            #expect(signal.features.measure == .unknown)
            #expect(signal.features.sessionsPerWeek == nil)
        }
    }

    @Test("sensitive matches are never declared identical")
    func sensitiveNeverIdentical() {
        var a = features("Run", metric: .count(unitLabel: "runs"), value: 3)
        var b = features("Run", metric: .count(unitLabel: "runs"), value: 3)
        a.isSensitive = true
        b.isSensitive = true
        #expect(compare(a, b).relation == .compatible)
    }

    @Test("old saved goals decode with matching off")
    func backwardCompatible() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(goal("Run"))) as? [String: Any])
        object.removeValue(forKey: "matchingConsent")
        let decoded = try JSONDecoder().decode(Goal.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.matchingConsent == .unset)
    }

    // MARK: Ranking

    private func discovered(
        _ title: String,
        owner: UserID,
        proximity: DiscoveredSignal.Proximity = .friend,
        circles: [CircleID] = [],
        category: GoalCategory = .fitness,
        age: TimeInterval = 0,
        metric: GoalMetric = .completion,
        value: Double = 3
    ) throws -> DiscoveredSignal {
        let g = goal(title, category: category, metric: metric, value: value, owner: owner)
        var signal = try #require(DiscoverabilityPolicy.signal(for: g, now: now.addingTimeInterval(-age)))
        signal.publishedAt = now.addingTimeInterval(-age)
        return DiscoveredSignal(signal: signal, proximity: proximity, sharedCircles: circles)
    }

    @Test("blocked people, the viewer and dismissed pairs never appear; weak matches are dropped")
    func filtering() throws {
        let friend = UserID(), blocked = UserID(), stranger = UserID()
        let mine = goal("Start running")
        let theirs = try discovered("Run my first 5K", owner: friend)
        let blockedOne = try discovered("Run daily", owner: blocked)
        let weak = try discovered("Go to the gym", owner: stranger)
        let own = try discovered("Run daily", owner: me)
        let signals = [theirs, blockedOne, weak, own]
        let context = GoalMatchRanker.Context(now: now, blocked: [blocked])
        let result = GoalMatchRanker.matches(for: mine, among: signals, context: context)
        #expect(result.map(\.userID) == [friend])
        let key = "match|\(mine.id.rawValue.uuidString)|\(theirs.signal.goalID.rawValue.uuidString)"
        let dismissed = GoalMatchRanker.matches(
            for: mine,
            among: signals,
            context: .init(now: now, blocked: [blocked], dismissedKeys: [key])
        )
        #expect(dismissed.isEmpty)
    }

    @Test("a person is suggested once, with their best match")
    func oncePerPerson() throws {
        let friend = UserID()
        let mine = goal("Start running")
        let a = try discovered("Run my first 5K", owner: friend)
        let b = try discovered("Bike to work", owner: friend)
        let result = GoalMatchRanker.matches(for: mine, among: [a, b], context: .init(now: now))
        #expect(result.count == 1)
        #expect(result.first?.label == "Running")
    }

    @Test("friends rank above circle-mates, fresh above stale, engaged above strangers")
    func ordering() throws {
        let friend = UserID(), mate = UserID(), stale = UserID(), engaged = UserID()
        let mine = goal("Start running")
        let signals = try [
            discovered("Run", owner: mate, proximity: .circleMate(shared: 1)),
            discovered("Run", owner: friend, proximity: .friend),
            discovered("Run", owner: stale, proximity: .circleMate(shared: 1), age: 90 * 86_400),
            discovered("Run", owner: engaged, proximity: .circleMate(shared: 1)),
        ]
        let result = GoalMatchRanker.matches(for: mine, among: signals, context: .init(now: now, engagement: [engaged: 4]))
        let order = result.map(\.userID)
        #expect(try #require(order.firstIndex(of: friend)) < #require(order.firstIndex(of: mate)), "a friend outranks a circle-mate")
        #expect(try #require(order.firstIndex(of: engaged)) < #require(order.firstIndex(of: mate)), "past engagement lifts a match")
        #expect(result.last?.userID == stale)
    }

    @Test("updating a goal changes who it matches")
    func goalUpdate() throws {
        let friend = UserID()
        var mine = goal("Start running")
        let theirs = try discovered("Run my first 5K", owner: friend)
        #expect(GoalMatchRanker.matches(for: mine, among: [theirs], context: .init(now: now)).count == 1)
        mine.title = "Read more books"
        mine.category = .reading
        #expect(GoalMatchRanker.matches(for: mine, among: [theirs], context: .init(now: now)).isEmpty)
    }

    @Test("a limit goal gets no suggestions")
    func limitGoal() throws {
        let theirs = try discovered("Run", owner: UserID())
        #expect(GoalMatchRanker.matches(
            for: goal("Run less", metric: .count(unitLabel: "runs"), bound: .atMost),
            among: [theirs],
            context: .init(now: now)
        ).isEmpty)
    }

    // MARK: Circle common ground

    @Test("a circle shows an area only when at least two discoverable people are in it, and never a sensitive one")
    func commonGround() throws {
        let circle = CircleID()
        let a = UserID(), b = UserID(), c = UserID(), d = UserID()
        let signals = try [
            discovered("Run", owner: a, proximity: .circleMate(shared: 1), circles: [circle]),
            discovered("Gym", owner: b, proximity: .circleMate(shared: 1), circles: [circle]),
            discovered("Read", owner: c, proximity: .circleMate(shared: 1), circles: [circle], category: .reading),
            discovered("Run", owner: d, proximity: .circleMate(shared: 1), circles: [CircleID()]),
        ]
        let ground = CircleCommonGround.summarize(signals: signals, in: circle, viewer: me)
        #expect(ground.map(\.domain) == [.fitness], "one reader is not shown")
        #expect(ground.first?.count == 2)
        let blocked = CircleCommonGround.summarize(signals: signals, in: circle, viewer: me, blocked: [a])
        #expect(blocked.isEmpty)
    }
}
