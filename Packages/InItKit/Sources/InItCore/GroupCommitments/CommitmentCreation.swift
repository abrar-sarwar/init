import Foundation

// Creating a group commitment (ADR 0022): what can be tracked, who may start which mode, and the draft that
// turns a few taps into a valid `GroupCommitment`. Pure, so the view model, the tests and the server rules
// (`create_group_commitment`, migration 0021) all say the same thing.

/// One thing a group can keep, in plain words. `source` is what the metric IS (it decides how far the numbers
/// may travel); `autoSource` is what can feed it for a person automatically. By hand is always available.
public struct CommitmentKind: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let category: GoalCategory
    public let source: TrackingSourceID?
    public let tags: Set<SensitiveMetricTag>
    public let unitLabel: String
    public let defaultDailyTarget: Double
    /// How much one tap of the target stepper moves.
    public let step: Double
    /// Plain-language line for the "counts by itself" option. `nil` when there is nothing automatic.
    public let automaticDescription: String?

    public init(
        id: String, title: String, symbolName: String, category: GoalCategory, source: TrackingSourceID?,
        tags: Set<SensitiveMetricTag> = [], unitLabel: String, defaultDailyTarget: Double, step: Double,
        automaticDescription: String? = nil
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.category = category
        self.source = source
        self.tags = tags
        self.unitLabel = unitLabel
        self.defaultDailyTarget = defaultDailyTarget
        self.step = step
        self.automaticDescription = automaticDescription
    }

    public var metric: CommitmentMetric {
        CommitmentMetric(source: source, category: category, tags: tags, unitLabel: unitLabel)
    }

    /// The source that can count this by itself for a person, when there is one.
    public var automaticSource: TrackingSourceID? {
        automaticDescription == nil ? nil : source
    }

    /// Done or not done only: the number is never shared (sleep, energy and the like).
    public var isTickOnly: Bool {
        metric.sharing == .personalOnly
    }

    /// Ranking needs something the server can classify as comparable, and never a personal or sensitive one.
    public var supportsRanking: Bool {
        source != nil && metric.rankingRefusal == nil
    }

    /// Why this can't be a friendly competition, in words fit for the person. `nil` when it can.
    public var rankingExplanation: String? {
        guard source != nil else {
            return "Rankings need something InIt can count for you, so this one is for doing together or side by side."
        }
        return metric.rankingRefusal
    }

    public static let steps = CommitmentKind(
        id: "steps", title: "Steps", symbolName: "figure.walk", category: .fitness, source: .healthSteps,
        unitLabel: "steps", defaultDailyTarget: 8000, step: 1000, automaticDescription: "Counts your steps by itself."
    )
    public static let workouts = CommitmentKind(
        id: "workouts", title: "Workouts", symbolName: "figure.run", category: .fitness, source: .healthWorkouts,
        unitLabel: "workouts", defaultDailyTarget: 1, step: 1, automaticDescription: "Counts your workouts by itself."
    )
    public static let distance = CommitmentKind(
        id: "distance", title: "Distance", symbolName: "point.topleft.down.to.point.bottomright.curvepath", category: .fitness,
        source: .healthDistance, unitLabel: "km", defaultDailyTarget: 3, step: 1,
        automaticDescription: "Adds up the distance you cover by itself."
    )
    public static let exerciseMinutes = CommitmentKind(
        id: "exercise-minutes", title: "Exercise minutes", symbolName: "flame", category: .fitness, source: .healthExerciseMinutes,
        unitLabel: "minutes", defaultDailyTarget: 30, step: 5, automaticDescription: "Counts your exercise minutes by itself."
    )
    public static let focus = CommitmentKind(
        id: "focus", title: "Focus time", symbolName: "timer", category: .personalProjects, source: .focusTimer,
        unitLabel: "minutes", defaultDailyTarget: 25, step: 5, automaticDescription: "Counts the time you lock in with InIt."
    )
    public static let mindful = CommitmentKind(
        id: "mindful", title: "Mindful minutes", symbolName: "leaf", category: .wellness, source: .healthMindfulMinutes,
        unitLabel: "minutes", defaultDailyTarget: 10, step: 5, automaticDescription: "Counts your mindful minutes by itself."
    )
    public static let sleep = CommitmentKind(
        id: "sleep", title: "Sleep", symbolName: "bed.double", category: .sleep, source: .healthSleep, tags: [.sleep],
        unitLabel: "hours", defaultDailyTarget: 7, step: 0.5,
        automaticDescription: "Counts a night when you sleep at least your target hours. Only done or not done is shared."
    )
    public static let reading = CommitmentKind(
        id: "reading", title: "Reading", symbolName: "book", category: .reading, source: nil,
        unitLabel: "days", defaultDailyTarget: 1, step: 1
    )
    public static let byHand = CommitmentKind(
        id: "by-hand", title: "Something else", symbolName: "checkmark.circle", category: .other, source: nil,
        unitLabel: "days", defaultDailyTarget: 1, step: 1
    )

    /// The kind a stored commitment's metric corresponds to, to explain how it can be counted for a person.
    public static func matching(_ commitment: GroupCommitment) -> CommitmentKind? {
        guard let source = commitment.metric.source else { return nil }
        return all.first { $0.source == source }
    }

    /// Everything offered, the most common first.
    public static let all: [CommitmentKind] = [steps, workouts, distance, exerciseMinutes, focus, mindful, sleep, reading, byHand]

    /// What is offered for a mode: ranking only lists what can be compared.
    public static func options(for mode: CommitmentMode) -> [CommitmentKind] {
        mode == .competitive ? all.filter(\.supportsRanking) : all
    }
}

