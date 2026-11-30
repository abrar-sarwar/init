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
    }

    public private(set) var circle: InItCore.Circle
    public private(set) var membership: CircleMembershipStatus = .notMember
    public private(set) var members: [MemberProgress] = []
    public private(set) var collective: CollectiveSnapshot?
    public private(set) var leaderboard: [LeaderboardEntry] = []
    public private(set) var pendingRequests: [UserProfile] = []
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    private let dependencies: AppDependencies

    public init(circle: InItCore.Circle, dependencies: AppDependencies) {
        self.circle = circle
        self.dependencies = dependencies
    }

    private var manager: (any CircleManaging)? {
        dependencies.circleManager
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

    public func load() async {
        guard let manager else { return }
        if let fresh = try? await manager.circle(id: circle.id) {
            circle = fresh
        }
        membership = await manager.membership(of: dependencies.currentUserID, in: circle.id)
        inviteCode = await manager.inviteCode(for: circle.id, requestedBy: dependencies.currentUserID)
        guard membership.isMember else {
            members = []
            collective = nil
            pendingRequests = []
            leaderboard = []
            return
        }
        let ids = await manager.members(of: circle.id)
        let profiles = await (try? dependencies.profiles.profiles(for: ids)) ?? []
        let now = dependencies.dateProvider.now()
        var result: [MemberProgress] = []
        var snapshots: [ProgressSnapshot] = []
        for id in ids {
            guard let profile = profiles.first(where: { $0.id == id }) else { continue }
            let role: CircleMembershipRole? = {
                if case let .member(r) = membership, id == dependencies.currentUserID {
                    return r
                }
                return id == circle.ownerID ? .owner : .member
            }()
            let goals = await ((try? dependencies.goals.goals(ownedBy: id)) ?? [])
                .filter { $0.visibility != .private && $0.sharedWith.contains(circle.id) }
            var items: [GoalProgressItem] = []
            for goal in goals {
                let entries = await (try? dependencies.goals.entries(for: goal.id)) ?? []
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
        if isOwnerOrAdmin {
            let requestIDs = await manager.pendingRequests(for: circle.id, requestedBy: dependencies.currentUserID)
            pendingRequests = await (try? dependencies.profiles.profiles(for: requestIDs)) ?? []
        }
    }

    public func primaryAction() async {
        guard let manager else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            switch (membership, circle.visibility) {
            case (.member, _): try await manager.leave(circleID: circle.id, userID: dependencies.currentUserID)
            case (.notMember, .public): try await manager.join(circleID: circle.id, userID: dependencies.currentUserID)
            case (.notMember, .requestOnly): try await manager.requestToJoin(circleID: circle.id, userID: dependencies.currentUserID)
            default: break
            }
            await load()
        } catch let error as CircleError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Something went wrong."
        }
    }

    public func resolve(_ user: UserProfile, approve: Bool) async {
        do {
            try await manager?.resolveRequest(circleID: circle.id, userID: user.id, approve: approve, by: dependencies.currentUserID)
        } catch {
            errorMessage = (error as? CircleError)?.errorDescription ?? "Couldn't update that request."
        }
        await load()
    }

    public func setMessageOfTheDay(_ text: String) async {
        var updated = circle
        updated.messageOfTheDay = text.isEmpty ? nil : text
        do { try await manager?.update(updated, by: dependencies.currentUserID) } catch {
            errorMessage = (error as? CircleError)?.errorDescription ?? "Couldn't post that."
        }
        await load()
    }

    public func update(_ circle: InItCore.Circle) async {
        self.circle = circle
        await load()
    }

    public func clearError() {
        errorMessage = nil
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
    @State private var challengeReload = 0
    @State private var motdDraft = ""
    @Environment(\.colors) private var colors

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
                actionRow
                if viewModel.membership.isMember, dependencies.messages != nil {
                    NavigationLink {
                        CircleChatView(viewModel: CircleChatViewModel(
                            circle: viewModel.circle,
                            canAnnounce: viewModel.isOwnerOrAdmin,
                            dependencies: dependencies
                        ))
                        .theme(Theme.builtIn(id: viewModel.circle.themeID))
                    } label: {
                        Label("Open group chat", systemImage: "bubble.left.and.bubble.right.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("circle.openChat")
                }
                if let motd = viewModel.circle.messageOfTheDay, viewModel.membership.isMember {
                    motdCard(motd)
                }
                if let about = viewModel.circle.about {
                    Text(about).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
                if viewModel.canSeeInside {
                    collectiveCard
                    if LeaderboardEngine.isActive(for: viewModel.circle) {
                        leaderboardCard
                        Button { showLeaderboard = true } label: { Label("Weekly, monthly and past results", systemImage: "chart.bar") }
                            .buttonStyle(.inIt(.tertiary, fullWidth: true))
                            .accessibilityIdentifier("circle.leaderboard.more")
                    }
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
                        .accessibilityIdentifier("circle.menu")
                }
            }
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
        .theme(Theme.builtIn(id: viewModel.circle.themeID))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.circleDetail")
    }

    private var badges: some View {
        FlowLayout(spacing: Spacing.xs) {
            VisibilityChip(viewModel.circle.visibility)
            Chip("\(viewModel.circle.memberCount) members", systemImage: "person.2")
            if viewModel.circle.isOfficial {
                Chip("Official starter community", systemImage: "checkmark.seal", tone: .info)
            }
            ForEach(viewModel.circle.focusCategories.prefix(2)) { Chip($0.displayName, systemImage: $0.symbolName) }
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

    private func motdCard(_ text: String) -> some View {
        Card(tinted: true) {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: "megaphone.fill").foregroundStyle(colors.accentStrong)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Message of the day").font(Typography.label).foregroundStyle(colors.textTertiary)
                    Text(text).font(Typography.body).foregroundStyle(colors.textPrimary)
                }
            }
        }
    }

    private var collectiveCard: some View {
        Card {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: viewModel.collective?.averageCompletion ?? 0, size: 72, lineWidth: 9)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Collective progress").font(Typography.headline)
                    if let c = viewModel.collective, c.participantCount > 0 {
                        Text(
                            "\(Int((c.averageCompletion * 100).rounded()))% average across \(c.participantCount) shared \(c.participantCount == 1 ? "goal" : "goals") · \(c.completedCount) done this period"
                        )
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    } else {
                        Text("Appears when members share goals with this circle.").font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
            }
        }
        .accessibilityIdentifier("circle.collective")
    }

    private var leaderboardCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack {
                    Label("This period", systemImage: "trophy.fill").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Spacer()
                    Text("by consistency").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
                if viewModel.leaderboard.isEmpty {
                    Text("Share a goal with this circle to appear here.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                ForEach(viewModel.leaderboard) { entry in
                    let member = viewModel.members.first { $0.id == entry.userID }
                    HStack(spacing: Spacing.md) {
                        Text(entry.rank <= 3 ? ["🥇", "🥈", "🥉"][entry.rank - 1] : "\(entry.rank)").font(Typography.headline).frame(width: 30)
                        Avatar(initials: member?.profile.initials ?? "?", url: member?.profile.avatarURL, size: 32)
                        Text(member?.profile.displayName ?? "Member").font(Typography.body).lineLimit(1)
                        Spacer()
                        Text("\(Int((entry.score * 100).rounded()))%").font(Typography.bodyEmphasis).foregroundStyle(colors.accentStrong)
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
            SectionHeader("Members", subtitle: viewModel.members.isEmpty ? nil : "and what they're working on")
            ForEach(viewModel.members) { member in
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        HStack(spacing: Spacing.md) {
                            Avatar(initials: member.profile.initials, url: member.profile.avatarURL, size: 40)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(member.profile.displayName).font(Typography.bodyEmphasis)
                                Text("@\(member.profile.handle)" + (member.role == .owner ? " · owner" : "")).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                            }
                            Spacer()
                            if !member.sharedGoals.isEmpty {
                                ProgressRing(progress: member.averageCompletion, size: 34, lineWidth: 5)
                            }
                        }
                        ForEach(member.sharedGoals) { item in
                            HStack {
                                Image(systemName: item.goal.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: 20)
                                Text(item.goal.title).font(Typography.footnote)
                                Spacer()
                                Text(ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric)).font(Typography.caption)
                                    .foregroundStyle(colors.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var requestsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Join requests")
            ForEach(viewModel.pendingRequests) { user in
                Card(padding: Spacing.md) {
                    HStack {
                        Avatar(initials: user.initials, url: user.avatarURL, size: 36)
                        Text(user.displayName).font(Typography.bodyEmphasis)
                        Spacer()
                        Button("Approve") { Task { await viewModel.resolve(user, approve: true) } }.buttonStyle(.inItTertiary)
                        Button("Decline") { Task { await viewModel.resolve(user, approve: false) } }.buttonStyle(.inIt(.destructive))
                    }
                }
            }
        }
    }

    private func rulesCard(_ rules: String) -> some View {
        Card(padding: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Circle rules").font(Typography.label).foregroundStyle(colors.textTertiary)
                Text(rules).font(Typography.footnote).foregroundStyle(colors.textPrimary)
            }
        }
    }

    private func inviteCard(_ code: String) -> some View {
        Card(padding: Spacing.md, tinted: true) {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Invite code").font(Typography.label).foregroundStyle(colors.textTertiary)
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
