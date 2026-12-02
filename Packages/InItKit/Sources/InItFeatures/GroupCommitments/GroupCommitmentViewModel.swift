import Foundation
import InItCore
import Observation

/// Turns the numbers the engine works out into words. One place, so the ring, the rows and share text agree.
public enum GroupCommitmentFormatter {
    public static func amount(_ value: Double, unit: String) -> String {
        let text = value.formatted(.number.precision(.fractionLength(0 ... 1)))
        return unit.isEmpty ? text : "\(text) \(unit)"
    }

    public static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    /// "5 days left", "Ends today", "Starts in 2 days", "Ended".
    public static func timeLine(_ commitment: GroupCommitment, now: Date, timeZoneID: String) -> String {
        let today = MemberCalendar.localDay(of: now, timeZoneID: timeZoneID)
        switch commitment.status(now: now) {
        case .upcoming:
            let days = max(0, commitment.startDay.days(since: today))
            return days == 0 ? "Starts today" : "Starts in \(days) \(days == 1 ? "day" : "days")"
        case .active:
            let days = max(0, commitment.endDay.days(since: today))
            return days == 0 ? "Ends today" : "\(days) \(days == 1 ? "day" : "days") left"
        case .completed: return "Completed"
        case .ended: return "Ended"
        }
    }

    public static func headline(_ progress: CommitmentProgress, commitment: GroupCommitment) -> String {
        switch commitment.mode {
        case .together:
            guard let total = progress.total else { return "" }
            if progress.totalCountsKeptDays {
                return "\(Int(total)) of \(Int(commitment.sharedTarget)) days kept together"
            }
            return "\(amount(total, unit: commitment.metric.unitLabel)) of \(amount(commitment.sharedTarget, unit: commitment.metric.unitLabel))"
        case .sideBySide:
            return progress.groupConsistency.map { "\(percent($0)) of days kept" } ?? "Just getting started"
        case .competitive:
            return progress.groupConsistency.map { "\(percent($0)) of days kept" } ?? "Everyone starts level"
        }
    }
}

/// Everything the commitment screen shows, worked out for one viewer.
public struct GroupCommitmentDetail: Sendable {
    public let snapshot: CommitmentSnapshot
    public let progress: CommitmentProgress
    public let viewerParticipation: CommitmentParticipation?
    public let viewerState: ParticipationState?
    public let canInvite: Bool
    public let canRemove: Bool
    public let canEnd: Bool
    public let now: Date
    /// The viewer counts this by hand on this device (no automatic source linked).
    public var countsByHand = true
    /// The source this is meant to be counted from on this device. `nil`: counted by hand.
    public var automaticSource: TrackingSourceID?
    /// Where that source stands right now (read live, never remembered).
    public var sourceState: GroupContributionSourceState?

    /// Meant to count by itself, but the source isn't ready: nothing is being counted until it is.
    public var automaticIsNotReady: Bool {
        automaticSource != nil && sourceState != .ready
    }

    /// The plain line for that state.
    public var notReadyLine: String? {
        guard let automaticSource, let sourceState, sourceState != .ready else { return nil }
        return GroupCountingCopy.notReadyLine(source: automaticSource, state: sourceState)
    }

    public var commitment: GroupCommitment {
        snapshot.commitment
    }

    /// Joined or paused: the viewer's own controls apply.
    public var viewerIsIn: Bool {
        viewerState == .joined || viewerState == .paused
    }

    public var canJoin: Bool {
        guard commitment.isOpen(now: now), viewerState != .removed, !viewerIsIn else { return false }
        return true
    }

    /// The viewer's own day, in their own time zone.
    public var viewerToday: LocalDay {
        MemberCalendar.localDay(of: now, timeZoneID: viewerParticipation?.timeZoneID ?? TimeZone.current.identifier)
    }

    /// The viewer's contribution for their today, if any.
    public var viewerTodayContribution: CommitmentContribution? {
        let day = viewerToday
        guard let id = viewerParticipation?.userID else { return nil }
        return snapshot.contributions.first { $0.userID == id && $0.day == day }
    }

    /// What counts as a kept day for the viewer: their own target when they set one.
    public var viewerDailyTarget: Double {
        viewerParticipation?.settings.individualDailyTarget ?? commitment.dailyTarget
    }

    public var keptToday: Bool {
        guard let mine = viewerParticipation, let today = viewerTodayContribution else { return false }
        return CommitmentEngine.isKept(today, participation: mine, commitment: commitment)
    }

    /// A hand check-in is possible while the viewer is taking part (not paused), it is open, and the commitment is
    /// counted by hand. When it is linked to an automatic source the aggregate of that source is the one number for
    /// the day (`GroupContributionPrecedence`): a hand amount would be overwritten by the next sync, so the screen
    /// offers to switch to counting by hand instead.
    public var canCheckInByHand: Bool {
        (countsByHand || automaticIsNotReady) && isOpenForViewerToday
    }

