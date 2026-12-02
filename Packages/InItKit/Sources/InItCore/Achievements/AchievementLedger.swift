import Foundation

/// An unlock that still has to reach the server. Retried with backoff; the idempotency key makes
/// every retry safe.
public struct PendingUnlockSync: Sendable, Codable, Hashable, Identifiable {
    public let achievementID: AchievementID
    public let idempotencyKey: String
    public var attempts: Int
    public var nextAttemptAt: Date

    public var id: String {
        idempotencyKey
    }

    public init(achievementID: AchievementID, idempotencyKey: String, attempts: Int = 0, nextAttemptAt: Date) {
        self.achievementID = achievementID
        self.idempotencyKey = idempotencyKey
        self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
    }
}

public enum AchievementSyncPolicy {
    public static let baseDelay: TimeInterval = 30
    public static let maximumDelay: TimeInterval = 3600

    /// Exponential backoff: 30 s, 1 min, 2 min ... capped at an hour. Deterministic (no jitter) so it can be tested.
    public static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(maximumDelay, baseDelay * pow(2, Double(min(failures, 12) - 1)))
    }
}

/// Everything the achievement system knows about one person, as one value: the events it has seen,
/// what they unlocked, what is waiting to be celebrated and what still has to sync.
///
/// All rules for changing it live here so the in-memory and on-disk stores behave identically.
public struct AchievementLedger: Sendable, Codable, Equatable {
    public var schemaVersion = 1
    public private(set) var events: [AchievementEvent] = [] {
        didSet { mutations.value &+= 1 }
    }

    /// Keyed by `AchievementID.rawValue` (a plain string key keeps the JSON an object).
    public private(set) var unlocks: [String: AchievementUnlock] = [:] {
        didSet { mutations.value &+= 1 }
    }

    public private(set) var progress: [String: Int] = [:] {
        didSet { mutations.value &+= 1 }
    }

    /// Unlocks nobody has been shown yet, oldest first.
    public private(set) var unseen: [String] = [] {
        didSet { mutations.value &+= 1 }
    }

    public private(set) var pendingSync: [PendingUnlockSync] = [] {
        didSet { mutations.value &+= 1 }
    }

    /// Up to three achievements the person chose to feature on their profile.
    public var showcase: [String] = [] {
        didSet { mutations.value &+= 1 }
    }

    /// Idempotency keys of the social facts (circle membership, challenge results) the server has accepted,
    /// so a refresh that replays history does not send them again.
    public private(set) var sharedEventKeys: Set<String> = [] {
        didSet { mutations.value &+= 1 }
    }

    /// Achievements the server is known to hold (it accepted a submit, or returned them). Narrowing a
    /// health-derived one to private has to reach the server only when it is in here.
    public private(set) var serverHeld: Set<String> = [] {
        didSet { mutations.value &+= 1 }
    }

    /// Fingerprint of the definitions the stored unlocks were last evaluated against. While neither the
    /// events nor this change, re-evaluating can't produce anything new, so `apply` skips it.
    public private(set) var evaluatedDefinitions = "" {
        didSet { mutations.value &+= 1 }
    }

    /// Counts every write to the stored state, so a store can tell "changed" from "same" without comparing
    /// the whole ledger. Not persisted and ignored by `==`.
    public private(set) var mutations = MutationCounter()

