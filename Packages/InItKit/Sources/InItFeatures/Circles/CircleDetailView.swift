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
    private var hasCheered = false
    private let dependencies: AppDependencies

    public init(circle: InItCore.Circle, dependencies: AppDependencies) {
        self.circle = circle
        self.dependencies = dependencies
    }

    private var manager: (any CircleManaging)? {
        dependencies.circleManager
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

    public func load() async {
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
                .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) }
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
            ? LeaderboardEngine.rank(result.map { m in .init(userID: m.id, goals: m.sharedGoals.map { ($0.goal.category, $0.snapshot) }) })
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
        // A shared milestone gets one cheer per visit, not a party that never ends.
        if everyoneDone, !hasCheered, podMood == .calm {
            hasCheered = true
            podMood = .celebrating
        }
    }

    public func settleMood() {
        podMood = .calm
    }

    public func primaryAction() async {
        guard let manager else { return }
        isWorking = true
        defer { isWorking = false }
        let wasMember = membership.isMember
        do {
            switch (membership, circle.visibility) {
            case (.member, _): try await manager.leave(circleID: circle.id, userID: me)
            case (.notMember, .public): try await manager.join(circleID: circle.id, userID: me)
            case (.notMember, .requestOnly): try await manager.requestToJoin(circleID: circle.id, userID: me)
            default: break
            }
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

@MainActor
public struct CircleDetailView: View {
    @State private var viewModel: CircleDetailViewModel
    private let dependencies: AppDependencies
    private let onChanged: () -> Void
    @State private var showEditor = false
    @State private var showMOTD = false
    @State private var showChallengeEditor = false
    @State private var showLeaderboard = false
    @State private var showMembers = false
    @State private var showRecap = false
    @State private var showChat = false
    @State private var podWidth: CGFloat = 320
    @State private var selectedMember: CircleDetailViewModel.MemberProgress?
    @State private var challengeReload = 0
    @State private var motdDraft = ""
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Absent in previews and tests that show this screen without the shell.
    @Environment(PeopleSignal.self) private var people: PeopleSignal?

    public init(circle: InItCore.Circle, dependencies: AppDependencies, onChanged: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: CircleDetailViewModel(circle: circle, dependencies: dependencies))
        self.dependencies = dependencies
        self.onChanged = onChanged
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                CircleHeader(
                    name: viewModel.circle.name,
                    tagline: viewModel.circle.tagline ?? "",
                    emoji: viewModel.circle.emoji,
                    avatarURL: viewModel.circle.avatarURL,
                    bannerURL: viewModel.circle.bannerURL,
                    seed: viewModel.circle.name.hashValue
                )
                badges
                podSection
                actionRow
                if let notice = viewModel.notice {
                    NoticeBanner(notice, kind: .success)
                }
                if let motd = viewModel.circle.messageOfTheDay, viewModel.membership.isMember {
                    motdCard(motd)
                }
                if let about = viewModel.circle.about {
                    Text(about).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
                if viewModel.canSeeInside {
                    collectiveCard
                    ChallengeListSection(
                        "Challenges",
                        subtitle: "Shared efforts in this circle",
                        source: .circle(viewModel.circle.id),
                        dependencies: dependencies,
                        emptyMessage: viewModel
                            .isOwnerOrAdmin ? "No challenges yet. Start one for the circle." : "No challenges yet. Admins can start one.",
                        reloadToken: challengeReload
                    )
                    if viewModel.isOwnerOrAdmin {
                        Button { showChallengeEditor = true } label: { Label("New challenge", systemImage: "plus") }
                            .buttonStyle(.inIt(.secondary, fullWidth: true))
                            .accessibilityIdentifier("circle.newChallenge")
                    }
                    membersSection
                    if dependencies.messages != nil {
                        chatLink
                    }
                    if LeaderboardEngine.isActive(for: viewModel.circle) {
                        leaderboardCard
                        Button { showLeaderboard = true } label: { Label("Weekly, monthly and past results", systemImage: "chart.bar") }
                            .buttonStyle(.inIt(.tertiary, fullWidth: true))
                            .accessibilityIdentifier("circle.leaderboard.more")
                    }
                    Button { showRecap = true } label: { Label("Circle recap", systemImage: "leaf") }
                        .buttonStyle(.inIt(.tertiary, fullWidth: true))
                        .accessibilityIdentifier("circle.recap")
                }
                if viewModel.isOwnerOrAdmin && !viewModel.pendingRequests.isEmpty {
                    requestsSection
                }
                if let rules = viewModel.circle.rules {
                    rulesCard(rules)
                }
                if let code = viewModel.inviteCode {
                    inviteCard(code)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle(viewModel.circle.name)
        .inlineTitle()
        .toolbar {
            if viewModel.isOwnerOrAdmin {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { showEditor = true } label: { Label("Edit circle", systemImage: "pencil") }
                        Button { motdDraft = viewModel.circle.messageOfTheDay ?? ""
                            showMOTD = true
                        } label: { Label("Message of the day", systemImage: "megaphone") }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Circle settings")
                        .accessibilityIdentifier("circle.menu")
                }
            }
        }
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
        .sheet(isPresented: $showLeaderboard) {
            CircleLeaderboardView(viewModel: CircleLeaderboardViewModel(circle: viewModel.circle, dependencies: dependencies))
        }
        .sheet(isPresented: $showEditor) {
            CircleEditorView(viewModel: CircleEditorViewModel(dependencies: dependencies, circle: viewModel.circle)) { updated in
                Task { await viewModel.update(updated)
                    onChanged()
                }
            }
        }
        .sheet(isPresented: $showMembers) {
            CircleMembersSheet(viewModel: viewModel) { member in
                showMembers = false
                selectedMember = member
            }
        }
        .sheet(item: $selectedMember) { member in
            CircleMemberSheet(member: member, viewModel: viewModel)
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
        .theme(Theme.builtIn(id: viewModel.circle.themeID))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.circleDetail")
    }

    // MARK: Identity

    private var badges: some View {
        FlowLayout(spacing: Spacing.xs) {
            VisibilityChip(viewModel.circle.visibility)
            if viewModel.circle.isDevelopmentExample {
                Chip("Development example", systemImage: "theatermasks", tone: .warning)
            }
            Chip(
                "\(viewModel.circle.memberCount.formatted()) \(viewModel.circle.memberCount == 1 ? "member" : "members")",
                systemImage: "person.2"
            )
            if viewModel.circle.isOfficial {
                Chip("Official starter community", systemImage: "checkmark.seal", tone: .info)
            }
            ForEach(viewModel.circle.focusCategories.prefix(2)) { Chip($0.displayName, systemImage: $0.symbolName) }
        }
    }

    // MARK: Pod

    /// The circle as its members' Milos. The main picture on this screen.
    private var podSection: some View {
        VStack(spacing: Spacing.md) {
            PodView(
                members: viewModel.podMembers(),
                overflow: viewModel.pod?.roster.overflow ?? 0,
                style: viewModel.pod?.style ?? PodStyle.resolve(id: viewModel.circle.podStyleID, themeID: viewModel.circle.themeID),
                mood: viewModel.podMood,
                isClosed: viewModel.pod?.isClosed ?? true,
                width: podWidth,
                showsViewerTag: true,
                decorationID: viewModel.circle.podDecorationID
            ) { seat in
                selectedMember = viewModel.member(seat: seat.id)
            }
            // Headroom for hats and the "you" tag, which sit above the pod's own frame.
            .padding(.top, Spacing.xxxl)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { podWidth = max(
                Size.podMinimum,
                min($0 - Spacing.xl, Size.podMaximum)
            ) }
            .accessibilityIdentifier("circle.pod")
            if viewModel.canSeeInside {
                Button { showMembers = true } label: {
                    Text(podCaption).font(Typography.footnote).foregroundStyle(colors.accentStrong)
                        .frame(minHeight: Size.minimumTouchTarget)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows everyone in this circle")
                .accessibilityIdentifier("circle.members.all")
            } else {
                Text("Join to see who's growing in this pod.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Spacing.sm)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
    }

    private var podCaption: String {
        switch viewModel.podMood {
        case .celebrating: "Everyone's done for now. That's a pod."
        case .welcoming: "You're in the pod. Welcome!"
        default: "Tap a Milo to see who it is · See all members"
        }
    }

    @ViewBuilder private var actionRow: some View {
        switch viewModel.membership {
        case .member(.owner):
            Button { showEditor = true } label: { Label("Manage circle", systemImage: "slider.horizontal.3") }.buttonStyle(.inIt(
                .secondary,
                fullWidth: true
            ))
        case .member:
            Button { Task { await viewModel.primaryAction()
                onChanged()
            } } label: { Label("Leave circle", systemImage: "rectangle.portrait.and.arrow.right") }
                .buttonStyle(.inIt(.secondary, fullWidth: true)).accessibilityIdentifier("circle.leave")
        case .requested:
            Chip("Request sent", systemImage: "clock", tone: .info)
        case .notMember:
            if viewModel.circle.visibility == .public {
                Button { Task { await viewModel.primaryAction()
                    onChanged()
                } } label: { Label(viewModel.circle.isFull ? "Circle is full" : "Join circle", systemImage: "plus") }
                    .buttonStyle(.inIt(.primary, fullWidth: true)).disabled(viewModel.circle.isFull || viewModel.isWorking)
                    .accessibilityIdentifier("circle.join")
            } else if viewModel.circle.visibility == .requestOnly {
                Button { Task { await viewModel.primaryAction()
                    onChanged()
                } } label: { Label("Request to join", systemImage: "hand.raised") }
                    .buttonStyle(.inIt(.primary, fullWidth: true)).accessibilityIdentifier("circle.request")
            }
        }
    }

    /// Opens the chat through the stack's own destination, so the screen stays put while this one
    /// keeps updating underneath (a welcome settling, a count changing).
    private var chatLink: some View {
        Button { showChat = true } label: {
            Label("Open group chat", systemImage: "bubble.left.and.bubble.right.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(.inIt(.primary, fullWidth: true))
        .accessibilityIdentifier("circle.openChat")
    }

    // MARK: Content

    private func motdCard(_ text: String) -> some View {
        Card(style: .tinted) {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: "megaphone.fill").foregroundStyle(colors.accentStrong)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Message of the day").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    Text(text).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
            }
        }
    }

    private var collectiveCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Collective progress").font(Typography.headline)
                    Spacer()
                    if let c = viewModel.collective, c.participantCount > 0 {
                        Text("\(Int((c.averageCompletion * 100).rounded()))%").font(Typography.numeralSmall)
                            .foregroundStyle(colors.textPrimary)
                    }
                }
                if let c = viewModel.collective, c.participantCount > 0 {
                    ProgressBar(progress: c.averageCompletion)
                    Text(
                        "\(c.completedCount) of \(c.participantCount) shared \(c.participantCount == 1 ? "goal" : "goals") done this period"
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                } else {
                    Text("Appears when members share goals with this circle.").font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("circle.collective")
    }

    private var leaderboardCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack {
                    Label("This period", systemImage: "flag.fill").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Spacer()
                    Text("by consistency").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
                if viewModel.leaderboard.isEmpty {
                    Text("Share a goal with this circle to appear here.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                ForEach(viewModel.leaderboard) { entry in
                    let member = viewModel.members.first { $0.id == entry.userID }
                    HStack(spacing: Spacing.md) {
                        Text("\(entry.rank)").font(Typography.numeralSmall).foregroundStyle(colors.textSecondary).frame(width: 22)
                        MemberMilo(profile: member?.profile, size: Size.miloRow, state: entry.rank == 1 ? .proud : .happy)
                        Text(member?.profile.displayName ?? "Member").font(Typography.body).lineLimit(1)
                        Spacer()
                        Text("\(Int((entry.score * 100).rounded()))%").font(Typography.numeralSmall).foregroundStyle(colors.accentStrong)
                    }
                }
                Text("Ranks how consistently each person hits their own target, not who does the most.").font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
        }
        .accessibilityIdentifier("circle.leaderboard")
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Members", subtitle: viewModel.members.isEmpty ? nil : "and what they've chosen to share here")
            ForEach(viewModel.members) { member in
                Button { selectedMember = member } label: {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        HStack(spacing: Spacing.md) {
                            MemberMilo(profile: member.profile, size: Size.miloRow, state: member.hasFinishedShared ? .proud : .happy)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(member.profile.displayName).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                Text("@\(member.profile.handle)" + (member.role == .owner ? " · owner" : "")).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                            }
                            Spacer()
                            Avatar(initials: member.profile.initials, url: member.profile.avatarURL, size: 32)
                        }
                        ForEach(member.sharedGoals) { item in
                            HStack(spacing: Spacing.sm) {
                                Image(systemName: item.goal.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: 20)
                                Text(item.goal.title).font(Typography.footnote).foregroundStyle(colors.textPrimary)
                                Spacer()
                                Text(ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric)).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                            }
                        }
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(
                        colors.border,
                        lineWidth: Size.hairline
                    ))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("circle.member.\(member.profile.handle)")
            }
        }
    }

    private var requestsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Join requests")
            ForEach(viewModel.pendingRequests) { user in
                Card(padding: Spacing.md) {
                    HStack {
                        Text(user.displayName ?? "Circle applicant").font(Typography.bodyEmphasis)
                        Spacer()
                        Button("Approve") { Task { await viewModel.resolve(user, approve: true) } }.buttonStyle(.inItTertiary)
                        Button("Decline") { Task { await viewModel.resolve(user, approve: false) } }.buttonStyle(.inIt(.destructive))
                    }
                }
            }
        }
    }

    private func rulesCard(_ rules: String) -> some View {
        Card(padding: Spacing.md, style: .soft) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Circle rules").eyebrowStyle().foregroundStyle(colors.textTertiary)
                Text(rules).font(Typography.footnote).foregroundStyle(colors.textPrimary)
            }
        }
    }

    private func inviteCard(_ code: String) -> some View {
        Card(padding: Spacing.md, style: .tinted) {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Invite code").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    Text(code).font(Typography.numeral).foregroundStyle(colors.textPrimary).accessibilityIdentifier("circle.inviteCode")
                }
                Spacer()
                ShareLink(item: "Join my circle \"\(viewModel.circle.name)\" on InIt with code \(code)") {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.inItSecondary)
            }
        }
    }
}

