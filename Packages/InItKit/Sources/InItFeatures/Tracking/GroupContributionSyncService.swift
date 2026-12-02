import Foundation
import InItCore
import InItFixtures

/// Where a linked source stands, as far as sending is concerned. Anything but `ready` sends nothing:
/// never a zero, and what was already shared stays shared.
public enum GroupContributionSourceState: Sendable, Hashable {
    case ready
    /// The person turned this integration off in InIt.
    case turnedOff
    /// Permission was withheld or taken back, or was never given.
    case accessOff
    /// Not on this device or build, or only sample data is available.
    case unavailable
}

public struct GroupContributionSyncReport: Sendable, Hashable {
    /// Days sent to the server and acknowledged.
    public var sent = 0
    /// One honest line per commitment that could not be fed, for the existing tracking status.
    public var notes: [String] = []
    /// The server could not be reached; the days stay queued.
    public var offline = false

    public init(sent: Int = 0, notes: [String] = [], offline: Bool = false) {
        self.sent = sent
        self.notes = notes
        self.offline = offline
    }
}

/// The one call the tracking coordinator makes after it has read the sources.
public protocol GroupContributionSyncing: Sendable {
    /// The sources this person's linked commitments read from, so the coordinator reads them (and observes
    /// them) even when no personal goal uses them.
    func linkedSources() async -> Set<TrackingSourceID>
    /// - Parameter ignoringBackoff: a person pressing "Sync now" retries failed days immediately.
    /// - Parameter recentWindow: reuse the commitments fetched within this many seconds instead of asking
    ///   the server again (local day values are always recomputed).
    func sync(
        sourceState: @escaping @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport
}

/// Sends the signed-in user's derived daily contributions for the commitments they feed automatically.
///
/// For each commitment where the user is joined, linked to an automatic source and has agreed to feed it:
/// plan the days from the local tracking store (`GroupContributionPlanner`), send only the days that differ
/// from what the server last acknowledged (`GroupContributionOutbox`), and remember the acknowledgement.
/// Failed sends stay queued with exponential backoff; a refusal about the member's standing (not a participant,
/// removed, ended, no consent, not allowed) is terminal for that commitment until that standing changes. A refused
/// single day (`invalidValue`) is only skipped and retried later. Everything is keyed by user id.
enum GroupContributionFetchError: Error {
    case waiting
}

public struct GroupContributionSyncService: GroupContributionSyncing {
    private let userID: UserID
    private let repository: any GroupCommitmentRepository
    private let links: any GroupCommitmentTrackingLinking
    private let tracking: any TrackingStore
    private let outbox: any GroupContributionOutboxStoring
    private let now: @Sendable () -> Date
    private let deviceTimeZoneID: @Sendable () -> String
    private let gate = SerialGate()
    private let cache = Cache()

    /// The commitments and the member's standing in them, as the server last said.
    actor Cache {
        struct Item: Sendable {
            let commitment: GroupCommitment
            let participation: CommitmentParticipation?
        }

        var fetchedAt: Date?
        var items: [GroupCommitmentID: Item] = [:]
        /// After a failed fetch nothing asks the server again until this time (the outbox backoff, doubling to a cap).
        var fetchFailures = 0
        var fetchRetryAfter: Date?

        func store(_ items: [GroupCommitmentID: Item], at date: Date) {
            self.items = items
            fetchedAt = date
            fetchFailures = 0
            fetchRetryAfter = nil
        }

        func failed(at date: Date) {
            fetchFailures += 1
            fetchRetryAfter = date.addingTimeInterval(GroupContributionOutbox.backoff(afterFailures: fetchFailures))
        }

        func mustWait(now: Date) -> Bool {
            guard let fetchRetryAfter else { return false }
            return fetchRetryAfter > now
        }

        /// The next run asks the server again (the member's standing may have changed).
        func invalidate() {
            fetchedAt = nil
        }

        func fresh(now: Date, window: TimeInterval) -> [GroupCommitmentID: Item]? {
            guard window > 0, let fetchedAt, now.timeIntervalSince(fetchedAt) >= 0, now.timeIntervalSince(fetchedAt) < window else {
                return nil
            }
            return items
        }
    }

