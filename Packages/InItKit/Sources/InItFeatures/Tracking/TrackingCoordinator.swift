import Foundation
import InItCore
import InItFixtures

/// The tracking pieces the app was assembled with. Concrete providers are chosen in `AppContainer`.
public struct TrackingServices: Sendable {
    public var store: any TrackingStore
    public var providers: [any TrackingProvider]
    /// ⚠️ Development only: clearly labelled sample readings for when Health has nothing to read.
    public var sampleProvider: (any TrackingProvider)?
    public var gymMonitor: (any GymAttendanceMonitoring)?
    public var places: (any PlaceSearching)?
    /// Sends derived daily contributions for group commitments linked to a tracking source (ADR 0021). It runs
    /// after every sync, inside the same gate. `nil` when the app was assembled without it.
    public var groupContributions: (any GroupContributionSyncing)?
    /// Where the days already sent for group commitments are remembered, per person. With it, the coordinator builds
    /// the sync for whoever is signed in when it runs (a service built once at launch would be bound to the wrong
    /// account after a sign-out). `groupContributions` wins when both are set (tests).
    public var groupContributionOutbox: (any GroupContributionOutboxStoring)?
    /// One sync at a time for everyone sharing these services, so an older read can't overwrite a newer one.
    public let gate = SerialGate()
    /// The one group-contribution service for the signed-in user (its commitment cache and gate live in it).
    let groupSyncerHolder = GroupSyncerHolder()
    let healthAuthorizationGate = SerialGate()
    /// Which sources an observer said have new data since they were last read.
    let freshness = SourceFreshness()

    public init(
        store: any TrackingStore = InMemoryTrackingStore(),
        providers: [any TrackingProvider] = [],
        sampleProvider: (any TrackingProvider)? = nil,
        gymMonitor: (any GymAttendanceMonitoring)? = nil,
        places: (any PlaceSearching)? = nil,
        groupContributions: (any GroupContributionSyncing)? = nil,
        groupContributionOutbox: (any GroupContributionOutboxStoring)? = nil
    ) {
        self.store = store
        self.providers = providers
        self.sampleProvider = sampleProvider
        self.gymMonitor = gymMonitor
        self.places = places
        self.groupContributions = groupContributions
        self.groupContributionOutbox = groupContributionOutbox
    }

    public func provider(for source: TrackingSourceID, sample: Bool) -> (any TrackingProvider)? {
        if sample, let sampleProvider, sampleProvider.sourceIDs.contains(source) {
            return sampleProvider
        }
        return providers.first { $0.sourceIDs.contains(source) }
    }
}

/// Holds ONE `GroupContributionSyncService` for the signed-in user, so its cache, its fetch backoff and its gate
/// outlive a single run. Keyed by user id: a different user gets a new service, and the id is compared at the moment
/// of every call, so an instance built for one account can never be handed out for another.
final class GroupSyncerHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var user: UserID?
    private var service: (any GroupContributionSyncing)?

    func service(for current: UserID, make: () -> any GroupContributionSyncing) -> any GroupContributionSyncing {
        lock.withLock {
            if let service, user == current {
                return service
            }
            let fresh = make()
            user = current
            service = fresh
            return fresh
        }
    }

    func reset() {
        lock.withLock {
            user = nil
            service = nil
        }
    }
}

/// Remembers which sources have been told (by an observer) that they have something new, so a sync
/// that would otherwise be skipped as recent still reads them.
actor SourceFreshness {
    private var dirty: Set<TrackingSourceID> = []

    func markDirty(_ source: TrackingSourceID) {
        dirty.insert(source)
    }

    func isDirty(_ source: TrackingSourceID) -> Bool {
        dirty.contains(source)
    }

    func clear(_ source: TrackingSourceID) {
        dirty.remove(source)
    }
}

/// Lets the first tick of a burst start a quiet period and swallows the rest of the burst.
actor TickCoalescer {
    private var waiting = false

    func begin() -> Bool {
        if waiting {
            return false
        }
        waiting = true
        return true
    }

    func finish() {
        waiting = false
    }
}

/// Pulls new observations from the sources goals are connected to and records them as progress.
/// Running it twice in a row changes nothing the second time.
public struct TrackingCoordinator: Sendable {
    public struct SourceStatus: Sendable, Hashable, Identifiable {
        public let source: TrackingSource
        public let availability: TrackingAvailability
        public let authorization: TrackingAuthorization
        public let usingSampleData: Bool
        public let lastSync: Date?
        /// False when the person turned this integration off in InIt. Nothing is read or requested then.
        public let isEnabled: Bool
        /// The last time a read finished without error, even if Health had nothing new.
        public let lastSuccessfulSync: Date?
        public var id: TrackingSourceID {
            source.id
        }

