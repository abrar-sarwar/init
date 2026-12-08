import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
@Observable
public final class CircleDetailViewModel {
    public struct MemberProgress: Identifiable, Sendable, Hashable {
        public let profile: UserProfile
        public let role: CircleMembershipRole?
        public let sharedGoals: [GoalProgressItem]
        public var id: UserID {
            profile.id
        }

        public var averageCompletion: Double {
            guard !sharedGoals.isEmpty else { return 0 }
            return sharedGoals.reduce(0) { $0 + $1.snapshot.completionFraction } / Double(sharedGoals.count)
        }

        /// Every goal this member shares here is done for its current period.
        public var hasFinishedShared: Bool {
            !sharedGoals.isEmpty && sharedGoals.allSatisfy(\.snapshot.isComplete)
        }
    }

    public struct PendingRequest: Identifiable, Sendable {
        public let id: UserID
        public let displayName: String?
    }

    /// One member's part in a shared goal this week, as the Activity section lists it. A share of
    /// their own target and nothing else: no amounts, no source, no place in an order.
    public struct ContributionRow: Identifiable, Sendable, Hashable {
        public let id: UserID
        /// `nil` when their profile isn't available; the row then reads "A member".
        public let profile: UserProfile?
        public let isViewer: Bool
        /// 0...1 of their own target.
        public let fraction: Double
        /// False when nothing has been checked in this week. Shown as that, never as a miss.
        public let hasData: Bool
        public let isComplete: Bool
        /// Names of their linked commitments, only where they already show those to this circle.
        public let visibleTitles: [String]
    }

    /// This week's contributions to one shared goal, in the order the service gave them.
    public struct SharedGoalActivity: Identifiable, Sendable, Hashable {
        public let sharedGoal: CollectiveService.SharedGoal
        public let rows: [ContributionRow]
        /// Members taking part whom the viewer isn't shown individually (blocked either way).
        /// They are counted, never described.
        public let unlistedCount: Int

        public var id: CircleGoalID {
            sharedGoal.id
        }
    }

    public private(set) var circle: InItCore.Circle
    public private(set) var membership: CircleMembershipStatus = .notMember
    public private(set) var members: [MemberProgress] = []
    public private(set) var collective: CollectiveSnapshot?
    public private(set) var leaderboard: [LeaderboardEntry] = []
    public private(set) var pendingRequests: [PendingRequest] = []
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    /// The circle's pod as this viewer may see it. Closed for non-members.
    public private(set) var pod: PodAssembler.Pod?
    /// What the pod is doing right now: a welcome when someone joins, a cheer for a shared milestone.
    public private(set) var podMood: PodMood = .calm
    /// People the viewer has blocked, so they can be unblocked from the member list.
    public private(set) var blockedByMe: Set<UserID> = []
    public private(set) var notice: String?
    /// The circle's shared goals, this week's collective progress and its garden. `nil` for anyone
    /// who is not a member: nothing inside a circle is loaded for them.
    public private(set) var collectiveState: CollectiveService.CircleState?
    /// Milestones reached since the viewer last looked. The service hands each one over once, so
    /// they are kept here for the rest of the visit instead of being lost to the next reload.
    public private(set) var freshMilestones: [CircleMilestone] = []
    /// Why a shared-goal action didn't go through, in words for a banner.
    public private(set) var sharedGoalError: String?
    /// True once the first load has finished, so a member is never shown the outsider's page first.
    public private(set) var hasLoaded = false
    private var hasCheered = false
    private let dependencies: AppDependencies

    public init(circle: InItCore.Circle, dependencies: AppDependencies) {
        self.circle = circle
        self.dependencies = dependencies
    }

    private var manager: (any CircleManaging)? {
        dependencies.circleManager
    }

    private var collectiveService: CollectiveService {
        CollectiveService(dependencies: dependencies)
    }

    public var me: UserID {
        dependencies.currentUserID
    }

    public var isOwnerOrAdmin: Bool {
        if case let .member(role) = membership {
            return role != .member
        }
        return false
    }

    /// Roster and shared progress are for members only; discovery shows identity and size.
    public var canSeeInside: Bool {
        membership.isMember
    }

    public private(set) var inviteCode: String?