/// Who may start which mode in a circle. The server enforces the same thing in `create_group_commitment`.
public enum CommitmentCreationPolicy {
    /// `role` is the person's role in the circle. Owners and admins may start every mode; members may start
    /// together and side by side; a friendly competition needs an owner or admin.
    public static func allowedModes(role: CircleMembershipRole?) -> [CommitmentMode] {
        switch role {
        case .owner, .admin: CommitmentMode.allCases
        case .member: [.together, .sideBySide]
        case nil: []
        }
    }

    public static func canCreate(_ mode: CommitmentMode, role: CircleMembershipRole?) -> Bool {
        allowedModes(role: role).contains(mode)
    }

    public static func refusal(for mode: CommitmentMode, role: CircleMembershipRole?) -> String? {
        guard !canCreate(mode, role: role) else { return nil }
        if role == nil {
            return "Join the circle first to start something with it."
        }
        return "Friendly competitions are started by a circle owner or admin. You can start one together or side by side."
    }
}

public enum CommitmentDefaults {
    public static let durationDays = 28
    public static let restDaysPerWeek = 1

    /// A shared target the group can reach without strain: the daily amount for each person for a week.
    public static func suggestedSharedTarget(kind: CommitmentKind, dailyTarget: Double, members: Int) -> Double {
        let raw = dailyTarget * 7 * Double(max(members, 2))
        // Round to something readable: hundreds for big numbers, whole numbers otherwise.
        let unit: Double = raw >= 1000 ? 100 : 1
        return max(unit, (raw / unit).rounded() * unit)
    }

    /// "Steps together", "Reading side by side", "Steps showdown".
    public static func title(kind: CommitmentKind, mode: CommitmentMode) -> String {
        switch mode {
        case .together: "\(kind.title) together"
        case .sideBySide: "\(kind.title) side by side"
        case .competitive: "\(kind.title) showdown"
        }
    }
}

/// Everything the creation flow collects. `build` applies every rule `GroupCommitment` and the policy have.
public struct CommitmentDraft: Sendable, Hashable {
    public var circleID: CircleID?
    public var mode: CommitmentMode
    public var kind: CommitmentKind
    public var title: String
    /// `false` until the person edits the title, so changing mode or kind keeps the suggestion fresh.
    public var titleEdited: Bool
    public var dailyTarget: Double
    public var targetPeriod: TargetPeriod
    public var sharedTarget: Double
    public var startDay: LocalDay
    public var endDay: LocalDay
    public var restDaysPerWeek: Int
    /// Which of the creator's own sources feeds it on this device. `nil`: by hand.
    public var automaticSource: TrackingSourceID?
    public var sharing: SharingDetail
    public var competitiveConsent: Bool

