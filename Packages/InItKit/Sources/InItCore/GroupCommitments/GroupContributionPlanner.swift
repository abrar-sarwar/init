import Foundation

// Automatic group contributions (ADR 0021). Everything here is pure: it turns the member's own,
// device-local tracking events into the one derived number per local day the server may hold. Raw
// readings, sample ids, device names and timestamps finer than a day never leave this file's output.

/// A time zone the device was in from `since` on. Kept so a day measured in one zone stays on that day
/// after the person travels.
public struct ContributionZoneEra: Sendable, Codable, Hashable {
    public let since: Date
    public let timeZoneID: String

    public init(since: Date, timeZoneID: String) {
        self.since = since
        self.timeZoneID = timeZoneID
    }
}

/// Why a plan is empty. Never shown as an accusation: it is for the status line and for tests.
public enum ContributionSkipReason: String, Sendable, Hashable, Codable {
    /// The commitment is filled in by hand (or has no link).
    case manualLink
    /// The member never agreed to feed this commitment automatically.
    case noConsent
    /// An "at most" limit is kept by doing less; it is never added up or ranked.
    case limitMetric
    /// Not joined (invited, paused, left, removed) or the account is gone.
    case notTakingPart
    /// Ranked commitment, but the member did not agree to be ranked or the source can't be ranked.
    case notRankable
    /// Ended, completed, or no day of the commitment is open to this member yet.
    case outsideWindow
}

/// One derived day, in the commitment's own unit. The only shape a plan has.
public struct PlannedContributionDay: Sendable, Codable, Hashable {
    public let day: LocalDay
    /// Zero for a personal-only metric, which carries a tick and never a number.
    public let value: Double
    public let completed: Bool

    public init(day: LocalDay, value: Double, completed: Bool) {
        self.day = day
        self.value = value
        self.completed = completed
    }

    public func contribution(commitmentID: GroupCommitmentID, userID: UserID, recordedAt: Date) -> CommitmentContribution {
        CommitmentContribution(
            commitmentID: commitmentID, userID: userID, day: day, value: value, completed: completed, recordedAt: recordedAt
        )
    }
}

public struct GroupContributionPlan: Sendable, Hashable {
    /// Ascending by day. At most one per day.
    public let days: [PlannedContributionDay]
    public let skipped: ContributionSkipReason?

    public init(days: [PlannedContributionDay] = [], skipped: ContributionSkipReason? = nil) {
        self.days = days
        self.skipped = skipped
    }
}

/// What the server last acknowledged for one day.
public struct AcknowledgedContributionDay: Sendable, Codable, Hashable {
    public let value: Double
    public let completed: Bool

    public init(value: Double, completed: Bool) {
        self.value = value
        self.completed = completed
    }
}

/// Automatic aggregate or manual amount, never both: the server holds one number per member per day.
public enum GroupContributionPrecedence {
    /// A commitment linked to an automatic source is fed by the aggregate of that source alone.
    public static func allowsAutomatic(_ link: GroupCommitmentTrackingLink?) -> Bool {
        link?.source != nil
    }

    /// Manual check-ins are for commitments linked by hand (or not linked at all). On a linked automatic
    /// source a manual amount would be overwritten by the next sync and could otherwise double count.
    public static func allowsManual(_ link: GroupCommitmentTrackingLink?) -> Bool {
        link?.source == nil
    }
}

public enum GroupContributionPlanner {
    /// Days older than this (counted back from the member's today) may no longer be revised once sent.
    public static let revisionWindowDays = 7

    public struct Input: Sendable {
        public var commitment: GroupCommitment
        public var userID: UserID
        public var participation: CommitmentParticipation
        /// The member's own link for this commitment. `nil` source is by hand.
        public var source: TrackingSourceID?
        /// This person's local events for that source. Other sources are ignored.
        public var events: [TrackingEvent]
        /// The device's time zones over time, oldest first. Empty falls back to the member's commitment zone.
        public var zoneEras: [ContributionZoneEra]
        public var now: Date
        /// An extra ceiling on the last day sent (the server's idea of the member's today).
        public var latestDay: LocalDay?
        /// Whether the member agreed to feed this commitment from the source (the link is that choice).
        public var allowsAutomaticSharing: Bool
        /// An "at most" commitment.
        public var isLimit: Bool