    public struct MutationCounter: Sendable, Equatable {
        public var value = 0
        public static func == (_: Self, _: Self) -> Bool {
            true
        }
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case events
        case unlocks
        case progress
        case unseen
        case pendingSync
        case showcase
        case sharedEventKeys
        case serverHeld
        case evaluatedDefinitions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        events = try c.decodeIfPresent([AchievementEvent].self, forKey: .events) ?? []
        unlocks = try c.decodeIfPresent([String: AchievementUnlock].self, forKey: .unlocks) ?? [:]
        progress = try c.decodeIfPresent([String: Int].self, forKey: .progress) ?? [:]
        unseen = try c.decodeIfPresent([String].self, forKey: .unseen) ?? []
        pendingSync = try c.decodeIfPresent([PendingUnlockSync].self, forKey: .pendingSync) ?? []
        showcase = try c.decodeIfPresent([String].self, forKey: .showcase) ?? []
        sharedEventKeys = try c.decodeIfPresent(Set<String>.self, forKey: .sharedEventKeys) ?? []
        serverHeld = try c.decodeIfPresent(Set<String>.self, forKey: .serverHeld) ?? []
        evaluatedDefinitions = try c.decodeIfPresent(String.self, forKey: .evaluatedDefinitions) ?? ""
    }

    public static let maximumShowcase = 3

    public var unlockList: [AchievementUnlock] {
        unlocks.values.sorted { ($0.unlockedAt, $0.achievementID.rawValue) < ($1.unlockedAt, $1.achievementID.rawValue) }
    }

    public func unlock(_ id: AchievementID) -> AchievementUnlock? {
        unlocks[id.rawValue]
    }

    public func progress(for id: AchievementID) -> Int {
        progress[id.rawValue] ?? 0
    }

    // MARK: Folding events

    /// Adds `incoming` events and re-evaluates every definition. Returns the unlocks that are new.
    ///
    /// - Idempotent: an event whose key is already known changes nothing (a health day total that
    ///   grew is the one exception: it replaces the smaller one).
    /// - Never re-unlocks, never removes an unlock. A definition whose target was raised keeps the
    ///   unlocks it already gave; one whose target was lowered unlocks from history, at the time the
    ///   old events crossed the new threshold.
    /// - `celebrate` decides whether a new unlock is queued for the celebration overlay (history
    ///   replayed on a new install should not fire a dozen of them).
    @discardableResult
    public mutating func apply(
        _ incoming: [AchievementEvent],
        definitions: [AchievementDefinition],
        now: Date,
        celebrate: (AchievementUnlock) -> Bool = { _ in true }
    ) -> [AchievementUnlock] {
        applyReporting(incoming, definitions: definitions, now: now, celebrate: celebrate).unlocks
    }

    /// What `applyReporting` did.
    public struct ApplyResult: Sendable, Equatable {
        public var unlocks: [AchievementUnlock] = []
        /// Idempotency keys of events that were not in the ledger before this call.
        public var addedEventKeys: Set<String> = []
        /// Whether anything in the ledger changed.
        public var changed = false
    }

    /// `apply`, also reporting which events were new. Skips the evaluation of every definition when no
    /// event was added or replaced and the definitions are the ones last evaluated.
    public mutating func applyReporting(
        _ incoming: [AchievementEvent],
        definitions: [AchievementDefinition],
        now: Date,
        celebrate: (AchievementUnlock) -> Bool = { _ in true }
    ) -> ApplyResult {
        var result = ApplyResult()
        var index = Dictionary(events.enumerated().map { ($1.idempotencyKey, $0) }, uniquingKeysWith: { first, _ in first })
        for event in incoming {
            if let position = index[event.idempotencyKey] {
                if events[position].isSuperseded(by: event) {
                    events[position] = event
                    result.changed = true
                }
            } else {
                index[event.idempotencyKey] = events.count
                events.append(event)
                result.addedEventKeys.insert(event.idempotencyKey)
                result.changed = true
            }
        }
        if result.changed {
            events = AchievementEvaluator.ordered(events)
        }
        let signature = Self.signature(of: definitions)
        guard result.changed || signature != evaluatedDefinitions else { return result }
        result.unlocks = reevaluate(definitions: definitions, now: now, celebrate: celebrate)
        evaluatedDefinitions = signature
        result.changed = true
        return result
    }