    public init(
        circleID: CircleID?,
        today: LocalDay,
        memberCount: Int = 2,
        mode: CommitmentMode = .together,
        kind: CommitmentKind = .steps
    ) {
        self.circleID = circleID
        self.mode = mode
        self.kind = kind
        title = CommitmentDefaults.title(kind: kind, mode: mode)
        titleEdited = false
        dailyTarget = kind.defaultDailyTarget
        targetPeriod = .weekly
        sharedTarget = CommitmentDefaults.suggestedSharedTarget(kind: kind, dailyTarget: kind.defaultDailyTarget, members: memberCount)
        startDay = today
        endDay = today.adding(days: CommitmentDefaults.durationDays - 1)
        restDaysPerWeek = CommitmentDefaults.restDaysPerWeek
        automaticSource = kind.automaticSource
        sharing = .completionOnly
        competitiveConsent = false
    }

    /// Switching mode keeps the thing tracked when it still fits, and otherwise moves to the first that does.
    public mutating func select(mode newMode: CommitmentMode, memberCount: Int) {
        mode = newMode
        if !CommitmentKind.options(for: newMode).contains(kind) {
            select(kind: CommitmentKind.options(for: newMode).first ?? .steps, memberCount: memberCount)
        }
        if newMode != .competitive {
            competitiveConsent = false
        }
        if !titleEdited {
            title = CommitmentDefaults.title(kind: kind, mode: newMode)
        }
    }

    public mutating func select(kind newKind: CommitmentKind, memberCount: Int) {
        kind = newKind
        dailyTarget = newKind.defaultDailyTarget
        sharedTarget = CommitmentDefaults.suggestedSharedTarget(kind: newKind, dailyTarget: dailyTarget, members: memberCount)
        automaticSource = newKind.automaticSource
        if newKind.isTickOnly {
            sharing = .completionOnly
        }
        if !titleEdited {
            title = CommitmentDefaults.title(kind: newKind, mode: mode)
        }
    }

    /// The reason this combination can't be created, kind and plain; `nil` when it can.
    public func refusal(role: CircleMembershipRole?) -> String? {
        if let reason = CommitmentCreationPolicy.refusal(for: mode, role: role) {
            return reason
        }
        if mode == .competitive, let reason = kind.rankingExplanation {
            return reason
        }
        return nil
    }

    /// What the creator agrees to share about themselves in it.
    public var participationSettings: ParticipationSettings {
        var settings = ParticipationSettings(
            timeZoneID: TimeZone.current.identifier, sharing: kind.isTickOnly ? .completionOnly : sharing,
            competitiveConsent: mode == .competitive && competitiveConsent
        )
        if settings.competitiveConsent {
            settings.sharing = .amount
        }
        return settings
    }

    /// Validates against the creator's role and builds the commitment (never a sensitive ranking).
    public func build(creator: UserID, role: CircleMembershipRole?, now: Date) throws -> GroupCommitment {
        guard CommitmentCreationPolicy.canCreate(mode, role: role) else { throw GroupCommitmentError.notAllowed }
        if mode == .competitive, let reason = kind.rankingExplanation {
            throw GroupCommitmentError.rankingRefused(reason)
        }
        return try GroupCommitment(
            circleID: circleID, creatorID: creator, title: title, mode: mode, metric: kind.metric,
            sharedTarget: mode == .together ? sharedTarget : 0, targetPeriod: targetPeriod,
            dailyTarget: dailyTarget, restDaysPerWeek: restDaysPerWeek, startDay: startDay, endDay: endDay, createdAt: now
        )
    }
}

/// One commitment as the viewer stands in it, for Today and the Circles tab.
public struct CommitmentOverview: Identifiable, Sendable, Hashable {
    public let commitment: GroupCommitment
    /// `nil`: in the circle but not taking part and not asked.
    public let viewerState: ParticipationState?
    public let invitedBy: UserID?
    public let invitedByName: String?

    public init(commitment: GroupCommitment, viewerState: ParticipationState?, invitedBy: UserID? = nil, invitedByName: String? = nil) {
        self.commitment = commitment
        self.viewerState = viewerState
        self.invitedBy = invitedBy
        self.invitedByName = invitedByName
    }

    public var id: GroupCommitmentID {
        commitment.id
    }

    public var isInvitation: Bool {
        viewerState == .invited
    }

    public var isTakingPart: Bool {
        viewerState == .joined || viewerState == .paused
    }
}