    /// Everyone who shares a goal here has finished it for this period.
    public var everyoneDone: Bool {
        guard let collective, collective.participantCount > 0 else { return false }
        return collective.completedCount == collective.participantCount
    }

    public var myContribution: MemberProgress? {
        members.first { $0.id == me }
    }

    public func member(seat id: String) -> MemberProgress? {
        members.first { $0.id.description == id }
    }

    /// How a member's Milo looks in the pod. Finishing everything you share earns a proud face;
    /// nothing else changes it, and missing a goal never does.
    public func podMembers() -> [PodMember] {
        let finished = Set(members.filter(\.hasFinishedShared).map(\.id))
        return pod?.members { finished.contains($0.userID) ? .proud : .happy } ?? []
    }

    // MARK: Shared goals

    /// The viewer's own completion this week across the shared goals they take part in.
    public var myWeekFraction: Double? {
        collectiveState?.fraction(of: me)
    }

    /// The viewer's commitments that count toward this circle's shared goals, each listed once.
    public var myLinkedCommitments: [Goal] {
        var seen: Set<GoalID> = []
        return (collectiveState?.sharedGoals ?? []).flatMap(\.mine).filter { seen.insert($0.id).inserted }
    }

    /// The newest milestone the viewer has not been shown before, for the banner.
    public var milestoneMoment: CircleMilestone? {
        freshMilestones.last
    }

    /// This week's contributions per shared goal, for members to see. Built only from what the
    /// collective state already holds. The service's order is kept exactly: it says nothing about
    /// who is ahead, and nothing here may sort by progress.
    public var activity: [SharedGoalActivity] {
        guard let state = collectiveState else { return [] }
        let profiles = Dictionary(members.map { ($0.id, $0.profile) }, uniquingKeysWith: { first, _ in first })
        return state.sharedGoals.map { shared in
            let listed = shared.progress.contributions.filter { !state.hidden.contains($0.ownerID) }
            return SharedGoalActivity(
                sharedGoal: shared,
                rows: listed.map { contribution in
                    ContributionRow(
                        id: contribution.ownerID,
                        profile: profiles[contribution.ownerID],
                        isViewer: contribution.ownerID == me,
                        fraction: contribution.fraction,
                        hasData: contribution.hasData,
                        isComplete: contribution.isComplete,
                        visibleTitles: contribution.visibleTitles
                    )
                },
                unlistedCount: shared.progress.contributions.count - listed.count
            )
        }
    }