        /// Whether this source can be expected to bring readings: on in InIt, available on this device,
        /// and asked for. Apple Health never says whether *read* access was granted, so "asked" is as
        /// far as it can be known; a source that was asked and has no data is not called broken.
        public var canDeliver: Bool {
            guard isEnabled else { return false }
            if usingSampleData {
                return true
            }
            guard case .available = availability else { return false }
            switch authorization {
            case .authorized, .requested: return true
            case .notDetermined, .denied, .restricted, .unavailable: return false
            }
        }

        /// One honest line about where this source stands.
        public var summary: String {
            if !isEnabled {
                return "Turned off in InIt"
            }
            if usingSampleData {
                return "Using sample data (development)"
            }
            if case let .unsupported(reason) = availability {
                return reason
            }
            switch authorization {
            case .notDetermined: return "Not connected"
            case .authorized: return "Connected"
            case .requested: return "Access requested"
            case .denied: return "Access is off in Settings"
            case .restricted: return "Restricted on this device"
            case let .unavailable(reason): return reason
            }
        }

        public var canConnect: Bool {
            !usingSampleData && availability.isAvailable && authorization.canAsk
        }

        public var isActive: Bool {
            isEnabled && (usingSampleData || (availability.isAvailable && authorization.mayHaveAccess))
        }

        /// The person turned it off, or it was never on: tapping Connect turns it on and asks.
        public var canTurnOn: Bool {
            !isEnabled && availability.isAvailable
        }

        /// Access was denied or restricted, so only the system's Settings can change it.
        public var needsSystemSettings: Bool {
            authorization == .denied || authorization == .restricted
        }
    }

    public struct Report: Sendable, Hashable {
        public var recorded = 0
        /// Days of group contributions sent to the server in this sync.
        public var groupDaysSent = 0
        public var notes: [String] = []
        public var syncedAt: Date
    }

    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var services: TrackingServices {
        dependencies.tracking
    }

    /// Sends group-commitment days for the person signed in right now.
    private var groupSyncer: (any GroupContributionSyncing)? {
        if let explicit = services.groupContributions {
            return explicit
        }
        guard let outbox = services.groupContributionOutbox else { return nil }
        let clock = dependencies.dateProvider
        let dependencies = dependencies
        let services = services
        return services.groupSyncerHolder.service(for: dependencies.currentUserID) {
            GroupContributionSyncService(
                userID: dependencies.currentUserID,
                repository: dependencies.groupCommitments,
                links: dependencies.groupTrackingLinks,
                tracking: services.store,
                outbox: outbox,
                now: { clock.now() }
            )
        }
    }

    private func usesSample(_ source: TrackingSourceID) async -> Bool {
        guard dependencies.buildInfo.isDevelopment, await services.store.usesSampleData() else { return false }
        return services.sampleProvider?.sourceIDs.contains(source) ?? false
    }

    private func anchorKey(_ source: TrackingSourceID, sample: Bool) -> TrackingSourceID {
        let key = sample ? "\(source.rawValue)#sample" : source.rawValue
        if TrackingSource.source(source)?.permission == .health {
            return TrackingSourceID("\(key)#\(dependencies.currentUserID.description)")
        }
        return TrackingSourceID(key)
    }

    public func status(for sourceID: TrackingSourceID) async -> SourceStatus? {
        guard let source = TrackingSource.source(sourceID) else { return nil }
        if sourceID == .focusTimer {
            return SourceStatus(
                source: source, availability: .available, authorization: .authorized, usingSampleData: false, lastSync: nil,
                isEnabled: true, lastSuccessfulSync: nil
            )
        }
        let enabled = await services.store.isSourceEnabled(sourceID)
        let lastSuccess = await services.store.lastSuccessfulSync(for: sourceID)
        let sample = await usesSample(sourceID)
        guard let provider = services.provider(for: sourceID, sample: sample) else {
            return SourceStatus(
                source: source,
                availability: .unsupported(reason: "Not available in this build"),
                authorization: .unavailable(reason: "Not available in this build"),
                usingSampleData: false,
                lastSync: nil,
                isEnabled: enabled,
                lastSuccessfulSync: lastSuccess
            )
        }
        return await SourceStatus(
            source: source,
            availability: provider.availability(for: sourceID),
            authorization: provider.authorization(for: sourceID),
            usingSampleData: sample,
            lastSync: services.store.anchor(for: anchorKey(sourceID, sample: sample))?.lastDataSync,
            isEnabled: enabled,
            lastSuccessfulSync: lastSuccess
        )
    }

