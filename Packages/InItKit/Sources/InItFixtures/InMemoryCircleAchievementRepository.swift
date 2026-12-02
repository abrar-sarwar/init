import Foundation
import InItCore

/// What the on-device circle achievement store knows about the world. Closures, so the composition root decides where
/// each answer comes from (the local circle and commitment stores in development, fakes in tests).
public struct CircleAchievementEnvironment: Sendable {
    public var circles: @Sendable (UserID) async -> [CircleID]
    /// The viewer's role in the circle, `nil` when not a member.
    public var role: @Sendable (UserID, CircleID) async -> CircleMembershipRole?
    /// Every commitment of the circle with its members' days (the same snapshots the commitment screen reads).
    public var snapshots: @Sendable (CircleID, UserID) async -> [CommitmentSnapshot]
    public var hidden: @Sendable (UserID) async -> Set<UserID>
    /// Sets the circle's own pod decoration (a decoration id such as "fireflies"), `nil` for none.
    public var setPodDecoration: @Sendable (CircleID, String?) async -> Void
    /// Where a circle-wide feed event goes when something unlocks (the on-device feed; the server writes its own).
    public var publish: @Sendable (CircleActivityEvent, UserID) async -> Void
    public var now: @Sendable () -> Date

    public init(
        circles: @escaping @Sendable (UserID) async -> [CircleID] = { _ in [] },
        role: @escaping @Sendable (UserID, CircleID) async -> CircleMembershipRole? = { _, _ in nil },
        snapshots: @escaping @Sendable (CircleID, UserID) async -> [CommitmentSnapshot] = { _, _ in [] },
        hidden: @escaping @Sendable (UserID) async -> Set<UserID> = { _ in [] },
        setPodDecoration: @escaping @Sendable (CircleID, String?) async -> Void = { _, _ in },
        publish: @escaping @Sendable (CircleActivityEvent, UserID) async -> Void = { _, _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.circles = circles
        self.role = role
        self.snapshots = snapshots
        self.hidden = hidden
        self.setPodDecoration = setPodDecoration
        self.publish = publish
        self.now = now
    }
}

/// Circle achievements held on the device, with the server's rules: the pure evaluator over the circle's own commitments,
/// one unlock per circle and achievement, a decoration granted to the circle once, an owner or admin applying only what the
/// circle owns, and 30 evaluations an hour per person and circle. Used without a backend, in previews and in tests.
public actor InMemoryCircleAchievementRepository: CircleAchievementRepository {
    /// What this store persists between launches.
    public struct Book: Codable, Sendable, Hashable {
        public var states: [CircleID: CircleAchievementState] = [:]

        public init(states: [CircleID: CircleAchievementState] = [:]) {
            self.states = states
        }
    }

    public static let evaluationsPerHour = 30

    private var book: Book
    private var hasLoaded = false

    /// Forgets what is held in memory, so the next read comes from the (wiped) file. Used by the account wipe: a
    /// cached copy would otherwise be written back.
    public func discardCache() {
        book = Book()
        hasLoaded = false
        runs = [:]
    }

    private var runs: [String: [Date]] = [:]
    private let environment: CircleAchievementEnvironment
    private let load: @Sendable () async -> Book?
    private let save: @Sendable (Book) async -> Void

    /// - Parameters:
    ///   - seed: what a first launch starts with (development fixtures); a stored book replaces it.
    ///   - load: the stored book, when there is one.
    public init(
        seed: [CircleAchievementState] = [],
        environment: CircleAchievementEnvironment = CircleAchievementEnvironment(),
        load: @escaping @Sendable () async -> Book? = { nil },
        save: @escaping @Sendable (Book) async -> Void = { _ in }
    ) {
        book = Book(states: Dictionary(seed.map { ($0.circleID, $0) }, uniquingKeysWith: { first, _ in first }))
        self.environment = environment
        self.load = load
        self.save = save
    }

    private func ensureLoaded() async {
        guard !hasLoaded else { return }
        let stored = await load()
        guard !hasLoaded else { return }
        hasLoaded = true
        if let stored {
            book = stored
        }
    }

    public func states(viewer: UserID, circleID: CircleID?) async throws -> [CircleAchievementState] {
        await ensureLoaded()
        let circles = await environment.circles(viewer)
        let wanted = circleID.map { id in circles.filter { $0 == id } } ?? circles
        let now = environment.now()
        return wanted.map { book.states[$0] ?? CircleAchievementState(circleID: $0, progress: Self.emptyProgress, fetchedAt: now) }
    }

    public func evaluate(circleID: CircleID, viewer: UserID) async throws -> CircleAchievementState {
        await ensureLoaded()
        guard await environment.role(viewer, circleID) != nil else { throw CircleAchievementError.notAMember }
        let now = environment.now()
        let key = "\(viewer)|\(circleID)"
        let recent = (runs[key] ?? []).filter { now.timeIntervalSince($0) < 3600 }
        guard recent.count < Self.evaluationsPerHour else { throw CircleAchievementError.rateLimited }
        runs[key] = recent + [now]

        let snapshots = await environment.snapshots(circleID, viewer)
        let hidden = await environment.hidden(viewer)
        let input = CircleAchievementInput.derive(circleID: circleID, snapshots: snapshots, hidden: hidden, now: now)
        let results = CircleAchievementEvaluator.evaluate(input)

        var state = book.states[circleID] ?? CircleAchievementState(circleID: circleID, fetchedAt: now)
        for result in results {
            guard let definition = CircleAchievementCatalog.definition(result.id) else { continue }
            if result.isUnlocked, state.unlock(result.id) == nil, let evidence = result.evidence {
                state.unlocks.append(CircleAchievementUnlock(
                    circleID: circleID, achievementID: result.id, unlockedAt: now, version: definition.version,
                    evidence: evidence, commitmentID: result.commitmentID
                ))
                if let reward = definition.rewardID {
                    state.ownedRewardIDs.insert(reward)
                }
                await environment.publish(
                    .circleAchievementUnlocked(circleID: circleID, achievementID: result.id.rawValue, title: definition.title, at: now),
                    viewer
                )
            }
            // Progress never goes down.
            let old = state.progress(for: result.id)?.progress ?? 0
            state.progress.removeAll { $0.achievementID == result.id }
            state.progress.append(CircleAchievementProgress(
                achievementID: result.id, progress: max(old, result.progress), target: definition.target
            ))
        }
        state.unlocks.sort { ($0.unlockedAt, $0.achievementID.rawValue) < ($1.unlockedAt, $1.achievementID.rawValue) }
        state.fetchedAt = now
        book.states[circleID] = state
        await save(book)
        return state
    }

    public func applyDecoration(_ rewardID: String?, to circleID: CircleID, viewer: UserID) async throws {
        await ensureLoaded()
        guard let role = await environment.role(viewer, circleID), role == .owner || role == .admin else {
            throw CircleAchievementError.notAMember
        }
        guard let rewardID else {
            await environment.setPodDecoration(circleID, nil)
            return
        }
        let gated = Set(CircleAchievementCatalog.definitions.compactMap(\.rewardID))
        if gated.contains(rewardID), book.states[circleID]?.ownedRewardIDs.contains(rewardID) != true {
            throw CircleAchievementError.rewardNotOwned
        }
        guard rewardID.hasPrefix("decoration:") else { throw CircleAchievementError.rewardNotOwned }
        await environment.setPodDecoration(circleID, String(rewardID.dropFirst("decoration:".count)))
    }

    static var emptyProgress: [CircleAchievementProgress] {
        CircleAchievementCatalog.definitions.map { CircleAchievementProgress(achievementID: $0.id, progress: 0, target: $0.target) }
    }
}

/// A cache held in memory, for previews and tests.
public actor InMemoryCircleAchievementCache: CircleAchievementCaching {
    private var stored: [UserID: [CircleAchievementState]] = [:]

    public init(_ initial: [UserID: [CircleAchievementState]] = [:]) {
        stored = initial
    }

    public func load(viewer: UserID) async -> [CircleAchievementState] {
        stored[viewer] ?? []
    }

    public func save(_ states: [CircleAchievementState], viewer: UserID) async {
        stored[viewer] = states
    }
}

/// A stand-in for the server's answers: serves what it was given and can be told to fail, like offline.
public actor FakeCircleAchievementRemote: CircleAchievementRepository {
    public private(set) var evaluateCalls = 0
    private var states: [CircleID: CircleAchievementState]
    public var isOffline = false

    public init(states: [CircleAchievementState] = []) {
        self.states = Dictionary(states.map { ($0.circleID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func setOffline(_ offline: Bool) {
        isOffline = offline
    }

    public func set(_ state: CircleAchievementState) {
        states[state.circleID] = state
    }

    public func states(viewer _: UserID, circleID: CircleID?) async throws -> [CircleAchievementState] {
        if isOffline {
            throw CircleAchievementError.unavailable
        }
        return states.values.filter { circleID == nil || $0.circleID == circleID }
            .sorted { $0.circleID.description < $1.circleID.description }
    }

    public func evaluate(circleID: CircleID, viewer _: UserID) async throws -> CircleAchievementState {
        if isOffline {
            throw CircleAchievementError.unavailable
        }
        evaluateCalls += 1
        guard let state = states[circleID] else { throw CircleAchievementError.notAMember }
        return state
    }

    public func applyDecoration(_: String?, to _: CircleID, viewer _: UserID) async throws {
        if isOffline {
            throw CircleAchievementError.unavailable
        }
    }
}

/// Which circle unlocks were shown, held in memory.
public actor InMemoryCircleCelebrationStore: CircleCelebrationStoring {
    private var seen: [UserID: Set<String>] = [:]

    public init() {}

    public func seenKeys(viewer: UserID) async -> Set<String> {
        seen[viewer] ?? []
    }

    public func markSeen(_ keys: [String], viewer: UserID) async {
        seen[viewer, default: []].formUnion(keys)
    }
}