    /// A stable fingerprint of the catalog (id, version and target of every definition).
    static func signature(of definitions: [AchievementDefinition]) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for definition in definitions.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            for byte in "\(definition.id.rawValue)@\(definition.version)#\(definition.target);".utf8 {
                hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
        }
        return "\(definitions.count):\(String(hash, radix: 16))"
    }

    /// Records social facts the server accepted.
    public mutating func markShared(_ keys: some Sequence<String>) {
        sharedEventKeys.formUnion(keys)
    }

    /// Evaluates every definition against the events already held. Call after a catalog update.
    @discardableResult
    public mutating func reevaluate(
        definitions: [AchievementDefinition],
        now: Date,
        celebrate: (AchievementUnlock) -> Bool = { _ in true }
    ) -> [AchievementUnlock] {
        var fresh: [AchievementUnlock] = []
        for definition in definitions {
            let result = AchievementEvaluator.evaluate(definition, events: events)
            let key = definition.id.rawValue
            let best = max(progress[key] ?? 0, result.value)
            if progress[key] != best {
                progress[key] = best
            }
            guard let time = result.unlockedAt else { continue }
            if var existing = unlocks[key] {
                // The earliest evidence wins, so replaying history can only move an unlock earlier.
                if time < existing.unlockedAt {
                    existing.unlockedAt = time
                    unlocks[key] = existing
                }
                continue
            }
            let unlock = AchievementUnlock(
                achievementID: definition.id, unlockedAt: time, definitionVersion: definition.version,
                visibility: definition.defaultVisibility
            )
            unlocks[key] = unlock
            fresh.append(unlock)
            if celebrate(unlock) {
                unseen.append(key)
            }
            if Self.syncs(definition, visibility: unlock.visibility) {
                pendingSync.append(PendingUnlockSync(
                    achievementID: definition.id,
                    idempotencyKey: unlock.idempotencyKey,
                    nextAttemptAt: now
                ))
            }
        }
        return fresh.sorted { ($0.unlockedAt, $0.achievementID.rawValue) < ($1.unlockedAt, $1.achievementID.rawValue) }
    }

    /// Health-derived unlocks are private by default and reach the server only when the person widens
    /// their visibility. Their inputs never do.
    static func syncs(_ definition: AchievementDefinition, visibility: AchievementVisibility) -> Bool {
        !definition.healthDerived || visibility != .privateOnly
    }

    // MARK: Celebration

    public mutating func markCelebrated(_ id: AchievementID) {
        unseen.removeAll { $0 == id.rawValue }
    }

    public var unseenUnlocks: [AchievementUnlock] {
        unseen.compactMap { unlocks[$0] }
    }

    // MARK: Visibility and showcase

    /// Changes who sees an unlock. Widening a health-derived one queues it for sync. Narrowing one the
    /// server may already hold queues a sync too, so the server row follows (the submit updates the
    /// visibility of a row it has). An unlock the server never saw is simply dropped from the queue.
    public mutating func setVisibility(
        _ visibility: AchievementVisibility,
        for id: AchievementID,
        definition: AchievementDefinition?,
        now: Date
    ) {
        guard var unlock = unlocks[id.rawValue], unlock.visibility != visibility else { return }
        let previous = unlock.visibility
        unlock.visibility = visibility
        unlocks[id.rawValue] = unlock
        let queued = pendingSync.contains { $0.achievementID == id }
        let mayBeOnServer = serverHeld.contains(id.rawValue) || (previous != .privateOnly && !queued)
        if let definition, Self.syncs(definition, visibility: visibility) || mayBeOnServer {
            if !queued {
                pendingSync.append(PendingUnlockSync(achievementID: id, idempotencyKey: unlock.idempotencyKey, nextAttemptAt: now))
            }
        } else if queued {
            pendingSync.removeAll { $0.achievementID == id }
        }
    }

    /// Features up to three earned achievements. Unknown or unearned ids are ignored.
    public mutating func setShowcase(_ ids: [AchievementID]) {
        var seen: Set<String> = []
        showcase = ids.map(\.rawValue).filter { unlocks[$0] != nil && seen.insert($0).inserted }.prefix(Self.maximumShowcase).map(\.self)
    }

    // MARK: Sync queue

    public func dueSyncs(now: Date) -> [PendingUnlockSync] {
        pendingSync.filter { $0.nextAttemptAt <= now }.sorted { $0.idempotencyKey < $1.idempotencyKey }
    }

    /// The server accepted the unlock (and holds it from now on).
    public mutating func markSynced(_ key: String) {
        if let pending = pendingSync.first(where: { $0.idempotencyKey == key }) {
            serverHeld.insert(pending.achievementID.rawValue)
        }
        pendingSync.removeAll { $0.idempotencyKey == key }
    }

    /// The server refused it: leave the queue without recording that the server holds it.
    public mutating func dropPending(_ key: String) {
        pendingSync.removeAll { $0.idempotencyKey == key }
    }

    public mutating func markSyncFailed(_ key: String, now: Date) {
        guard let position = pendingSync.firstIndex(where: { $0.idempotencyKey == key }) else { return }
        pendingSync[position].attempts += 1
        pendingSync[position].nextAttemptAt = now
            .addingTimeInterval(AchievementSyncPolicy.delay(afterFailures: pendingSync[position].attempts))
    }

    // MARK: Cross-device reconcile

    /// Merges what the server (another device) knows: the union of unlocks, the earliest time for an
    /// achievement both know. Unlocks that arrive from elsewhere are not celebrated again. Whatever
    /// the server already has leaves the sync queue.
    @discardableResult
    public mutating func merge(remote: [AchievementUnlock]) -> [AchievementUnlock] {
        var added: [AchievementUnlock] = []
        for unlock in remote {
            let key = unlock.achievementID.rawValue
            if var existing = unlocks[key] {
                if unlock.unlockedAt < existing.unlockedAt {
                    existing.unlockedAt = unlock.unlockedAt
                    unlocks[key] = existing
                }
            } else {
                unlocks[key] = unlock
                added.append(unlock)
            }
            serverHeld.insert(key)
            // A local private choice that is narrower than what the server holds still has to reach it.
            if let local = unlocks[key], local.visibility == .privateOnly, unlock.visibility != .privateOnly {
                if !pendingSync.contains(where: { $0.achievementID == unlock.achievementID }) {
                    pendingSync.append(PendingUnlockSync(
                        achievementID: unlock.achievementID, idempotencyKey: local.idempotencyKey, nextAttemptAt: .distantPast
                    ))
                }
            } else {
                pendingSync.removeAll { $0.achievementID == unlock.achievementID }
            }
        }
        return added
    }
}

// MARK: Ports

/// Where one person's ledger is kept. `update` is the only way to change it, and runs the change
/// without interleaving, so two events published at once can't overwrite each other.
public protocol AchievementLedgerStore: Sendable {
    func ledger(for userID: UserID) async -> AchievementLedger
    @discardableResult
    func update(for userID: UserID, _ change: @Sendable (inout AchievementLedger) -> [AchievementUnlock]) async -> [AchievementUnlock]
}

/// The server's side of achievements. Implementations send only unlock ids, never events or health values.
public protocol AchievementRemoteSyncing: Sendable {
    /// Idempotent on `unlock.idempotencyKey`. Throws when the server refuses or is unreachable.
    func submit(_ unlock: AchievementUnlock) async throws
    /// Everything the server holds for the signed-in person.
    func fetchUnlocks() async throws -> [AchievementUnlock]
    /// Sends the social facts the server validates itself (circle membership, challenge results).
    func submitSocialEvents(_ events: [AchievementEvent]) async throws
}

public enum AchievementSyncError: Error, Sendable {
    /// The server checked and could not confirm the unlock. It is not retried; the local unlock stays.
    case rejected
}