    private var health: (any AppleHealthAuthorizing)? {
        services.providers.compactMap { $0 as? any AppleHealthAuthorizing }.first
    }

    public var isHealthAuthorizationFixture: Bool {
        health?.isFixture == true
    }

    public func healthAuthorizationStatus() async -> TrackingAuthorization {
        await health?.healthAuthorizationStatus() ?? .unavailable(reason: "Apple Health isn't available on this device.")
    }

    /// Asks for Apple Health access for only the readings `sources` need (onboarding passes the sources
    /// matched to the person's own commitments).
    public func connectAppleHealth(for sources: [TrackingSourceID]) async -> TrackingAuthorization {
        await services.healthAuthorizationGate.run {
            let current = await healthAuthorizationStatus()
            guard current.canAsk, let health else { return current }
            return await health.requestHealthAuthorization(for: sources)
        }
    }

    public func connectAppleHealth() async -> TrackingAuthorization {
        await services.healthAuthorizationGate.run {
            let current = await healthAuthorizationStatus()
            guard current.canAsk, let health else { return current }
            return await health.requestHealthAuthorization()
        }
    }

    /// Asks the system for access to one source. Only ever called from a button the user tapped.
    ///
    /// Turns the integration on and asks for what this one source needs, and nothing more: a
    /// source's own Health types are requested, never the whole of Health.
    @discardableResult
    public func connect(_ sourceID: TrackingSourceID) async -> TrackingAuthorization {
        await services.store.setSource(sourceID, enabled: true)
        guard let provider = services.provider(for: sourceID, sample: false) else {
            return .unavailable(reason: "Not available in this build")
        }
        let current = await provider.authorization(for: sourceID)
        // Never re-prompt after a decision; the UI points at Settings instead.
        guard current.canAsk else { return current }
        return await provider.requestAuthorization(for: sourceID)
    }

    /// Stops reading this integration and stops asking for it. Goals that used it keep their history
    /// and go on working with manual check-ins; the system permission is unchanged (only Settings
    /// can take that back).
    public func disconnect(_ sourceID: TrackingSourceID) async {
        await services.store.setSource(sourceID, enabled: false)
    }

    public func isEnabled(_ sourceID: TrackingSourceID) async -> Bool {
        await services.store.isSourceEnabled(sourceID)
    }

    /// Personal insights the person has switched on.
    public func enabledInsights() async -> Set<TrackingSourceID> {
        var result: Set<TrackingSourceID> = []
        for source in TrackingRegistry.personalInsightSources {
            if await services.store.isSourceEnabled(source) {
                result.insert(source)
            }
        }
        return result
    }

    private func trackedGoals() async -> [Goal] {
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        return goals.filter { goal in
            guard goal.tracking == .automaticWhenAuthorized, let source = goal.trackingSource, source != .focusTimer else { return false }
            return TrackingImporter.isSuitable(source, for: goal)
        }
    }

    /// - Parameter alsoReading: sources to read even though no goal is connected to them (a
    ///   dashboard module showing today's steps, say). Their readings are stored like any other and
    ///   never become progress on a goal.
    /// - Parameter skipIfSyncedWithin: automatic callers pass a window (say two minutes): a source that read
    ///   successfully that recently is not read again unless an observer reported new data for it. The
    ///   default, 0, always reads (a person pressing "Sync now").
    /// - Parameter sendingGroupDays: `false` reads everything but leaves the network send of group commitment
    ///   days to `sendGroupContributions` (Today runs it after first paint, never in its load).
    @discardableResult
    public func sync(
        alsoReading extra: Set<TrackingSourceID> = [], skipIfSyncedWithin: TimeInterval = 0, sendingGroupDays: Bool = true
    ) async -> Report {
        await services.gate.run {
            var report = await performSync(skipIfSyncedWithin: skipIfSyncedWithin)
            let linked = await groupSyncer?.linkedSources() ?? []
            await readQuietly(
                extra.union(enabledInsights()).union(linked), now: report.syncedAt, skipIfSyncedWithin: skipIfSyncedWithin
            )
            if sendingGroupDays {
                await sendGroupContributions(into: &report, ignoringBackoff: skipIfSyncedWithin == 0, window: skipIfSyncedWithin)
            }
            return report
        }
    }