    public func load() async {
        defer { hasLoaded = true }
        guard let manager else { return }
        if let fresh = try? await manager.circle(id: circle.id) {
            circle = fresh
        }
        membership = await manager.membership(of: me, in: circle.id)
        inviteCode = await manager.inviteCode(for: circle.id, requestedBy: me)
        let visible = PodLayout.visibleCount(memberCount: circle.memberCount, availableWidth: 340).visible
        pod = await PodAssembler(dependencies: dependencies).pod(for: circle, limit: max(visible, 1))
        guard membership.isMember else {
            members = []
            collective = nil
            pendingRequests = []
            blockedByMe = []
            leaderboard = []
            collectiveState = nil
            freshMilestones = []
            sharedGoalError = nil
            return
        }
        // Blocked people are left out of everything a member sees here, in both directions.
        let hidden = await dependencies.blocks.hidden(from: me)
        let ids = await manager.members(of: circle.id).filter { !hidden.contains($0) }
        let profiles = await (try? dependencies.profiles.profiles(for: ids)) ?? []
        let now = dependencies.dateProvider.now()
        var result: [MemberProgress] = []
        var snapshots: [ProgressSnapshot] = []
        for id in ids {
            guard let profile = profiles.first(where: { $0.id == id }) else { continue }
            let role: CircleMembershipRole? = {
                if case let .member(r) = membership, id == me {
                    return r
                }
                return id == circle.ownerID ? .owner : .member
            }()
            let goals = await ((try? dependencies.goals.goals(ownedBy: id)) ?? [])
                .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) && !CollectivePolicy.isHealthFed($0) }
            var items: [GoalProgressItem] = []
            for goal in goals {
                let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
                let snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: now)
                snapshots.append(snapshot)
                items.append(GoalProgressItem(goal: goal, snapshot: snapshot))
            }
            result.append(MemberProgress(profile: profile, role: role, sharedGoals: items))
        }
        members = result
            .sorted { ($0.role == .owner ? 0 : 1, $0.profile.displayName) < ($1.role == .owner ? 0 : 1, $1.profile.displayName) }
        collective = dependencies.engine.collective(snapshots)
        leaderboard = LeaderboardEngine.isActive(for: circle)
            ? LeaderboardEngine.rank(result.map { m in .init(userID: m.id, ranked: m.sharedGoals.map { ($0.goal, $0.snapshot) }) })
            : []
        var blocked: Set<UserID> = []
        for id in await manager.members(of: circle.id) {
            if await dependencies.blocks.isBlocked(id, by: me) {
                blocked.insert(id)
            }
        }
        blockedByMe = blocked
        if isOwnerOrAdmin {
            let requestIDs = await manager.pendingRequests(for: circle.id, requestedBy: me)
            let visibleIDs = requestIDs.filter { !hidden.contains($0) }
            let profiles = await (try? dependencies.profiles.profiles(for: visibleIDs)) ?? []
            let names = Dictionary(profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
            pendingRequests = requestIDs.map { PendingRequest(id: $0, displayName: names[$0]) }
        } else {
            pendingRequests = []
        }
        await loadCollective()
        // A shared milestone gets one cheer per visit, not a party that never ends.
        if everyoneDone, !hasCheered, podMood == .calm {
            hasCheered = true
            podMood = .celebrating
        }
    }

    /// Reads the shared goals, this week's progress and the garden. Looking at the circle is what
    /// marks a milestone as seen, so whatever comes back as new is celebrated here, once.
    private func loadCollective() async {
        let state = await collectiveService.state(for: circle)
        collectiveState = state
        guard let state, !state.newMilestones.isEmpty else { return }
        let known = Set(freshMilestones.map(\.id))
        freshMilestones.append(contentsOf: state.newMilestones.filter { !known.contains($0.id) })
        podMood = .celebrating
    }

    public func settleMood() {
        podMood = .calm
    }

    /// Puts the milestone banner away. The milestone itself stays in the garden's history.
    public func dismissMilestones() {
        freshMilestones = []
    }

    public func primaryAction() async {
        guard let manager else { return }
        isWorking = true
        defer { isWorking = false }
        let wasMember = membership.isMember
        do {
            switch (membership, circle.visibility) {
            case (.member, _):
                try await manager.leave(circleID: circle.id, userID: me)
                // Nothing of theirs keeps counting toward a circle they have left.
                await collectiveService.leftCircle(circle.id)
            case (.notMember, .public): try await manager.join(circleID: circle.id, userID: me)
            case (.notMember, .requestOnly): try await manager.requestToJoin(circleID: circle.id, userID: me)
            default: break
            }
            // Whatever was said to them before their membership changed no longer applies.
            sharedGoalError = nil
            await load()
            // The pod opens and the new member's Milo arrives with a wave.
            if !wasMember, membership.isMember {
                podMood = .welcoming(memberID: me.description)
            }
        } catch let error as CircleError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Something went wrong."
        }
    }

    public func resolve(_ user: PendingRequest, approve: Bool) async {
        do {
            try await manager?.resolveRequest(circleID: circle.id, userID: user.id, approve: approve, by: me)
        } catch {
            errorMessage = (error as? CircleError)?.errorDescription ?? "Couldn't update that request."
        }
        await load()
    }

    public func setMessageOfTheDay(_ text: String) async {
        var updated = circle
        updated.messageOfTheDay = text.isEmpty ? nil : text
        do { try await manager?.update(updated, by: me) } catch {
            errorMessage = (error as? CircleError)?.errorDescription ?? "Couldn't post that."
        }
        await load()
    }

    public func update(_ circle: InItCore.Circle) async {
        self.circle = circle
        await load()
    }

    // MARK: Shared goal actions

    /// The viewer's commitments for a shared goal: linked, linkable, or not (with the reason).
    public func candidates(for sharedGoal: CircleGoal) async -> [CollectiveService.Candidate] {
        await collectiveService.candidates(for: sharedGoal)
    }

    /// Counts one of the viewer's commitments toward a shared goal. Always their own choice.
    /// - Returns: false when it could not be linked; `sharedGoalError` then says why.
    @discardableResult
    public func link(_ commitment: Goal, to sharedGoal: CircleGoal) async -> Bool {
        await changeSharedGoals { try await $0.link(commitment, to: sharedGoal) }
    }

    @discardableResult
    public func unlink(_ commitment: Goal, from sharedGoal: CircleGoal) async -> Bool {
        await changeSharedGoals { await $0.unlink(commitment, from: sharedGoal) }
    }

    /// Owners and admins only; anyone else gets the reason in `sharedGoalError`.
    @discardableResult
    public func createSharedGoal(title: String, detail: String? = nil, category: GoalCategory? = nil) async -> Bool {
        let circleID = circle.id
        return await changeSharedGoals { try await $0.createSharedGoal(title: title, detail: detail, category: category, in: circleID) }
    }

    /// Retires a shared goal. Owners and admins only. What the garden has grown stays.
    @discardableResult
    public func archive(_ sharedGoal: CircleGoal) async -> Bool {
        await changeSharedGoals { try await $0.archive(sharedGoal) }
    }

    public func clearSharedGoalError() {
        sharedGoalError = nil
    }

    private func changeSharedGoals(_ change: (CollectiveService) async throws -> Void) async -> Bool {
        do {
            try await change(collectiveService)
        } catch {
            sharedGoalError = (error as? CollectiveService.Failure)?.errorDescription ?? "Couldn't update the shared goals. Try again."
            return false
        }
        sharedGoalError = nil
        await loadCollective()
        return true
    }

    /// Posts a short, friendly message to the circle's chat on the viewer's behalf.
    public func cheer(_ member: MemberProgress, with reaction: MiloChatReaction) async {
        guard let messages = dependencies.messages else {
            errorMessage = "Messages aren't available right now."
            return
        }
        guard await !dependencies.blocks.hidden(from: me).contains(member.id) else { return }
        let name = MiloInteractionEngine.firstName(from: member.profile.displayName) ?? member.profile.displayName
        do {
            try await messages.send(CircleMessage(
                circleID: circle.id,
                authorID: me,
                text: reaction.message(to: name),
                cheerRecipientID: member.id
            ))
            notice = "Sent to the circle's chat."
        } catch {
            errorMessage = (error as? MessageError)?.errorDescription ?? "Couldn't send that. Try again."
        }
    }

    /// Blocking hides this person from you (and you from them) everywhere, including this pod.
    public func setBlocked(_ blocked: Bool, user: UserID) async {
        await dependencies.blocks.setBlocked(blocked, user: user, by: me)
        await load()
        blockChanges += 1
    }

    /// Counts blocks and unblocks made from this screen, so the shell can tell every other open
    /// screen that draws people to reload.
    public private(set) var blockChanges = 0

    public func clearError() {
        errorMessage = nil
    }

    public func clearNotice() {
        notice = nil
    }
}