        public init(
            commitment: GroupCommitment, userID: UserID, participation: CommitmentParticipation, source: TrackingSourceID?,
            events: [TrackingEvent], zoneEras: [ContributionZoneEra] = [], now: Date, latestDay: LocalDay? = nil,
            allowsAutomaticSharing: Bool = true, isLimit: Bool = false
        ) {
            self.commitment = commitment
            self.userID = userID
            self.participation = participation
            self.source = source
            self.events = events
            self.zoneEras = zoneEras
            self.now = now
            self.latestDay = latestDay
            self.allowsAutomaticSharing = allowsAutomaticSharing
            self.isLimit = isLimit
        }
    }

    // MARK: Plan

    public static func plan(_ input: Input) -> GroupContributionPlan {
        let commitment = input.commitment
        let participation = input.participation
        guard let source = input.source else { return GroupContributionPlan(skipped: .manualLink) }
        guard input.allowsAutomaticSharing else { return GroupContributionPlan(skipped: .noConsent) }
        guard !input.isLimit else { return GroupContributionPlan(skipped: .limitMetric) }
        guard participation.state == .joined, !participation.accountDeleted, participation.userID == input.userID,
              participation.commitmentID == commitment.id else {
            return GroupContributionPlan(skipped: .notTakingPart)
        }
        guard commitment.completedAt == nil, commitment.isOpen(now: input.now) else {
            return GroupContributionPlan(skipped: .outsideWindow)
        }

        // A source only ever gets stricter: the commitment's class and the source's own class both apply.
        let registry = TrackingRegistry.sharing(of: source)
        let personalOnly = commitment.metric.sharing == .personalOnly || registry == .personalOnly
        if commitment.mode == .competitive {
            guard participation.settings.competitiveConsent, commitment.competitiveMetric != nil,
                  SharingPolicy.mayContribute(source: source, consent: true, to: .individualRanking) else {
                return GroupContributionPlan(skipped: .notRankable)
            }
        }
        if personalOnly {
            guard SharingPolicy.mayContribute(source: source, consent: true, to: .completionTick) else {
                return GroupContributionPlan(skipped: .noConsent)
            }
        } else {
            let use: ShareUse = commitment.mode == .together ? .sharedTotal : .completionTick
            guard SharingPolicy.mayContribute(source: source, consent: true, to: use) else {
                return GroupContributionPlan(skipped: .noConsent)
            }
        }

        let memberZone = participation.timeZoneID
        let eras = input.zoneEras.sorted { $0.since < $1.since }
        let currentZone = eras.last?.timeZoneID ?? memberZone
        var last = min(commitment.endDay, MemberCalendar.localDay(of: input.now, timeZoneID: currentZone))
        if let ceiling = input.latestDay {
            last = min(last, ceiling)
        }
        if let exit = participation.exitDay {
            last = min(last, exit)
        }
        let joined = MemberCalendar.localDay(of: participation.joinedAt, timeZoneID: memberZone)
        let first = max(commitment.startDay, joined)
        guard first <= last else { return GroupContributionPlan(skipped: .outsideWindow) }

        let target = participation.settings.individualDailyTarget ?? commitment.dailyTarget
        let cap = min(
            CommitmentContribution.maxValue,
            max(commitment.dailyTarget, participation.settings.individualDailyTarget ?? 0) * 10
        )
        // Completion-only outside a shared total: the amount is never needed, so it is never sent (a kept day still counts).
        let tickOnly = participation.settings.sharing == .completionOnly && commitment.mode != .together
        let totals = dayTotals(
            events: input.events, source: source, unitLabel: commitment.metric.unitLabel, eras: eras, fallbackZone: memberZone
        )

        var days: [PlannedContributionDay] = []
        for (day, total) in totals.sorted(by: { $0.key < $1.key }) {
            guard day >= first, day <= last, !participation.pauses.contains(where: { $0.contains(day) }) else { continue }
            let rounded = (total * 1000).rounded() / 1000
            guard rounded > 0 else { continue }
            let completed = rounded >= target
            if personalOnly || tickOnly {
                // Never the number, and never a day that fell short: only that the day was kept.
                guard completed else { continue }
                days.append(PlannedContributionDay(day: day, value: 0, completed: true))
            } else {
                // `cap` is the storage cap, not a verdict: a day above it is stored at the cap and still counts in full.
                days.append(PlannedContributionDay(day: day, value: min(rounded, cap), completed: completed))
            }
        }
        return GroupContributionPlan(days: days)
    }