    /// Sends group commitment days for the signed-in person, outside the tracking gate so a slow server never holds
    /// up reading the sources. The service has its own gate: two runs never overlap.
    @discardableResult
    public func sendGroupContributions(ignoringBackoff: Bool = false, window: TimeInterval = 120) async -> GroupContributionSyncReport {
        guard let syncer = groupSyncer else { return GroupContributionSyncReport() }
        let coordinator = self
        return await syncer.sync(
            sourceState: { source in await coordinator.groupSourceState(source) },
            ignoringBackoff: ignoringBackoff,
            recentWindow: window
        )
    }

    /// Hands the freshly read events to group commitments. Runs inside the sync gate, so it can't run twice at once.
    private func sendGroupContributions(into report: inout Report, ignoringBackoff: Bool, window: TimeInterval) async {
        guard let syncer = groupSyncer else { return }
        let coordinator = self
        let result = await syncer.sync(
            sourceState: { source in await coordinator.groupSourceState(source) },
            ignoringBackoff: ignoringBackoff,
            recentWindow: window
        )
        report.groupDaysSent = result.sent
        report.notes.append(contentsOf: result.notes)
    }

    /// Where a linked source stands right now: only `.ready` means anything is being counted from it.
    public func groupSourceState(_ source: TrackingSourceID) async -> GroupContributionSourceState {
        guard let status = await status(for: source) else { return .unavailable }
        if !status.isEnabled {
            return .turnedOff
        }
        if status.usingSampleData {
            return .unavailable
        }
        if status.isActive {
            return .ready
        }
        return status.needsSystemSettings || status.authorization.canAsk ? .accessOff : .unavailable
    }

    /// True when `source` read fine within `window` of `now` and nothing has told us it has more.
    /// Switching between real and sample data, or accounts, reads again: the anchor is per mode and account.
    private func isRecentlySynced(_ source: TrackingSourceID, sample: Bool, now: Date, window: TimeInterval) async -> Bool {
        guard window > 0, await !services.freshness.isDirty(source),
              await services.store.anchor(for: anchorKey(source, sample: sample)) != nil,
              let last = await services.store.lastSuccessfulSync(for: source) else { return false }
        let age = now.timeIntervalSince(last)
        return age >= 0 && age < window
    }

    /// Reads sources no goal uses. Skips anything unavailable or not connected, without comment:
    /// the module that asked says so itself.
    private func readQuietly(_ sources: Set<TrackingSourceID>, now: Date, skipIfSyncedWithin: TimeInterval) async {
        let tracked = await Set(trackedGoals().compactMap(\.trackingSource))
        for sourceID in sources.subtracting(tracked).sorted(by: { $0.rawValue < $1.rawValue }) where sourceID != .focusTimer {
            guard await services.store.isSourceEnabled(sourceID) else { continue }
            let sample = await usesSample(sourceID)
            if await isRecentlySynced(sourceID, sample: sample, now: now, window: skipIfSyncedWithin) {
                continue
            }
            guard let provider = services.provider(for: sourceID, sample: sample), await provider.availability(for: sourceID).isAvailable,
                  await provider.authorization(for: sourceID).mayHaveAccess else { continue }
            let key = anchorKey(sourceID, sample: sample)
            let healthOwner = TrackingSource.source(sourceID)?.permission == .health ? dependencies.currentUserID : nil
            await services.freshness.clear(sourceID)
            guard let batch = try? await provider.events(for: sourceID, since: services.store.anchor(for: key), now: now) else { continue }
            let scoped = batch.events.map { observation in
                var event = observation
                event.healthOwnerID = healthOwner
                return event
            }
            var anchor = batch.anchor
            anchor.lastDataSync = batch.events.isEmpty ? await services.store.anchor(for: key)?.lastDataSync : now
            await services.store.recordSync(events: scoped, anchor: anchor, anchorKey: key, at: now, for: sourceID)
        }
    }

