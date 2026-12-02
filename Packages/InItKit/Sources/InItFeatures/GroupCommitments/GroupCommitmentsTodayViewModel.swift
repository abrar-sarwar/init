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
        !invitations.isEmpty || CommitmentTodayOrdering.isVisible(rows)
    }

    private var viewer: UserID {
        dependencies.currentUserID
    }

    public func load() async {
        let now = dependencies.dateProvider.now()
        let overviews = await (try? dependencies.groupCommitments.overviews(viewer: viewer, circleID: circleID)) ?? []
        var pending: [CommitmentOverview] = []
        var built: [CommitmentTodayRow] = []
        for overview in overviews where overview.commitment.isOpen(now: now) {
            if overview.isInvitation {
                pending.append(overview)
            } else if includeProgress, overview.isTakingPart, overview.commitment.status(now: now) == .active,
                      let snapshot = try? await dependencies.groupCommitments.snapshot(overview.id, viewer: viewer) {
                let link = await dependencies.groupTrackingLinks.link(for: overview.id, user: viewer)
                built.append(CommitmentTodayRow.make(
                    commitment: overview.commitment, progress: snapshot.progress(viewer: viewer, now: now), viewer: viewer,
                    viewerState: overview.viewerState, countsByHand: link?.source == nil, now: now
                ))
            }
        }
        invitations = pending.sorted { $0.commitment.createdAt > $1.commitment.createdAt }
        rows = CommitmentTodayOrdering.order(built)
        var names: [GroupCommitmentID: String] = [:]
        if circleID == nil, !(invitations.isEmpty && rows.isEmpty) {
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
            let source = countAutomatically ? CommitmentKind.matching(commitment)?.automaticSource : nil
            await dependencies.groupTrackingLinks.setLink(.init(commitmentID: overview.id, userID: viewer, source: source))
            notice = nil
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