    public init(
        userID: UserID,
        repository: any GroupCommitmentRepository,
        links: any GroupCommitmentTrackingLinking,
        tracking: any TrackingStore,
        outbox: any GroupContributionOutboxStoring,
        now: @escaping @Sendable () -> Date = { Date() },
        deviceTimeZoneID: @escaping @Sendable () -> String = { TimeZone.current.identifier }
    ) {
        self.userID = userID
        self.repository = repository
        self.links = links
        self.tracking = tracking
        self.outbox = outbox
        self.now = now
        self.deviceTimeZoneID = deviceTimeZoneID
    }

    public func linkedSources() async -> Set<TrackingSourceID> {
        await Set(links.links(for: userID).compactMap(\.source))
    }

    public func sync(
        sourceState: @escaping @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport {
        let copy = self
        return await gate.run {
            await copy.run(sourceState: sourceState, ignoringBackoff: ignoringBackoff, recentWindow: recentWindow)
        }
    }

    // MARK: Run

    /// A fingerprint of the member's standing: when it changes, a refusal no longer applies.
    private static func fingerprint(_ p: CommitmentParticipation) -> String {
        "\(p.state.rawValue)|\(p.timeZoneID)|\(p.settings.sharing.rawValue)|\(p.settings.competitiveConsent)|"
            + "\(p.settings.individualDailyTarget.map { String($0) } ?? "-")|\(p.exitDay?.key ?? "-")"
    }

    /// One list call, then one narrow participation read for each commitment that is fed automatically. Commitments
    /// that are only counted by hand are never read here.
    private func fetch(
        now: Date, window: TimeInterval, automatic: Set<GroupCommitmentID>, ignoringBackoff: Bool
    ) async throws -> [GroupCommitmentID: Cache.Item] {
        if let cached = await cache.fresh(now: now, window: window), automatic.isSubset(of: Set(cached.keys)) {
            return cached
        }
        if !ignoringBackoff, await cache.mustWait(now: now) {
            throw GroupContributionFetchError.waiting
        }
        do {
            var items: [GroupCommitmentID: Cache.Item] = [:]
            for commitment in try await repository.commitments(viewer: userID, circleID: nil) where automatic.contains(commitment.id) {
                items[commitment.id] = try await Cache.Item(
                    commitment: commitment, participation: repository.participation(in: commitment.id, viewer: userID)
                )
            }
            await cache.store(items, at: now)
            return items
        } catch {
            await cache.failed(at: now)
            throw error
        }
    }

    /// The events this person may feed from `source`: their own readings, never sample data.
    private func events(for source: TrackingSourceID) async -> [TrackingEvent] {
        let owner: UserID? = TrackingSource.source(source)?.permission == .health ? userID : nil
        return await tracking.events(source: source).filter { !$0.isSample && $0.healthOwnerID == owner }
    }

    private func run(
        sourceState: @Sendable (TrackingSourceID) async -> GroupContributionSourceState,
        ignoringBackoff: Bool,
        recentWindow: TimeInterval
    ) async -> GroupContributionSyncReport {
        var report = GroupContributionSyncReport()
        let moment = now()
        let user = userID
        let linked = await links.links(for: user).filter { $0.userID == user }
        // A commitment whose link is gone (or switched to by hand) stops being fed and forgets its outbox.
        let automatic = Dictionary(
            linked.compactMap { link in link.source.map { (link.commitmentID, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let stale = await outbox.outbox(for: user).commitments.keys.filter { key in
            !automatic.keys.contains { GroupContributionOutbox.key($0) == key }
        }
        let zone = deviceTimeZoneID()
        await outbox.update(for: user) { box in
            for key in stale {
                box.commitments[key] = nil
            }
            if !automatic.isEmpty {
                box.recordZone(zone, at: moment)
            }
        }
        guard !automatic.isEmpty else { return report }

        let items: [GroupCommitmentID: Cache.Item]
        do {
            items = try await fetch(
                now: moment, window: recentWindow, automatic: Set(automatic.keys), ignoringBackoff: ignoringBackoff
            )
        } catch {
            report.offline = true
            return report
        }
        let eras = await outbox.outbox(for: user).zoneEras

        for (id, source) in automatic.sorted(by: { $0.key.rawValue.uuidString < $1.key.rawValue.uuidString }) {
            // Gone from the server's list (removed, deleted) or closed: stop and forget.
            guard let item = items[id], let participation = item.participation else {
                await outbox.update(for: user) { $0.purge(id) }
                continue
            }
            let commitment = item.commitment
            if commitment.completedAt != nil || !commitment.isOpen(now: moment)
                || [.left, .removed, .invited].contains(participation.state) {
                await outbox.update(for: user) { $0.purge(id) }
                continue
            }
            guard participation.state == .joined else { continue } // paused: wait, keep what was sent
            let title = commitment.title

            var entry = await outbox.outbox(for: user).entry(id)
            let fingerprint = Self.fingerprint(participation)
            if let suspended = entry.suspendedFingerprint {
                if suspended == fingerprint {
                    report.notes.append("\(title): the group isn't taking new days from you right now.")
                    continue
                }
                entry.suspendedFingerprint = nil
                entry.failureCount = 0
                entry.retryAfter = nil
            }
            if !ignoringBackoff, let retry = entry.retryAfter, retry > moment {
                continue
            }

            let state = await sourceState(source)
            guard state == .ready else {
                let name = TrackingSource.source(source)?.title ?? "The source"
                let why = switch state {
                case .turnedOff: "is turned off in InIt"
                case .accessOff: "isn't connected"
                default: "isn't available"
                }
                // Nothing is sent, and never a zero: what the group already has stays.
                report.notes.append("\(name) \(why), so \(title) isn't being filled in automatically. What you shared stays.")
                continue
            }

            let memberToday = MemberCalendar.localDay(of: moment, timeZoneID: participation.timeZoneID)
            let plan = await GroupContributionPlanner.plan(.init(
                commitment: commitment, userID: user, participation: participation, source: source,
                events: events(for: source), zoneEras: eras, now: moment, latestDay: memberToday,
                allowsAutomaticSharing: true, isLimit: false
            ))
            let deviceToday = MemberCalendar.localDay(of: moment, timeZoneID: eras.last?.timeZoneID ?? participation.timeZoneID)
            let due = GroupContributionPlanner.changes(plan, acknowledged: entry.acknowledged, today: min(memberToday, deviceToday))
            guard !due.isEmpty else {
                let unchanged = entry
                await outbox.update(for: user) { $0.setEntry(unchanged, for: id) }
                continue
            }

            var acknowledged = entry.acknowledged
            var failed = false
            var refused = false
            for day in due {
                let contribution = day.contribution(commitmentID: id, userID: user, recordedAt: moment)
                do {
                    try await repository.contribute(contribution, viewer: user)
                    acknowledged[day.day.key] = AcknowledgedContributionDay(value: day.value, completed: day.completed)
                    report.sent += 1
                } catch let error as GroupCommitmentError {
                    switch error {
                    case .notParticipant, .removed, .ended, .notConsenting, .notAllowed:
                        // The server said no for a reason about the member's standing: terminal until it changes.
                        refused = true
                    case .invalidValue:
                        // The server answers `false` for transient reasons too (a day it does not count yet near
                        // midnight, the per-day cap). Skip this day, keep the others, retry later with backoff,
                        // and look at the member's standing again on the next run.
                        failed = true
                        await cache.invalidate()
                        continue
                    default:
                        failed = true
                    }
                    break
                } catch {
                    failed = true
                    report.offline = true
                    break
                }
            }
            entry.acknowledged = acknowledged
            if refused {
                entry.suspendedFingerprint = fingerprint
                entry.retryAfter = nil
            } else if failed {
                entry.failureCount += 1
                entry.retryAfter = moment.addingTimeInterval(GroupContributionOutbox.backoff(afterFailures: entry.failureCount))
            } else {
                entry.failureCount = 0
                entry.retryAfter = nil
            }
            let saved = entry
            await outbox.update(for: user) { $0.setEntry(saved, for: id) }
        }
        return report
    }
}
