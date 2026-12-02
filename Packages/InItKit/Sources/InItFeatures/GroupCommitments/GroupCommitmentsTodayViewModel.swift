import Foundation
import InItCore
import Observation

/// What Today (and the Circles tab's invitation strip) shows about group commitments: the ones the viewer is
/// in, and the invitations waiting for an answer. All numbers come from the same engine the detail screen uses.
@MainActor
@Observable
public final class GroupCommitmentsTodayViewModel {
    public private(set) var rows: [CommitmentTodayRow] = []
    public private(set) var invitations: [CommitmentOverview] = []
    /// Which circle each commitment belongs to, for the small caption on a row.
    public private(set) var circleNames: [GroupCommitmentID: String] = [:]
    public private(set) var notice: String?
    public private(set) var working: Set<GroupCommitmentID> = []
    public private(set) var hasLoaded = false
    /// Joined, but not started yet: "Starts Mon, 7 Dec".
    public private(set) var upcoming: [UpcomingCommitment] = []
    /// Set when the list couldn't be read, so an empty section is never mistaken for "nothing here".
    public private(set) var loadError: String?
    /// The automatic source behind each commitment that is meant to count by itself but isn't ready, for its actions.
    public private(set) var automaticSources: [GroupCommitmentID: TrackingSourceID] = [:]
    /// Every commitment (and invitation) this load saw, so other sections can drop what is already shown here.
    public private(set) var knownIDs: Set<GroupCommitmentID> = []

    public struct UpcomingCommitment: Identifiable, Equatable, Sendable {
        public let id: GroupCommitmentID
        public let title: String
        public let startsLine: String
    }

    private let dependencies: AppDependencies
    private let circleID: CircleID?
    private let includeProgress: Bool
    private let timeZoneID: String

    public init(
        dependencies: AppDependencies, circleID: CircleID? = nil, includeProgress: Bool = true,
        timeZoneID: String = TimeZone.current.identifier
    ) {
        self.dependencies = dependencies
        self.circleID = circleID
        self.includeProgress = includeProgress
        self.timeZoneID = timeZoneID
    }

    /// The section appears only when there is something in it.
    public var isVisible: Bool {
        !invitations.isEmpty || CommitmentTodayOrdering.isVisible(rows) || !upcoming.isEmpty || loadError != nil
    }

    private var viewer: UserID {
        dependencies.currentUserID
    }