/// A circle's home: who is in it, what it is working toward together, and how that is going.
///
/// Members move between three sections under one compact header. Anyone else sees the circle's
/// identity, a closed pod and a way in, and none of what is inside.
@MainActor
public struct CircleDetailView: View {
    @State private var viewModel: CircleDetailViewModel
    private let dependencies: AppDependencies
    private let onChanged: () -> Void
    @State private var tab: CircleOverviewTab = .overview
    @State private var showEditor = false
    @State private var showMOTD = false
    @State private var showChallengeEditor = false
    @State private var showMembers = false
    @State private var showRecap = false
    @State private var showChat = false
    @State private var showSharedGoalEditor = false
    @State private var linkTarget: CircleGoal?
    @State private var selectedMember: CircleDetailViewModel.MemberProgress?
    @State private var challengeReload = 0
    @State private var motdDraft = ""
    @Environment(\.colors) private var colors
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.reducedMotionEnabled) private var reduceMotion
    /// Absent in previews and tests that show this screen without the shell.
    @Environment(PeopleSignal.self) private var people: PeopleSignal?

    public init(circle: InItCore.Circle, dependencies: AppDependencies, onChanged: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: CircleDetailViewModel(circle: circle, dependencies: dependencies))
        self.dependencies = dependencies
        self.onChanged = onChanged
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.lg, pinnedViews: [.sectionHeaders]) {
                header
                if viewModel.canSeeInside {
                    Section {
                        memberContent
                    } header: {
                        CircleOverviewTabBar(selection: $tab)
                            .padding(.vertical, Spacing.xs)
                            // Opaque past the screen margins, so nothing shows beside it while pinned.
                            .background(colors.background.padding(.horizontal, -Spacing.screenMargin))
                    }
                } else if viewModel.hasLoaded {
                    CircleOverviewOutsider(viewModel: viewModel) { join() }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, Spacing.xl)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle(viewModel.circle.name)
        .inlineTitle()
        .navigationDestination(isPresented: $showRecap) {
            RecapView(viewModel: RecapViewModel(dependencies: dependencies, subject: .circle(viewModel.circle)))
        }
        .navigationDestination(isPresented: $showChat) {
            CircleChatView(viewModel: CircleChatViewModel(
                circle: viewModel.circle,
                canAnnounce: viewModel.isOwnerOrAdmin,
                dependencies: dependencies
            ))
            .theme(Theme.builtIn(id: viewModel.circle.themeID))
        }
        .sheet(isPresented: $showChallengeEditor) {
            ChallengeEditorView(viewModel: ChallengeEditorViewModel(dependencies: dependencies, circle: viewModel.circle)) { _ in
                challengeReload += 1
            }
        }
        .navigationDestination(isPresented: $showMembers) {
            CircleMembersPage(viewModel: viewModel, dependencies: dependencies) { leave() }
                .theme(Theme.builtIn(id: viewModel.circle.themeID))
        }
        .sheet(isPresented: $showEditor) {
            CircleEditorView(viewModel: CircleEditorViewModel(dependencies: dependencies, circle: viewModel.circle)) { updated in
                Task {
                    await viewModel.update(updated)
                    onChanged()
                }
            }
        }
        .sheet(item: $selectedMember) { member in
            CircleOverviewMemberSheet(member: member, viewModel: viewModel)
        }
        .sheet(item: $linkTarget) { sharedGoal in
            SharedGoalLinkSheet(sharedGoal: sharedGoal, viewModel: viewModel)
                .theme(Theme.builtIn(id: viewModel.circle.themeID))
        }
        .sheet(isPresented: $showSharedGoalEditor) {
            SharedGoalEditorSheet(viewModel: viewModel)
                .theme(Theme.builtIn(id: viewModel.circle.themeID))
        }
        .alert("Message of the day", isPresented: $showMOTD) {
            TextField("Something for everyone today", text: $motdDraft)
            Button("Post") { Task { await viewModel.setMessageOfTheDay(motdDraft) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert(
            "Couldn't do that",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: {
                if !$0 {
                    viewModel.clearError()
                }
            })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(viewModel.errorMessage ?? "") }
        .task { await viewModel.load() }
        .task(id: scenePhase) {
            // Members' check-ins appear while the circle is open, without leaving and coming back.
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                await viewModel.load()
            }
        }
        .onChange(of: viewModel.blockChanges) { _, _ in people?.changed() }
        .reloadingWhenPeopleChange { await viewModel.load() }
        // A welcome or a cheer lasts a few seconds, then everyone settles.
        .task(id: viewModel.podMood) {
            guard viewModel.podMood != .calm else { return }
            try? await Task.sleep(for: .seconds(reduceMotion ? 2 : 3.5))
            guard !Task.isCancelled else { return }
            viewModel.settleMood()
        }
        .task(id: viewModel.notice) {
            guard viewModel.notice != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            viewModel.clearNotice()
        }
        // Leaving a section leaves its error behind.
        .onChange(of: tab) { _, _ in viewModel.clearSharedGoalError() }
        .theme(Theme.builtIn(id: viewModel.circle.themeID))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.circleDetail")
    }

    // MARK: Header

    private var header: some View {
        CircleOverviewHeader(
            circle: viewModel.circle,
            showsChat: viewModel.canSeeInside && dependencies.messages != nil,
            canManage: viewModel.isOwnerOrAdmin,
            inviteCode: viewModel.inviteCode,
            pendingRequestCount: viewModel.pendingRequests.count,
            onChat: { showChat = true },
            onEdit: { showEditor = true },
            onNewChallenge: { showChallengeEditor = true },
            onMessageOfTheDay: {
                motdDraft = viewModel.circle.messageOfTheDay ?? ""
                showMOTD = true
            },
            onRequests: { showMembers = true }
        )
    }

    // MARK: Sections

    /// What a member sees under the section bar: anything that needs saying on every section,
    /// then the section itself.
    @ViewBuilder private var memberContent: some View {
        if let notice = viewModel.notice {
            NoticeBanner(notice, kind: .success)
        }
        if let milestone = viewModel.milestoneMoment {
            CircleOverviewMilestoneBanner(milestone: milestone, moreCount: viewModel.freshMilestones.count - 1) {
                viewModel.dismissMilestones()
            }
        }
        switch tab {
        case .overview:
            CircleOverviewSection(
                viewModel: viewModel,
                dependencies: dependencies,
                challengeReload: challengeReload,
                onSelectMember: { selectedMember = $0 },
                onShow: { show($0) },
                onLink: { linkTarget = $0 },
                onNewSharedGoal: { showSharedGoalEditor = true },
                onNewChallenge: { showChallengeEditor = true }
            )
        case .activity:
            CircleGroupCommitmentsSection(circleID: viewModel.circle.id, dependencies: dependencies)
            CircleAchievementsStrip(circle: viewModel.circle, dependencies: dependencies)
            CircleOverviewActivitySection(viewModel: viewModel, onShow: { show($0) }) {
                showRecap = true
            }
        case .goals:
            SharedGoalsSection(viewModel: viewModel, onLink: { linkTarget = $0 }, onNew: { showSharedGoalEditor = true })
        case .members:
            EmptyView() // its own page; see `show`
        }
    }

    private func show(_ section: CircleOverviewTab) {
        if section == .members {
            showMembers = true
        } else {
            tab = section
        }
    }

    private func join() {
        Task {
            await viewModel.primaryAction()
            onChanged()
        }
    }

    private func leave() {
        Task {
            await viewModel.primaryAction()
            showMembers = false
            tab = .overview
            onChanged()
        }
    }
}