/// The words on an invitation: what is being asked, and what sharing it involves.
public enum CommitmentInvitationCopy {
    private static func number(_ value: Double) -> String {
        CommitmentText.number(value)
    }

    private static func amount(_ value: Double, unit: String) -> String {
        CommitmentText.amount(value, unit: unit)
    }

    public static func ask(_ c: GroupCommitment) -> String {
        let span = c.endDay.days(since: c.startDay) + 1
        let length = span == 1 ? "for a day" : "for \(span) days"
        let tick = c.metric.sharing == .personalOnly
        switch c.mode {
        case .together:
            let period = c.targetPeriod == .weekly ? "every week" : "in all"
            if tick {
                return "Keep it up together: \(number(c.sharedTarget)) days kept \(period), \(length)."
            }
            return "Add to one shared target of \(amount(c.sharedTarget, unit: c.metric.unitLabel)) \(period), \(length)."
        case .sideBySide, .competitive:
            if tick {
                return "Keep it each day, \(length)."
            }
            return "Reach \(amount(c.dailyTarget, unit: c.metric.unitLabel)) a day, \(length)."
        }
    }

    /// What the group can see of you, before you say yes.
    public static func sharing(_ c: GroupCommitment) -> String {
        if c.metric.sharing == .personalOnly {
            return "Only done or not done is shared, never the number."
        }
        switch c.mode {
        case .competitive:
            return "You're only ranked if you say so below. Being ranked shows your amounts to the group."
        case .together:
            return "Your part adds to the total. Others see done or not done; you choose whether to share the amount too."
        case .sideBySide:
            return "Others see whether you kept each day. You choose whether to share the amount too."
        }
    }

    /// "Started by Sam", or nothing when nobody is known.
    public static func startedBy(_ overview: CommitmentOverview) -> String? {
        overview.invitedByName.map { "Started by \($0)" }
    }
}

/// How Today orders and shows the group commitments section. Pure.
public enum CommitmentTodayOrdering {
    /// Invitations first (newest first), then open commitments the viewer is in with today still to keep,
    /// then the ones already kept, then the rest. Ties break by title and id so the order never flickers.
    public static func order(_ rows: [CommitmentTodayRow]) -> [CommitmentTodayRow] {
        func rank(_ row: CommitmentTodayRow) -> Int {
            if row.isInvitation {
                return 0
            }
            return row.viewerKeptToday == true ? 2 : 1
        }
        return rows.sorted {
            if rank($0) != rank($1) {
                return rank($0) < rank($1)
            }
            if $0.title != $1.title {
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return $0.id.description < $1.id.description
        }
    }

    /// The section appears only when there is something in it.
    public static func isVisible(_ rows: [CommitmentTodayRow]) -> Bool {
        !rows.isEmpty
    }
}

/// One row of Today's "Group commitments" section. Plain data worked out by the view model.
public struct CommitmentTodayRow: Identifiable, Sendable, Hashable {
    public let id: GroupCommitmentID
    public let title: String
    public let mode: CommitmentMode
    public let isInvitation: Bool
    /// 0...1: the group's progress (together: toward the shared target; otherwise today's kept share).
    public let fraction: Double
    /// One line that makes the number understandable without opening anything.
    public let summary: String
    /// `nil` when today isn't expected of the viewer, or the viewer isn't taking part.
    public let viewerKeptToday: Bool?
    /// A manual check-in is possible right here: the viewer is in, today isn't kept, and it's counted by hand.
    public let canCheckInByHand: Bool
    public let circleID: CircleID?
    /// Set when it is meant to be counted automatically but the source is not ready: one plain line saying nothing is
    /// counted yet. The hand check-in stays available while it is set.
    public let sourceNotice: String?

    public init(
        id: GroupCommitmentID, title: String, mode: CommitmentMode, isInvitation: Bool, fraction: Double, summary: String,
        viewerKeptToday: Bool?, canCheckInByHand: Bool, circleID: CircleID? = nil, sourceNotice: String? = nil
    ) {
        self.sourceNotice = sourceNotice
        self.circleID = circleID
        self.id = id
        self.title = title
        self.mode = mode
        self.isInvitation = isInvitation
        self.fraction = fraction
        self.summary = summary
        self.viewerKeptToday = viewerKeptToday
        self.canCheckInByHand = canCheckInByHand
    }
}