    /// Yields whenever a connected source says it has something new (while the app is running).
    /// The caller syncs in response; nothing is read here.
    ///
    /// - The set of watched sources follows the goals: it is re-read every `goalRefresh`, starting
    ///   observers for newly connected sources and stopping those no goal uses any more.
    /// - Ticks are coalesced: any number arriving within `debounce` of the first produce one yield, so
    ///   launch (every source reporting at once) reloads once, not once per source.
    public func changes(debounce: Duration = .milliseconds(1500), goalRefresh: Duration = .seconds(30)) -> AsyncStream<Void> {
        let services = services
        let coordinator = self
        return AsyncStream { continuation in
            let coalescer = TickCoalescer()
            let task = Task {
                var running: [TrackingSourceID: Task<Void, Never>] = [:]
                defer { running.values.forEach { $0.cancel() } }
                while !Task.isCancelled {
                    var wanted = Set<TrackingSourceID>()
                    let linkedSources = await groupSyncer?.linkedSources() ?? []
                    for source in await Set(coordinator.trackedGoals().compactMap(\.trackingSource)).union(linkedSources) {
                        if await services.store.isSourceEnabled(source) {
                            wanted.insert(source)
                        }
                    }
                    for (source, observer) in running where !wanted.contains(source) {
                        observer.cancel()
                        running[source] = nil
                    }
                    for source in wanted where running[source] == nil {
                        guard let observing = services.providers
                            .first(where: { $0.sourceIDs.contains(source) && $0 is any TrackingChangeObserving })
                            .flatMap({ $0 as? any TrackingChangeObserving }) else { continue }
                        running[source] = Task {
                            for await _ in observing.changes(for: source) {
                                await services.freshness.markDirty(source)
                                guard await coalescer.begin() else { continue }
                                Task {
                                    try? await Task.sleep(for: debounce)
                                    await coalescer.finish()
                                    continuation.yield()
                                }
                            }
                        }
                    }
                    try? await Task.sleep(for: goalRefresh)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Re-checks saved places against where the device is now, so a missed exit is closed out.
    public func reconcilePlaces() async {
        guard let monitor = services.gymMonitor, await monitor.authorization().mayHaveAccess else { return }
        await monitor.monitor(services.store.gymSettings().locations)
    }

    private func performSync(skipIfSyncedWithin: TimeInterval) async -> Report {
        let now = dependencies.dateProvider.now()
        var report = Report(syncedAt: now)
        let goals = await trackedGoals()
        for sourceID in Set(goals.compactMap(\.trackingSource)).sorted(by: { $0.rawValue < $1.rawValue }) {
            let title = TrackingSource.source(sourceID)?.title ?? sourceID.rawValue
            guard await services.store.isSourceEnabled(sourceID) else {
                report.notes.append("\(title) is turned off in InIt. Manual check-ins still work.")
                continue
            }
            let sample = await usesSample(sourceID)
            // Read recently: don't ask the device again, but still give goals what is already stored. A goal
            // made a minute after the dashboard read today's steps counts them now, not after the next read.
            let readRecently = await isRecentlySynced(sourceID, sample: sample, now: now, window: skipIfSyncedWithin)
            guard let provider = services.provider(for: sourceID, sample: sample) else {
                report.notes.append("\(title) isn't available in this build.")
                continue
            }
            if case let .unsupported(reason) = await provider.availability(for: sourceID) {
                report.notes.append("\(title): \(reason)")
                continue
            }
            guard await provider.authorization(for: sourceID).mayHaveAccess else {
                report.notes.append("\(title) isn't connected. Manual check-ins still work.")
                continue
            }
            let key = anchorKey(sourceID, sample: sample)
            let healthOwner = TrackingSource.source(sourceID)?.permission == .health ? dependencies.currentUserID : nil
            if !readRecently {
                do {
                    await services.freshness.clear(sourceID)
                    let batch = try await provider.events(for: sourceID, since: services.store.anchor(for: key), now: now)
                    let scoped = batch.events.map { observation in
                        var event = observation
                        event.healthOwnerID = healthOwner
                        return event
                    }
                    var anchor = batch.anchor
                    anchor.lastDataSync = batch.events.isEmpty ? await services.store.anchor(for: key)?.lastDataSync : now
                    await services.store.recordSync(events: scoped, anchor: anchor, anchorKey: key, at: now, for: sourceID)
                    if batch.events.isEmpty {
                        // Health can lag behind the watch; the next read looks back over the last days again.
                        report.notes
                            .append(
                                "No new \(title.lowercased()) data yet. Health can take a while to sync, so this will fill in when it does."
                            )
                    }
                } catch {
                    // Offline or a failed read: keep what we have and try again next time.
                    report.notes.append("\(title): \((error as? any LocalizedError)?.errorDescription ?? "Couldn't read new data.")")
                    continue
                }
            }
            let events = await services.store.events(source: sourceID).filter { $0.isSample == sample && $0.healthOwnerID == healthOwner }
            for goal in goals where goal.trackingSource == sourceID {
                let existing = await Dictionary(
                    ((try? dependencies.goals.entries(for: goal.id)) ?? []).map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                // Read the goal again: it may have been edited (or switched source) while we were reading.
                guard let fresh = try? await dependencies.goals.goal(id: goal.id), fresh.trackingSource == sourceID,
                      fresh.tracking == .automaticWhenAuthorized, !fresh.isArchived else { continue }
                let imported = TrackingImporter.entries(from: events, for: fresh, now: now, calendar: dependencies.engine.calendar)
                var known = Array(existing.values)
                let replaceableVisits: Set<ProgressEntryID>
                if sourceID == .healthWorkouts, !sample, fresh.target.metric == .completion,
                   await services.store.gymSettings().countsVisits(for: fresh.id) {
                    let plan = await GymPickup.plan(
                        for: fresh,
                        visits: services.store.visits(),
                        workouts: events,
                        calendar: dependencies.engine.calendar,
                        now: now
                    )
                    replaceableVisits = Set(plan.superseded)
                } else {
                    replaceableVisits = []
                }
                var batch: [ProgressEntry] = []
                for entry in imported where existing[entry.id] != entry {
                    // A late workout may replace its visit. A manual check-off still answers the period.
                    let blockers = known.filter { !replaceableVisits.contains($0.id) }
                    guard !dependencies.engine.commitments.repeatsCompletion(entry, for: fresh, existing: blockers) else { continue }
                    batch.append(entry)
                    known.removeAll { $0.id == entry.id }
                    known.append(entry)
                }
                // One write for the goal, not one per day: after days away that is one save of the store, not dozens.
                if !batch.isEmpty, await (try? dependencies.goals.record(contentsOf: batch)) != nil {
                    report.recorded += batch.count
                }
            }
        }
        report.recorded += await pickUpGymVisits(goals, now: now)
        return report
    }

    /// Counts visits to a saved gym on the workout goals that asked for it. Runs after the sources
    /// are read, so a workout that arrived in this sync already accounts for the stay it overlaps.
    /// It does not depend on Health being connected: with no workouts to compare against, every
    /// qualifying stay simply counts.
    private func pickUpGymVisits(_ goals: [Goal], now: Date) async -> Int {
        let settings = await services.store.gymSettings()
        let chosen = goals.filter { settings.countsVisits(for: $0.id) && GymPickup.applies(to: $0) }
        guard !chosen.isEmpty, !settings.locations.isEmpty else { return 0 }
        let visits = await services.store.visits()
        let workouts = await services.store.events(source: .healthWorkouts).filter { $0.healthOwnerID == dependencies.currentUserID }
        var recorded = 0
        for goal in chosen {
            // Read the goal again: it may have been edited while the sources were being read.
            guard let fresh = try? await dependencies.goals.goal(id: goal.id), GymPickup.applies(to: fresh) else { continue }
            let existing = await Dictionary(
                ((try? dependencies.goals.entries(for: fresh.id)) ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            // A workout may supersede a visit only once the goal actually has its workout entry.
            let calendar = dependencies.engine.calendar
            let recordedWorkouts = workouts.filter { workout in
                TrackingImporter.entries(from: [workout], for: fresh, now: now, calendar: calendar)
                    .contains { existing[$0.id]?.source == .healthKit }
            }
            let plan = GymPickup.plan(for: fresh, visits: visits, workouts: recordedWorkouts, calendar: calendar, now: now)
            var known = Array(existing.values)
            for entry in plan.record where existing[entry.id] != entry {
                guard !dependencies.engine.commitments.repeatsCompletion(entry, for: fresh, existing: known) else { continue }
                if await (try? dependencies.goals.record(entry)) != nil {
                    recorded += 1
                    known.removeAll { $0.id == entry.id }
                    known.append(entry)
                }
            }
            for id in plan.superseded where existing[id] != nil {
                await dependencies.goalMaintenance?.deleteEntry(id: id)
            }
        }
        return recorded
    }

    /// Turning sample data off removes the progress it created, so nothing fake lingers.
    public func removeSampleProgress() async {
        guard let maintenance = dependencies.goalMaintenance else { return }
        let goals = await (try? dependencies.goals.goals(ownedBy: dependencies.currentUserID)) ?? []
        for goal in goals {
            let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
            for entry in entries where entry.note == "Sample data (development)" && entry.evidence == .unconfirmed {
                await maintenance.deleteEntry(id: entry.id)
            }
        }
    }
}
