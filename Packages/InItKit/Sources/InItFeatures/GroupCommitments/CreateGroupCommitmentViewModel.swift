import Foundation
import InItCore
import Observation

/// The short creation flow for a group commitment. It only collects a `CommitmentDraft`; every rule (who may
/// start which mode, what can be ranked) lives in InItCore and is enforced again by the server.
@MainActor
@Observable
public final class CreateGroupCommitmentViewModel {
    public struct CircleChoice: Identifiable, Hashable, Sendable {
        public let circle: InItCore.Circle
        public let role: CircleMembershipRole?

        public var id: CircleID {
            circle.id
        }
    }

    public private(set) var choices: [CircleChoice] = []
    public private(set) var isLoading = true
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?
    /// One kind line when "by itself" couldn't be set up and the commitment is counted by hand instead.
    public private(set) var countingNote: String?
    /// Set once the commitment exists, so the screen can close.
    public private(set) var createdID: GroupCommitmentID?
    public var draft: CommitmentDraft

    private let dependencies: AppDependencies
    private let preferredCircle: CircleID?
    private let knownRoles: [CircleID: CircleMembershipRole]

    /// `roles` pins the viewer's role in given circles (previews and tests); otherwise it is asked of the circle store.
    public init(dependencies: AppDependencies, circleID: CircleID?, roles: [CircleID: CircleMembershipRole] = [:]) {
        self.dependencies = dependencies
        preferredCircle = circleID
        knownRoles = roles
        let today = MemberCalendar.localDay(of: dependencies.dateProvider.now(), timeZoneID: TimeZone.current.identifier)
        draft = CommitmentDraft(circleID: circleID, today: today)
    }

    // MARK: Derived

    public var selectedChoice: CircleChoice? {
        choices.first { $0.id == draft.circleID }
    }

    public var role: CircleMembershipRole? {
        selectedChoice?.role
    }

    public var allowedModes: [CommitmentMode] {
        CommitmentCreationPolicy.allowedModes(role: role)
    }

    /// What the person can pick for the chosen mode (ranking only lists what can be compared).
    public var kinds: [CommitmentKind] {
        CommitmentKind.options(for: draft.mode)
    }

    /// Why the current choice can't be created, kindly. `nil` when it can.
    public var refusal: String? {
        guard selectedChoice != nil else { return nil }
        return draft.refusal(role: role)
    }

    public var titleIsValid: Bool {
        let name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60
    }

    public var canCreate: Bool {
        selectedChoice != nil && refusal == nil && titleIsValid && !isSaving && draft.endDay >= draft.startDay
    }

    private var memberCount: Int {
        max(selectedChoice?.circle.memberCount ?? 2, 2)
    }

    // MARK: Loading

    public func load() async {
        let viewer = dependencies.currentUserID
        let circles = await (try? dependencies.circles.circles(containing: viewer)) ?? []
        var loaded: [CircleChoice] = []
        for circle in circles {
            await loaded.append(CircleChoice(circle: circle, role: resolveRole(in: circle, viewer: viewer)))
        }
        choices = loaded
        if selectedChoice == nil {
            let pick = loaded.first { $0.id == preferredCircle } ?? loaded.first
            select(circle: pick?.id)
        } else {
            select(circle: draft.circleID)
        }
        isLoading = false
    }

    private func resolveRole(in circle: InItCore.Circle, viewer: UserID) async -> CircleMembershipRole? {
        if let known = knownRoles[circle.id] {
            return known
        }
        if let manager = dependencies.circleManager, case let .member(role) = await manager.membership(of: viewer, in: circle.id) {
            return role
        }
        return circle.ownerID == viewer ? .owner : .member
    }

    // MARK: Choosing

    public func select(circle id: CircleID?) {
        draft.circleID = id
        guard let mode = allowedModes.contains(draft.mode) ? draft.mode : allowedModes.first else { return }
        draft.select(mode: mode, memberCount: memberCount)
    }

    public func select(mode: CommitmentMode) {
        guard allowedModes.contains(mode) else { return }
        draft.select(mode: mode, memberCount: memberCount)
    }

    public func select(kind: CommitmentKind) {
        guard kinds.contains(kind) else { return }
        draft.select(kind: kind, memberCount: memberCount)
    }

    public func setTitle(_ text: String) {
        draft.title = String(text.prefix(60))
        draft.titleEdited = true
    }

    public func setStart(_ day: LocalDay) {
        let length = draft.endDay.days(since: draft.startDay)
        draft.startDay = day
        if draft.endDay < day {
            draft.endDay = day.adding(days: max(length, 0))
        }
    }

    public func setEnd(_ day: LocalDay) {
        draft.endDay = max(day, draft.startDay)
    }

    // MARK: Saving

    /// Creates it, links the chosen counting method on this device, and reports the new id.
    @discardableResult
    public func create() async -> GroupCommitmentID? {
        guard canCreate else { return nil }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let viewer = dependencies.currentUserID
        do {
            let commitment = try draft.build(creator: viewer, role: role, now: dependencies.dateProvider.now())
            try await dependencies.groupCommitments.create(commitment, settings: draft.participationSettings, viewer: viewer)
            // Only which source feeds it on this device is kept, and only here. Choosing "by itself" asks for that
            // source's own access from this tap; if it isn't granted the commitment is counted by hand, kindly said.
            let outcome = await AutomaticCountingSetup.resolve(requested: draft.automaticSource, dependencies: dependencies)
            await dependencies.groupTrackingLinks.setLink(
                .init(commitmentID: commitment.id, userID: viewer, source: outcome.source)
            )
            countingNote = outcome.note
            createdID = commitment.id
            return commitment.id
        } catch let error as GroupCommitmentError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "That didn't work. Check your connection and try again."
        }
        return nil
    }
}