    public func load() async {
        let now = dependencies.dateProvider.now()
        let overviews: [CommitmentOverview]
        do {
            overviews = try await dependencies.groupCommitments.overviews(viewer: viewer, circleID: circleID)
            loadError = nil
        } catch {
            // Keep what was showing; say plainly that this could not be refreshed.
            loadError = "Couldn't load your group commitments. Check your connection and try again."
            hasLoaded = true
            return
        }
        knownIDs = Set(overviews.map(\.id))
        var pending: [CommitmentOverview] = []
        var built: [CommitmentTodayRow] = []
        var soon: [UpcomingCommitment] = []
        var sources: [GroupCommitmentID: TrackingSourceID] = [:]
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        var states: [TrackingSourceID: GroupContributionSourceState] = [:]
        let timeZone = timeZoneID
        for overview in overviews where overview.commitment.isOpen(now: now) {
            if overview.isInvitation {
                pending.append(overview)
            } else if includeProgress, overview.isTakingPart, overview.commitment.status(now: now) == .upcoming {
                let day = overview.commitment.startDay
                let tomorrow = MemberCalendar.localDay(of: now, timeZoneID: timeZone).adding(days: 1)
                let line = day == tomorrow ? "Starts tomorrow" : "Starts \(Self.dayName(day, timeZoneID: timeZone))"
                soon.append(UpcomingCommitment(id: overview.id, title: overview.commitment.title, startsLine: line))
            } else if includeProgress, overview.isTakingPart, overview.commitment.status(now: now) == .active,
                      let snapshot = try? await dependencies.groupCommitments.snapshot(overview.id, viewer: viewer) {
                let link = await dependencies.groupTrackingLinks.link(for: overview.id, user: viewer)
                var notice: String?
                if let source = link?.source {
                    let state: GroupContributionSourceState
                    if let known = states[source] {
                        state = known
                    } else {
                        state = await coordinator.groupSourceState(source)
                        states[source] = state
                    }
                    if state != .ready {
                        notice = GroupCountingCopy.notReadyLine(source: source, state: state)
                        sources[overview.id] = source
                    }
                }
                built.append(CommitmentTodayRow.make(
                    commitment: overview.commitment, progress: snapshot.progress(viewer: viewer, now: now), viewer: viewer,
                    viewerState: overview.viewerState, countsByHand: link?.source == nil, sourceNotice: notice, now: now
                ))
            }
        }
        invitations = pending.sorted { $0.commitment.createdAt > $1.commitment.createdAt }
        rows = CommitmentTodayOrdering.order(built)
        upcoming = soon
        automaticSources = sources
        var names: [GroupCommitmentID: String] = [:]
        if circleID == nil, !(invitations.isEmpty && rows.isEmpty && upcoming.isEmpty) {
            let circles = await (try? dependencies.circles.circles(containing: viewer)) ?? []
            let byID = Dictionary(circles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for overview in overviews {
                if let id = overview.commitment.circleID, let name = byID[id] {
                    names[overview.id] = name
                }
            }
        }
        circleNames = names
        hasLoaded = true
    }

    static func dayName(_ day: LocalDay, timeZoneID: String) -> String {
        let zone = TimeZone(identifier: timeZoneID) ?? .current
        return MemberCalendar.startOfDay(day, timeZoneID: timeZoneID)
            .formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: When the source isn't ready

    /// "Connect": asks for that source's own access (and nothing else) from this tap.
    public func connectSource(for row: CommitmentTodayRow) async {
        guard let source = automaticSources[row.id], !working.contains(row.id) else { return }
        working.insert(row.id)
        defer { working.remove(row.id) }
        let coordinator = TrackingCoordinator(dependencies: dependencies)
        await coordinator.connect(source)
        let state = await coordinator.groupSourceState(source)
        notice = state == .ready ? nil : GroupCountingCopy.notReadyLine(source: source, state: state)
        if state == .ready {
            AutomaticCountingSetup.syncSoon(dependencies: dependencies)
        }
        await load()
    }

    /// "Count it myself": this commitment goes back to the hand check-in.
    public func countByHand(_ row: CommitmentTodayRow) async {
        guard !working.contains(row.id) else { return }
        await dependencies.groupTrackingLinks.setLink(.init(commitmentID: row.id, userID: viewer, source: nil))
        await load()
    }

    // MARK: Answering an invitation

    /// Accept with what the person chose on the card. Consent to be ranked is only ever what they ticked.
    public func accept(_ overview: CommitmentOverview, shareAmount: Bool, rankMe: Bool, countAutomatically: Bool) async {
        guard !working.contains(overview.id) else { return }
        working.insert(overview.id)
        defer { working.remove(overview.id) }
        let commitment = overview.commitment
        let settings = ParticipationSettings(
            timeZoneID: timeZoneID, sharing: shareAmount ? .amount : .completionOnly,
            competitiveConsent: rankMe && commitment.mode == .competitive
        )
        do {
            try await dependencies.groupCommitments.join(overview.id, settings: settings, viewer: viewer)
            let wanted = countAutomatically ? CommitmentKind.matching(commitment)?.automaticSource : nil
            // Asks for that source's own access from this tap; by hand with a kind line when it isn't granted.
            let outcome = await AutomaticCountingSetup.resolve(requested: wanted, dependencies: dependencies)
            await dependencies.groupTrackingLinks.setLink(.init(commitmentID: overview.id, userID: viewer, source: outcome.source))
            if outcome.source != nil {
                AutomaticCountingSetup.syncSoon(dependencies: dependencies)
            }
            notice = outcome.note
        } catch let error as GroupCommitmentError {
            notice = error.errorDescription
        } catch {
            notice = "That didn't work. Check your connection and try again."
        }
        await load()
    }

    public func decline(_ overview: CommitmentOverview) async {
        guard !working.contains(overview.id) else { return }
        working.insert(overview.id)
        defer { working.remove(overview.id) }
        do {
            try await dependencies.groupCommitments.decline(overview.id, viewer: viewer)
            notice = nil
        } catch {
            notice = "That didn't work. Check your connection and try again."
        }
        await load()
    }

    // MARK: Manual check-in

    /// One tap: counts today by hand with the day's target (a tick for personal metrics). Same rules and the
    /// same idempotency as the commitment screen.
    public func checkIn(_ row: CommitmentTodayRow) async {
        guard row.canCheckInByHand, !working.contains(row.id) else { return }
        working.insert(row.id)
        defer { working.remove(row.id) }
        let model = GroupCommitmentViewModel(commitmentID: row.id, dependencies: dependencies, timeZoneID: timeZoneID)
        await model.load()
        await model.checkIn()
        notice = model.notice
        await load()
    }
}