/// Everyone in the circle, with the things that belong to membership: requests, leaderboard, invite code, leaving.
private struct CircleMembersPage: View {
    let viewModel: CircleDetailViewModel
    let dependencies: AppDependencies
    let onLeave: () -> Void
    @State private var selectedMember: CircleDetailViewModel.MemberProgress?
    @State private var showLeaderboard = false
    @Environment(\.colors) private var colors

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let notice = viewModel.notice {
                    NoticeBanner(notice, kind: .success)
                }
                CircleOverviewMembersSection(
                    viewModel: viewModel,
                    onSelectMember: { selectedMember = $0 },
                    onLeaderboard: { showLeaderboard = true },
                    onLeave: onLeave
                )
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle(viewModel.circle.name)
        .inlineTitle()
        .sheet(item: $selectedMember) { member in
            CircleOverviewMemberSheet(member: member, viewModel: viewModel)
        }
        .sheet(isPresented: $showLeaderboard) {
            CircleLeaderboardView(viewModel: CircleLeaderboardViewModel(circle: viewModel.circle, dependencies: dependencies))
        }
    }
}

/// A member's Milo, drawn from the look on their profile. Shows the default Milo when they
/// haven't customised theirs or have chosen not to show it.
struct MemberMilo: View {
    let profile: UserProfile?
    var size: CGFloat = Size.miloRow
    var state: MiloAnimationState = .happy
    /// Draw the frame this person wears around their Milo (rows and leaderboards). Off where a picture is drawn beside it.
    var framed = true
    @Environment(\.dependencies) private var dependencies

    var body: some View {
        let shown = (profile?.sharesMilo ?? true) || profile?.id == dependencies.currentUserID
        ProfileFrameView(rewardID: framed ? profile?.equippedFrameID : nil, size: size) { inner in
            MiloAvatarView(
                state: state,
                size: inner,
                style: MiloStyle(dependencies.cosmetics.portable(shown ? profile?.miloAppearance : nil)),
                animated: false
            )
        }
        .accessibilityHidden(true)
    }
}