/// A member's Milo, drawn from the look on their profile. Shows the default Milo when they
/// haven't customised theirs or have chosen not to show it.
struct MemberMilo: View {
    let profile: UserProfile?
    var size: CGFloat = Size.miloRow
    var state: MiloAnimationState = .happy
    @Environment(\.dependencies) private var dependencies

    var body: some View {
        let shown = (profile?.sharesMilo ?? true) || profile?.id == dependencies.currentUserID
        MiloAvatarView(
            state: state,
            size: size,
            style: MiloStyle(dependencies.cosmetics.portable(shown ? profile?.miloAppearance : nil)),
            animated: false
        )
        .accessibilityHidden(true)
    }
}

/// Everyone in the circle the viewer is allowed to see, as a plain list.
private struct CircleMembersSheet: View {
    let viewModel: CircleDetailViewModel
    let onSelect: (CircleDetailViewModel.MemberProgress) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    if viewModel.circle.memberCount > viewModel.members.count {
                        Text("Showing \(viewModel.members.count) of \(viewModel.circle.memberCount.formatted()) members.")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    ForEach(viewModel.members) { member in
                        Button { onSelect(member) } label: {
                            HStack(spacing: Spacing.md) {
                                MemberMilo(profile: member.profile)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(member.id == viewModel.me ? "\(member.profile.displayName) (you)" : member.profile.displayName)
                                        .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                    Text("@\(member.profile.handle)" + (member.role == .owner ? " · owner" : ""))
                                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                            }
                            .padding(.vertical, Spacing.xs)
                            .frame(minHeight: Size.minimumTouchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(Array(viewModel.blockedByMe), id: \.self) { id in
                        HStack {
                            Text("Someone you blocked").font(Typography.body).foregroundStyle(colors.textSecondary)
                            Spacer()
                            Button("Unblock") { Task { await viewModel.setBlocked(false, user: id) } }.buttonStyle(.inItTertiary)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Members")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("screen.circleMembers")
    }
}

/// One member, opened by tapping their Milo: who they are, what they share here, and a way to
/// cheer them on. Your own opens as your contribution to the circle.
private struct CircleMemberSheet: View {
    let member: CircleDetailViewModel.MemberProgress
    let viewModel: CircleDetailViewModel
    @State private var confirmBlock = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    @Environment(\.dependencies) private var dependencies

    private var isMe: Bool {
        member.id == viewModel.me
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    MemberMilo(profile: member.profile, size: Size.miloStage, state: .waving)
                    VStack(spacing: Spacing.xxs) {
                        Text(isMe ? "Your Milo" : member.profile.displayName).font(Typography.title2).foregroundStyle(colors.textPrimary)
                        Text("@\(member.profile.handle)" + (member.role == .owner ? " · owner" : ""))
                            .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                        if let bio = member.profile.bio, !isMe {
                            Text(bio).font(Typography.body).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                                .padding(.top, Spacing.xs)
                        }
                    }
                    shared
                    if !isMe {
                        cheers
                        Button(role: .destructive) { confirmBlock = true } label: { Label(
                            "Block \(member.profile.displayName)",
                            systemImage: "hand.raised"
                        ) }
                        .buttonStyle(.inIt(.destructive, fullWidth: true))
                        .accessibilityIdentifier("member.block")
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle(isMe ? "Your contribution" : "Member")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Block \(member.profile.displayName)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("Block", role: .destructive) {
                    Task {
                        await viewModel.setBlocked(true, user: member.id)
                        dismiss()
                    }
                }
            } message: {
                Text("You won't see each other's Milos, shared goals or profile details. You can unblock them from the member list.")
            }
        }
        .accessibilityIdentifier("screen.circleMember")
    }

    private var shared: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(isMe ? "What you share with this circle" : "Shared with this circle")
                .font(Typography.headline).foregroundStyle(colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if member.sharedGoals.isEmpty {
                Text(isMe
                    ? "Nothing yet. Open a goal, choose who can see it, and share it with this circle. Your other goals stay private."
                    : "Nothing shared here yet.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(member.sharedGoals) { item in
                GoalCard(item)
            }
        }
    }

    private var cheers: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Send a little encouragement").font(Typography.headline).foregroundStyle(colors.textPrimary)
            Text("Posts a short message in the circle's chat.").font(Typography.caption).foregroundStyle(colors.textTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(MiloChatReaction.allCases) { reaction in
                        Button {
                            Task {
                                await viewModel.cheer(member, with: reaction)
                                dismiss()
                            }
                        } label: {
                            VStack(spacing: Spacing.xxs) {
                                MiloAvatarView(state: MiloAnimationState(cue: reaction.cue.rawValue), size: 40, animated: false)
                                    .frame(width: 56, height: 52)
                                Text(reaction.label).font(Typography.label).foregroundStyle(colors.textSecondary).lineLimit(1)
                            }
                            .padding(Spacing.sm)
                            .frame(minWidth: 96)
                            .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                                colors.border,
                                lineWidth: Size.hairline
                            ))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(reaction.label)
                        .accessibilityIdentifier("member.cheer.\(reaction.rawValue)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
