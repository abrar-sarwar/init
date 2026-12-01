import Foundation

public enum CommitmentAction: Sendable, Hashable {
    /// Owner/admin only (the creator, for a commitment that belongs to no circle).
    case invite
    case remove
    case end
    /// Any member, on themselves.
    case leave
    case pause
    case setRestDay
    case contribute
    case changeSharing
}

/// Who may do what, and how a member's state moves. Pure, so the in-memory store and the tests share
/// exactly the rules the server enforces.
public enum CommitmentPolicy {
    public static func isAdminAction(_ action: CommitmentAction) -> Bool {
        switch action {
        case .invite, .remove, .end: true
        default: false
        }
    }

    /// `circleRole` is the actor's role in the commitment's circle (`nil`: not a member, or no circle).
    public static func allows(_ action: CommitmentAction, circleRole: CircleMembershipRole?, isCreator: Bool, circleBound: Bool) -> Bool {
        guard isAdminAction(action) else { return true }
        if circleBound {
            return circleRole == .owner || circleRole == .admin
        }
        return isCreator
    }

    // MARK: Moves between states

    /// An invited person accepts, or a person who left comes back (their original join date and past
    /// contributions are kept, so leaving and returning can't reset a score). Removed people stay out.
    public static func join(
        _ participation: CommitmentParticipation,
        settings: ParticipationSettings,
        commitment: GroupCommitment,
        now: Date
    ) throws -> CommitmentParticipation {
        guard commitment.isOpen(now: now) else { throw GroupCommitmentError.ended }
        guard participation.state != .removed else { throw GroupCommitmentError.removed }
        guard participation.state == .invited || participation.state == .left else { throw GroupCommitmentError.invalidTransition }
        var result = participation
        result.settings = try validated(settings, commitment: commitment)
        result.state = .joined
        result.exitDay = nil
        return result
    }

    public static func updateSettings(
        _ participation: CommitmentParticipation,
        to settings: ParticipationSettings,
        commitment: GroupCommitment
    ) throws -> CommitmentParticipation {
        guard participation.state == .joined || participation.state == .paused else { throw GroupCommitmentError.notParticipant }
        var result = participation
        result.settings = try validated(settings, commitment: commitment)
        return result
    }

    private static func validated(_ settings: ParticipationSettings, commitment: GroupCommitment) throws -> ParticipationSettings {
        guard MemberCalendar.isValid(timeZoneID: settings.timeZoneID) else { throw GroupCommitmentError.invalidTimeZone }
        if let own = settings.individualDailyTarget, !(own.isFinite && own > 0) {
            throw GroupCommitmentError.invalidTarget
        }
        var result = settings
        // Consent to ranking exists only where ranking can happen.
        if commitment.competitiveMetric == nil {
            result.competitiveConsent = false
        }
        // A personal-only metric never shows an amount, whatever was asked.
        if commitment.metric.sharing == .personalOnly {
            result.sharing = .completionOnly
        }
        // Agreeing to be ranked means sharing the numbers the ranking is made of.
        if result.competitiveConsent {
            result.sharing = .amount
        }
        return result
    }

    public static func setPaused(_ paused: Bool, _ participation: CommitmentParticipation, now: Date) throws -> CommitmentParticipation {
        var result = participation
        let today = participation.today(now: now)
        switch (paused, participation.state) {
        case (true, .joined):
            result.state = .paused
            result.pauses.append(DaySpan(from: today))
        case (false, .paused):
            result.state = .joined
            if let index = result.pauses.lastIndex(where: { $0.through == nil }) {
                result.pauses[index].through = today.adding(days: -1)
                // Resuming the same day it was paused leaves no paused day at all.
                if result.pauses[index].through! < result.pauses[index].from {
                    result.pauses.remove(at: index)
                }
            }
        default:
            throw GroupCommitmentError.invalidTransition
        }
        return result
    }

    public static func leave(_ participation: CommitmentParticipation, now: Date) throws -> CommitmentParticipation {
        guard [.joined, .paused, .invited].contains(participation.state) else { throw GroupCommitmentError.invalidTransition }
        var result = participation
        if participation.state != .invited {
            result.exitDay = participation.today(now: now)
        }
        result.state = .left
        return closingPause(result, now: now)
    }

    public static func remove(_ participation: CommitmentParticipation, now: Date) throws -> CommitmentParticipation {
        guard participation.state != .removed else { throw GroupCommitmentError.invalidTransition }
        var result = participation
        if participation.state != .invited {
            result.exitDay = participation.today(now: now)
        }
        result.state = .removed
        return closingPause(result, now: now)
    }

    private static func closingPause(_ participation: CommitmentParticipation, now: Date) -> CommitmentParticipation {
        var result = participation
        if let index = result.pauses.lastIndex(where: { $0.through == nil }) {
            result.pauses[index].through = result.today(now: now)
        }
        return result
    }

    /// Rest days are set for today or later, never to repair a missed day, and no more than the
    /// commitment allows in any one week.
    public static func setRestDay(
        _ day: LocalDay,
        isRest: Bool,
        _ participation: CommitmentParticipation,
        commitment: GroupCommitment,
        now: Date
    ) throws -> CommitmentParticipation {
        guard participation.state == .joined || participation.state == .paused else { throw GroupCommitmentError.notParticipant }
        guard day >= commitment.startDay, day <= commitment.endDay else { throw GroupCommitmentError.invalidDates }
        var result = participation
        if !isRest {
            // Taking a rest day back is also only for days that haven't passed.
            guard day >= participation.today(now: now) else { throw GroupCommitmentError.invalidTransition }
            result.restDays.remove(day)
            return result
        }
        guard day >= participation.today(now: now) else { throw GroupCommitmentError.invalidTransition }
        let week = day.weekStart
        let inWeek = participation.restDays.filter { $0.weekStart == week && $0 != day }.count
        guard inWeek < commitment.restDaysPerWeek else { throw GroupCommitmentError.restDayLimit }
        result.restDays.insert(day)
        return result
    }

    /// The server's checks on a contribution, in one place. Returns the contribution as it may be stored.
    public static func accepted(
        _ contribution: CommitmentContribution,
        from participation: CommitmentParticipation?,
        commitment: GroupCommitment,
        now: Date
    ) throws -> CommitmentContribution {
        guard let participation, participation.accountDeleted == false else { throw GroupCommitmentError.notParticipant }
        guard participation.state == .joined else {
            throw participation.state == .removed ? GroupCommitmentError.removed : GroupCommitmentError.notParticipant
        }
        guard commitment.completedAt == nil else { throw GroupCommitmentError.ended }
        guard commitment.isOpen(now: now) else { throw GroupCommitmentError.ended }
        guard contribution.day >= commitment.startDay, contribution.day <= commitment.endDay,
              contribution.day <= participation.today(now: now) else { throw GroupCommitmentError.invalidDates }
        guard contribution.value.isFinite, contribution.value >= 0, contribution.value <= CommitmentContribution.maxValue else {
            throw GroupCommitmentError.invalidValue
        }
        switch commitment.metric.sharing {
        case .personalOnly:
            // Only done or not done may be sent, never the number.
            guard contribution.value == 0 else { throw GroupCommitmentError.metricNotShareable }
        case .collectiveOnly, .competitiveEligible:
            break
        }
        if commitment.mode == .competitive, !participation.settings.competitiveConsent {
            throw GroupCommitmentError.notConsenting
        }
        return contribution
    }
}
