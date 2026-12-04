import InItCore
import InItDesignSystem
import SwiftUI

/// One person: who they are, where you stand with them, and what you can do. An accepted friend also shows their banner,
/// their Milo (if they allow it), what you share, the achievements they show friends and the goals they shared with a
/// circle you're both in. Requests and strangers see only the basic profile; see `FriendProfileViewModel`.
struct FriendProfileView: View {
    enum Action {
        case friendship(FriendshipAction)
        case block
    }

    let person: FriendProfile
    let status: FriendConnection.Status?
    let presence: FriendPresence
    let dependencies: AppDependencies
    /// Opens another person's profile (a mutual friend). `nil`: their names aren't links.
    var openPerson: ((FriendProfile) -> FriendProfileView)?
    /// Carries out an action and answers where the viewer now stands with this person.
    let perform: (Action) async -> FriendConnection.Status?
    @State private var viewModel: FriendProfileViewModel
    @State private var confirmBlock = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    init(
        person: FriendProfile,
        status: FriendConnection.Status?,
        presence: FriendPresence,
        dependencies: AppDependencies,
        openPerson: ((FriendProfile) -> FriendProfileView)? = nil,
        perform: @escaping (Action) async -> FriendConnection.Status?
    ) {
        self.person = person
        self.status = status
        self.presence = presence
        self.dependencies = dependencies
        self.openPerson = openPerson
        self.perform = perform
        _viewModel = State(initialValue: FriendProfileViewModel(
            person: person,
            status: status,
            repository: dependencies.friendProfileDetails,
            blocks: dependencies.blocks,
            circles: dependencies.circles,
            viewer: dependencies.currentUserID
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    identity
                    if viewModel.isFriend {
                        if let appearance = viewModel.milo {
                            miloCard(appearance)
                        }
                        inCommon
                        if !viewModel.achievements.isEmpty {
                            achievements
                        }
                        if !viewModel.sharedGoals.isEmpty {
                            goals
                        }
                    }
                    if viewModel.sharedGoals.isEmpty {
                        // Goals and progress stay private unless the person shared them with a circle you're both in.
                        Label("Their goals are private unless they share them with a circle you're in.", systemImage: "lock")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    actions
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.screenMargin)
            }
        }
        .background(colors.background)
        .navigationTitle(person.displayName)
        .inlineTitle()
        .task(id: status) {
            viewModel.update(status: status)
            await viewModel.load()
        }
        .refreshable { await viewModel.load() }
        .confirmationDialog("Block @\(person.handle)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    await viewModel.changed(to: perform(.block))
                    dismiss()
                }
            }
        } message: {
            Text("You won't see each other anywhere in InIt, and any friendship ends. They aren't told.")
        }
        .accessibilityIdentifier("screen.friendProfile")
    }

    // MARK: Header

    /// The banner across the full width, with their picture overlapping its lower edge.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner
                .frame(maxWidth: .infinity)
                .frame(height: Size.profileBanner)
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("\(person.displayName)'s banner")
                .accessibilityIdentifier("friend.banner")
            FramedAvatar(
                initials: PersonInitials.display(for: person.displayName), url: viewModel.avatar, size: Size.profileAvatar,
                frameID: person.equippedFrameID
            )
            .overlay(alignment: .bottomTrailing) {
                if viewModel.isFriend {
                    PresenceDot(presence)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(person.displayName)'s picture")
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.top, -Size.profileAvatar / 2)
            .accessibilityIdentifier("friend.avatar")
        }
    }

    @ViewBuilder
    private var banner: some View {
        switch viewModel.banner {
        case let .reward(id):
            ProfileBannerView(rewardID: id, height: Size.profileBanner)
        case let .photo(path):
            // Loaded only through the app's picture resolver (a short-lived signed link), never as a raw link.
            RemoteImage(url: path, resolvesProfilePicture: true)
        case .pattern:
            // The same default as the owner's own profile.
            Banner(seed: Banner.seed(for: person.handle), height: Size.profileBanner)
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(person.displayName).font(Typography.title2).foregroundStyle(colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(person.handle)").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            if viewModel.isFriend {
                Text(presence.title).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    .accessibilityLabel("Status: \(presence.title)")
                    .accessibilityIdentifier("friend.presence")
            }
            if let bio = person.bio, !bio.isEmpty {
                Text(bio).font(Typography.body).foregroundStyle(colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.xs)
                    .accessibilityIdentifier("friend.bio")
            }
        }
    }

    // MARK: Milo

    private func miloCard(_ appearance: MiloAppearance) -> some View {
        HStack(spacing: Spacing.md) {
            MiloAvatarView(
                state: .waving,
                size: Size.miloCompanion,
                style: MiloStyle(appearance),
                seed: Banner.seed(for: person.id.description)
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Their Milo").font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text("Dressed the way \(person.displayName) likes.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(person.displayName)'s Milo")
        .accessibilityIdentifier("friend.milo")
    }

    // MARK: In common

    private var inCommon: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("What you share")
            switch viewModel.state {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Loading what you share")
            case .failed:
                NoticeBanner("Couldn't load what you share. Pull down to try again.", kind: .info)
            case .loaded:
                if let shared = viewModel.shared,
                   shared.sharedCircleCount + shared.sharedChallengeCount + shared.mutualFriendCount > 0 {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        if shared.sharedCircleCount > 0 {
                            commonGroup(
                                count(shared.sharedCircleCount, "circle"), systemImage: "person.3", id: "friend.shared.circles",
                                more: shared.sharedCircleCount - shared.sharedCircles.count
                            ) {
                                ForEach(shared.sharedCircles) { circleRow($0) }
                            }
                        }
                        if shared.sharedChallengeCount > 0 {
                            commonGroup(
                                count(shared.sharedChallengeCount, "challenge"), systemImage: "flag.2.crossed",
                                id: "friend.shared.challenges", more: shared.sharedChallengeCount - shared.sharedChallenges.count
                            ) {
                                ForEach(shared.sharedChallenges) { challengeRow($0) }
                            }
                        }
                        if shared.mutualFriendCount > 0 {
                            commonGroup(
                                count(shared.mutualFriendCount, "mutual friend"), systemImage: "person.2",
                                id: "friend.shared.friends", more: shared.mutualFriendCount - shared.mutualFriends.count
                            ) {
                                ForEach(shared.mutualFriends) { friendRow($0) }
                            }
                        }
                    }
                } else {
                    Text("No circles, challenges or other friends in common yet.")
                        .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("friend.shared.empty")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friend.shared")
    }

    private func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }

    private func commonGroup(
        _ title: String, systemImage: String, id: String, more: Int, @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label(title, systemImage: systemImage)
                .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                rows()
            }
            if more > 0 {
                Text("and \(more) more").font(Typography.caption).foregroundStyle(colors.textSecondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func circleRow(_ shared: FriendSharedCircle) -> some View {
        if let circle = viewModel.circle(shared) {
            NavigationLink { CircleDetailView(circle: circle, dependencies: dependencies) } label: {
                linkLabel(shared.name)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the circle")
        } else {
            plainLabel(shared.name)
        }
    }

    @ViewBuilder
    private func challengeRow(_ challenge: FriendSharedChallenge) -> some View {
        if challenge.isCommitment {
            NavigationLink {
                GroupCommitmentDetailView(commitmentID: GroupCommitmentID(challenge.id), dependencies: dependencies)
            } label: {
                linkLabel(challenge.title)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the challenge")
        } else {
            plainLabel(challenge.title)
        }
    }

    private func friendRow(_ friend: FriendProfile) -> some View {
        HStack(spacing: Spacing.sm) {
            // Their photo only through the picture resolver, and only a picture in their own folder.
            Avatar(initials: PersonInitials.display(for: friend.displayName), url: friend.shownPicture(.avatar), size: Size.miloRow)
                .accessibilityHidden(true)
            if let openPerson {
                NavigationLink { openPerson(friend) } label: {
                    linkLabel(friend.displayName)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens their profile")
            } else {
                plainLabel(friend.displayName)
            }
        }
    }

    private func linkLabel(_ text: String) -> some View {
        HStack(spacing: Spacing.sm) {
            Text(text).font(Typography.body).foregroundStyle(colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Spacing.sm)
            Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textTertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: Size.minimumTouchTarget)
        .contentShape(Rectangle())
    }

    private func plainLabel(_ text: String) -> some View {
        Text(text).font(Typography.body).foregroundStyle(colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: Size.minimumTouchTarget, alignment: .leading)
    }

    // MARK: Achievements

    private var achievements: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Achievements")
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Size.achievementTile), spacing: Spacing.sm, alignment: .top)],
                alignment: .leading,
                spacing: Spacing.md
            ) {
                ForEach(viewModel.achievements) { definition in
                    VStack(spacing: Spacing.xs) {
                        AchievementBadgeView(
                            artworkID: definition.artworkID,
                            rarity: definition.rarity.badge,
                            size: Size.iconBadge + Spacing.sm
                        )
                        Text(definition.title).font(Typography.caption).foregroundStyle(colors.textPrimary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Achievement: \(definition.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friend.achievements")
    }

    // MARK: Goals

    private var goals: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Goals shared with your circles")
            ForEach(viewModel.sharedGoals) { goal in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text(goal.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Spacing.sm)
                        Text(CircleOverviewText.percent(goal.fraction)).font(Typography.numeralSmall)
                            .foregroundStyle(colors.textPrimary)
                    }
                    ProgressBar(progress: goal.fraction).accessibilityHidden(true)
                    Text(goalCaption(goal)).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.md)
                .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("friend.goals")
    }

    private func goalCaption(_ goal: FriendSharedGoal) -> String {
        let period = switch goal.period {
        case .day: goal.isComplete ? "Done today" : "Today"
        case .week: goal.isComplete ? "Done this week" : "This week"
        case .month: goal.isComplete ? "Done this month" : "This month"
        case .total: goal.isComplete ? "Done" : "So far"
        }
        guard !goal.circleNames.isEmpty else { return period }
        return "\(period) · shared with \(goal.circleNames.joined(separator: ", "))"
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            switch viewModel.status {
            case .none:
                button("Add friend", .friendship(.request), id: "friend.add")
            case .incoming:
                button("Accept request", .friendship(.accept), id: "friend.accept")
                button("Decline", .friendship(.decline), variant: .secondary, id: "friend.decline")
            case .outgoing:
                button("Cancel request", .friendship(.remove), variant: .secondary, id: "friend.cancel")
            case .friends:
                NavigationLink { DirectChatView(friend: person, dependencies: dependencies) } label: {
                    Label("Message", systemImage: "bubble.left")
                }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("friend.message")
                ShareLink(item: "Find me on InIt: @\(person.handle)") { Label("Share profile", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("friend.share")
                button("Remove friend", .friendship(.remove), variant: .secondary, id: "friend.remove")
            }
            Button("Block @\(person.handle)", role: .destructive) { confirmBlock = true }
                .buttonStyle(.inIt(.destructive, fullWidth: true))
                .accessibilityIdentifier("friend.block")
        }
        .padding(.top, Spacing.sm)
    }

    private func button(_ title: String, _ action: Action, variant: ButtonVariant = .primary, id: String) -> some View {
        Button(title) { Task { await viewModel.changed(to: perform(action)) } }
            .buttonStyle(.inIt(variant, fullWidth: true))
            .accessibilityIdentifier(id)
    }
}