    /// Taking part, not paused, open, and today inside the window.
    public var isOpenForViewerToday: Bool {
        viewerState == .joined && commitment.isOpen(now: now) && commitment.completedAt == nil
            && viewerToday >= commitment.startDay && viewerToday <= commitment.endDay
    }

    /// Whether a member may be encouraged: someone else, in, with today still open.
    public func canEncourage(_ row: CommitmentMemberRow) -> Bool {
        guard viewerIsIn, commitment.circleID != nil, !row.isViewer, row.userID != nil else { return false }
        return row.state == .joined && row.keptToday == false
    }
}

@MainActor
@Observable
public final class GroupCommitmentViewModel {
    public private(set) var state: LoadState<GroupCommitmentDetail> = .idle
    /// A short, kind message about the last thing tried. Cleared by the next success.
    public private(set) var notice: String?
    public private(set) var isWorking = false
    public private(set) var encouraged: Set<UserID> = []

    public let commitmentID: GroupCommitmentID
    private let dependencies: AppDependencies
    private let timeZoneID: String

    public init(commitmentID: GroupCommitmentID, dependencies: AppDependencies, timeZoneID: String = TimeZone.current.identifier) {
        self.commitmentID = commitmentID
        self.dependencies = dependencies
        self.timeZoneID = timeZoneID
    }

    private var viewer: UserID {
        dependencies.currentUserID
    }

    public var viewerID: UserID {
        dependencies.currentUserID
    }

    public func load() async {
        if state.value == nil {
            state = .loading
        }
        do {
            let snapshot = try await dependencies.groupCommitments.snapshot(commitmentID, viewer: viewer)
            let now = dependencies.dateProvider.now()
            let mine = snapshot.viewerParticipation(viewer)
            let link = await dependencies.groupTrackingLinks.link(for: commitmentID, user: viewer)
            var loaded = GroupCommitmentDetail(
                snapshot: snapshot, progress: snapshot.progress(viewer: viewer, now: now), viewerParticipation: mine,
                viewerState: mine?.state, canInvite: snapshot.canPerform(.invite, viewer: viewer),
                canRemove: snapshot.canPerform(.remove, viewer: viewer), canEnd: snapshot.canPerform(.end, viewer: viewer), now: now
            )
            loaded.countsByHand = link?.source == nil
            if let source = link?.source {
                loaded.automaticSource = source
                loaded.sourceState = await TrackingCoordinator(dependencies: dependencies).groupSourceState(source)
            }
            state = .loaded(loaded)
        } catch {
            state = .failed(message: "This commitment couldn't be opened. It may have ended, or you may not be part of it.")
        }
    }

    /// The viewer's settings as they stand, or sensible first-time ones.
    public func settings(sharing: SharingDetail? = nil, consent: Bool? = nil) -> ParticipationSettings {
        let current = state.value?.viewerParticipation?.settings
        return ParticipationSettings(
            timeZoneID: current?.timeZoneID ?? timeZoneID,
            sharing: sharing ?? current?.sharing ?? .completionOnly,
            competitiveConsent: consent ?? current?.competitiveConsent ?? false,
            individualDailyTarget: current?.individualDailyTarget
        )
    }