    /// The days whose value differs from what the server last acknowledged. A day never sent is always
    /// included; a day already sent may be revised (up or down) only within the revision window.
    public static func changes(
        _ plan: GroupContributionPlan,
        acknowledged: [String: AcknowledgedContributionDay],
        today: LocalDay
    ) -> [PlannedContributionDay] {
        plan.days.filter { planned in
            guard let known = acknowledged[planned.day.key] else { return true }
            guard known.value != planned.value || known.completed != planned.completed else { return false }
            return today.days(since: planned.day) <= revisionWindowDays
        }
    }

    // MARK: Day totals

    /// The zone the device was in at `instant`.
    static func zone(at instant: Date, eras: [ContributionZoneEra], fallback: String) -> String {
        guard !eras.isEmpty else { return fallback }
        return eras.last { $0.since <= instant }?.timeZoneID ?? eras[0].timeZoneID
    }

    /// The calendar day a whole-day observation names ("day-2026-12-01", "night-2026-12-01").
    static func namedDay(of event: TrackingEvent) -> (prefix: String, day: LocalDay)? {
        for prefix in ["day", "night"] where event.dedupKey.hasPrefix(prefix + "-") {
            let rest = String(event.dedupKey.dropFirst(prefix.count + 1))
            if DayKey(rawValue: rest).isValid, let day = LocalDay(key: rest) {
                return (prefix, day)
            }
        }
        return nil
    }

    static func dayTotals(
        events: [TrackingEvent], source: TrackingSourceID, unitLabel: String, eras: [ContributionZoneEra], fallbackZone: String
    ) -> [LocalDay: Double] {
        var wholeDay: [String: (day: LocalDay, value: Double)] = [:]
        var discrete: [String: (day: LocalDay, value: Double, periodEnd: Date)] = [:]
        for event in events where event.sourceID == source && !event.isSample {
            guard event.measurement.isFinite, event.measurement > 0, let value = value(of: event, unitLabel: unitLabel) else { continue }
            if let named = namedDay(of: event) {
                // One reading per day: a later, revised reading replaces it instead of adding to it.
                let key = "\(named.prefix)|\(named.day.key)"
                if let existing = wholeDay[key], existing.value >= value {
                    continue
                }
                wholeDay[key] = (named.day, value)
            } else {
                let zoneID = zone(at: event.timestamp, eras: eras, fallback: fallbackZone)
                let day = MemberCalendar.localDay(of: event.timestamp, timeZoneID: zoneID)
                // The same observation twice counts once.
                if let existing = discrete[event.dedupIdentity], existing.periodEnd >= event.periodEnd {
                    continue
                }
                discrete[event.dedupIdentity] = (day, value, event.periodEnd)
            }
        }
        var totals: [LocalDay: Double] = [:]
        for entry in wholeDay.values {
            totals[entry.day, default: 0] += entry.value
        }
        for entry in discrete.values {
            totals[entry.day, default: 0] += entry.value
        }
        return totals
    }

    /// The event's amount in the commitment's own unit, or `nil` when the units don't line up. Incompatible
    /// units are dropped rather than coerced into a misleading number.
    public static func value(of event: TrackingEvent, unitLabel: String) -> Double? {
        let label = unitLabel.lowercased().trimmingCharacters(in: .whitespaces)
        let amount = event.measurement
        switch event.unit {
        case .steps:
            return label.isEmpty || label.contains("step") ? amount : nil
        case .count, .ratio:
            return amount
        case .meters:
            return TrackingImporter.distanceFactor(label).map { amount / $0 }
        case .seconds:
            if label.hasPrefix("hour") || label.hasPrefix("hr") || label == "h" {
                return amount / 3600
            }
            if label.hasPrefix("min") {
                return amount / 60
            }
            if label.hasPrefix("sec") || label == "s" {
                return amount
            }
            return nil
        case .kilocalories:
            return label.contains("kcal") || label.contains("calor") ? amount : nil
        case .beatsPerMinute, .milliseconds, .mlPerKgMin:
            // Body readings are never a group's business.
            return nil
        }
    }
}