    private func perform(_ failure: String, _ work: () async throws -> Void) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await work()
            notice = nil
        } catch let error as GroupCommitmentError {
            notice = error.errorDescription ?? failure
        } catch {
            notice = failure
        }
        await load()
    }

    /// Accept (or come back). `automaticSource` is which of the person's own sources should feed it on this
    /// device; `nil` means by hand. Only the choice is kept, on the device.
    public func join(sharing: SharingDetail, competitiveConsent: Bool, automaticSource: TrackingSourceID? = nil) async {
        await perform("That didn't work. Check your connection and try again.") {
            try await dependencies.groupCommitments.join(
                commitmentID, settings: settings(sharing: sharing, consent: competitiveConsent), viewer: viewer
            )
            // Asks for that source's own access from this tap; by hand with a kind line when it isn't granted.
            let outcome = await AutomaticCountingSetup.resolve(requested: automaticSource, dependencies: dependencies)
            await dependencies.groupTrackingLinks.setLink(.init(commitmentID: commitmentID, userID: viewer, source: outcome.source))
            pendingNote = outcome.note
            if outcome.source != nil {
                AutomaticCountingSetup.syncSoon(dependencies: dependencies)
            }
        }
        if let note = pendingNote {
            notice = note
            pendingNote = nil
        }
    }

    private var pendingNote: String?

    /// "Connect": asks for the linked source's own access (and nothing else) from this tap.
    public func connectSource() async {
        guard let source = state.value?.automaticSource else { return }
        isWorking = true
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        await coordinator.connect(source)
        let now = await coordinator.groupSourceState(source)
        isWorking = false
        notice = now == .ready ? nil : GroupCountingCopy.notReadyLine(source: source, state: now)
        if now == .ready {
            AutomaticCountingSetup.syncSoon(dependencies: dependencies)
        }
        await load()
    }

    public func decline() async {
        await perform("That didn't work. Check your connection and try again.") {
            try await dependencies.groupCommitments.decline(commitmentID, viewer: viewer)
        }
    }

    /// Your own daily target, where the commitment allows one.
    public func setIndividualTarget(_ target: Double?) async {
        await perform("That target didn't save.") {
            var next = settings()
            next.individualDailyTarget = target
            try await dependencies.groupCommitments.updateSettings(next, in: commitmentID, viewer: viewer)
        }
    }

    /// Stops counting automatically for this commitment: from now on it is counted by hand.
    public func countByHand() async {
        await dependencies.groupTrackingLinks.setLink(.init(commitmentID: commitmentID, userID: viewer, source: nil))
        await load()
    }

    /// Goes back to counting from the person's own tracking, for a commitment whose reading can be counted by itself.
    /// The link only lives on this device and is dropped on sign-out, so this is also the way back after signing in again.
    public func countAutomatically() async {
        guard let detail = state.value, let source = CommitmentKind.matching(detail.commitment)?.automaticSource else { return }
        await dependencies.groupTrackingLinks.setLink(.init(commitmentID: commitmentID, userID: viewer, source: source))
        AutomaticCountingSetup.syncSoon(dependencies: dependencies)
        await load()
    }

    /// Counts today by hand. Without an amount it records the day's target (or a plain tick for personal metrics).
    /// Sending it again for the same day replaces it, never doubles it, and never lowers a bigger amount.
    public func checkIn(amount: Double? = nil) async {
        guard let detail = state.value, detail.canCheckInByHand else { return }
        let commitment = detail.commitment
        let target = detail.viewerDailyTarget
        var value = 0.0
        var completed = true
        if commitment.metric.sharing != .personalOnly {
            value = amount ?? target
            if let existing = detail.viewerTodayContribution?.value {
                value = max(value, existing)
            }
            guard value.isFinite, value > 0 else {
                notice = GroupCommitmentError.invalidValue.errorDescription
                return
            }
            completed = value >= target
        }
        let contribution = CommitmentContribution(
            commitmentID: commitmentID, userID: viewer, day: detail.viewerToday, value: min(value, CommitmentContribution.maxValue),
            completed: completed, recordedAt: dependencies.dateProvider.now()
        )
        await perform("That check-in didn't save. Try again in a moment.") {
            try await dependencies.groupCommitments.contribute(contribution, viewer: viewer)
            await CircleAchievementCenter.noteContribution(by: viewer, in: dependencies)
        }
    }

    public func leave() async {
        await perform("You couldn't leave right now.") { try await dependencies.groupCommitments.leave(commitmentID, viewer: viewer) }
    }

    public func setPaused(_ paused: Bool) async {
        await perform("That didn't work.") { try await dependencies.groupCommitments.setPaused(paused, in: commitmentID, viewer: viewer) }
    }

    public func setRestDay(_ day: LocalDay, isRest: Bool) async {
        await perform("That rest day couldn't be set.") {
            try await dependencies.groupCommitments.setRestDay(day, isRest: isRest, in: commitmentID, viewer: viewer)
        }
    }

    public func setSharing(_ sharing: SharingDetail) async {
        await perform("That setting didn't save.") {
            try await dependencies.groupCommitments.updateSettings(settings(sharing: sharing), in: commitmentID, viewer: viewer)
        }
    }

    public func setCompetitiveConsent(_ consent: Bool) async {
        await perform("That setting didn't save.") {
            try await dependencies.groupCommitments.updateSettings(settings(consent: consent), in: commitmentID, viewer: viewer)
        }
    }

    public func setHidesName(_ hides: Bool) async {
        await perform("That setting didn't save.") { try await dependencies.groupCommitments.setHidesName(
            hides,
            in: commitmentID,
            viewer: viewer
        ) }
    }

    public func remove(_ member: UserID) async {
        await perform("That person couldn't be removed.") {
            try await dependencies.groupCommitments.remove(member, from: commitmentID, viewer: viewer)
        }
    }

    public func end() async {
        await perform("This couldn't be ended.") { try await dependencies.groupCommitments.end(commitmentID, viewer: viewer) }
    }

    /// A kind word to someone in the circle. Capped server-side; the cap is explained, never punished.
    public func encourage(_ member: UserID, preset: EncouragementPreset) async {
        guard let circleID = state.value?.commitment.circleID else { return }
        do {
            try await dependencies.circleActivity.encourage(preset, to: member, in: circleID, commitmentID: commitmentID, viewer: viewer)
            encouraged.insert(member)
            notice = nil
            // Only a send the server accepted counts toward "The Encourager"; the engine caps it per day.
            await AchievementEventPublisher(dependencies: dependencies).encouragementSent(to: member)
        } catch let error as GroupCommitmentError {
            notice = error == .rateLimited ? "You've already cheered them on today. Tomorrow's another chance." : error.errorDescription
        } catch {
            notice = "That didn't send."
        }
    }
}
