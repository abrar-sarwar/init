import InItCore
import InItDesignSystem
import SwiftUI

/// The fourth section: who is here and what they chose to share, join requests for whoever runs
/// the circle, the opt-in leaderboard, the invite code, and the way out.
struct CircleOverviewMembersSection: View {
    let viewModel: CircleDetailViewModel
    let onSelectMember: (CircleDetailViewModel.MemberProgress) -> Void
    let onLeaderboard: () -> Void
    let onLeave: () -> Void
    @State private var confirmLeave = false
    @Environment(\.colors) private var colors

    private static let rankWidth = Spacing.xl
    private static let iconWidth = Spacing.lg + Spacing.xs
    private static let avatarSize = Spacing.xxl

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if viewModel.isOwnerOrAdmin, !viewModel.pendingRequests.isEmpty {
                requests
            }
            members
            if LeaderboardEngine.isActive(for: viewModel.circle) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    leaderboardCard
                    Button(action: onLeaderboard) { Label("Weekly, monthly and past results", systemImage: "chart.bar") }
                        .buttonStyle(.inIt(.tertiary, fullWidth: true))
                        .accessibilityIdentifier("circle.leaderboard.more")
                }
            }
            if let code = viewModel.inviteCode {
                inviteCard(code)
            }
            if case let .member(role) = viewModel.membership, role != .owner {
                Button { confirmLeave = true } label: { Label("Leave circle", systemImage: "rectangle.portrait.and.arrow.right") }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .disabled(viewModel.isWorking)
                    .accessibilityIdentifier("circle.leave")
            }
        }
        .confirmationDialog("Leave \(viewModel.circle.name)?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave circle", role: .destructive, action: onLeave)
                .accessibilityIdentifier("circle.leave.confirm")
        } message: {
            Text(
                "Anything you linked to this circle's shared goals stops counting here. What the garden has grown stays, and your own goals are untouched."
            )
        }
    }

    // MARK: Requests

    private var requests: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            CircleOverviewTitle("Join requests")
            ForEach(viewModel.pendingRequests) { user in
                Card(padding: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(user.displayName ?? "Circle applicant").font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                        HStack(spacing: Spacing.sm) {
                            Button("Approve") { Task { await viewModel.resolve(user, approve: true) } }
                                .buttonStyle(.inItTertiary)
                                .accessibilityIdentifier("circle.request.approve")
                            Button("Decline") { Task { await viewModel.resolve(user, approve: false) } }
                                .buttonStyle(.inIt(.destructive))
                                .accessibilityIdentifier("circle.request.decline")
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("circle.requests")
    }

    // MARK: Members

    private var members: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            CircleOverviewTitle("Members")
            Text(membersLine).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            ForEach(viewModel.members) { member in
                Button { onSelectMember(member) } label: { memberRow(member) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("circle.member.\(member.profile.handle)")
            }
            ForEach(Array(viewModel.blockedByMe), id: \.self) { id in
                HStack(spacing: Spacing.md) {
                    Text("Someone you blocked").font(Typography.body).foregroundStyle(colors.textSecondary)
                    Spacer(minLength: 0)
                    Button("Unblock") { Task { await viewModel.setBlocked(false, user: id) } }.buttonStyle(.inItTertiary)
                }
            }
        }
    }

    private var membersLine: String {
        let shown = viewModel.members.count, total = viewModel.circle.memberCount
        if total > shown {
            return "Showing \(shown.formatted()) of \(CircleOverviewText.members(total)), and what they've chosen to share here."
        }
        return "Everyone here, and what they've chosen to share with the circle."
    }

    private func memberRow(_ member: CircleDetailViewModel.MemberProgress) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.md) {
                MemberMilo(profile: member.profile, size: Size.miloRow, state: member.hasFinishedShared ? .proud : .happy, framed: false)
                VStack(alignment: .leading, spacing: 0) {
                    Text(member.id == viewModel.me ? "\(member.profile.displayName) (you)" : member.profile.displayName)
                        .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    Text("@\(member.profile.handle)" + roleSuffix(member.role))
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Spacer(minLength: 0)
                FramedAvatar(
                    initials: member.profile.initials, url: member.profile.avatarURL, size: Self.avatarSize,
                    frameID: member.profile.equippedFrameID
                )
                Image(systemName: "chevron.right").font(Typography.caption).foregroundStyle(colors.textTertiary)
                    .accessibilityHidden(true)
            }
            ForEach(member.sharedGoals) { item in
                HStack(spacing: Spacing.sm) {
                    Image(systemName: item.goal.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: Self.iconWidth)
                        .accessibilityHidden(true)
                    Text(item.goal.title).font(Typography.footnote).foregroundStyle(colors.textPrimary)
                    Spacer(minLength: Spacing.sm)
                    Text(ProgressFormatter.summary(item.snapshot, metric: item.goal.target.metric)).font(Typography.caption)
                        .foregroundStyle(colors.textSecondary)
                }
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: Size.hairline))
        .contentShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private func roleSuffix(_ role: CircleMembershipRole?) -> String {
        switch role {
        case .owner: " · owner"
        case .admin: " · admin"
        default: ""
        }
    }

    // MARK: Leaderboard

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
                        Text("\(entry.rank)").font(Typography.numeralSmall).foregroundStyle(colors.textSecondary)
                            .frame(width: Self.rankWidth)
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

    // MARK: Invite

    private func inviteCard(_ code: String) -> some View {
        Card(padding: Spacing.md, style: .tinted) {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Invite code").eyebrowStyle().foregroundStyle(colors.textTertiary)
                    // The code is ten characters: one line that shrinks to fit (large text sizes too), never broken mid-code.
                    Text(code).font(Typography.numeral).foregroundStyle(colors.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.4)
                        .accessibilityIdentifier("circle.inviteCode")
                }
                Spacer(minLength: Spacing.sm)
                ShareLink(item: CircleOverviewInvite.message(circle: viewModel.circle, code: code)) {
                    Label("Share", systemImage: "square.and.arrow.up").lineLimit(1)
                }
                .buttonStyle(.inItSecondary)
                .fixedSize()
                .layoutPriority(1)
            }
        }
    }
}

/// One member, opened by tapping their Milo: who they are, what they share here, and a way to
/// cheer them on. Your own opens as your contribution to the circle.
struct CircleOverviewMemberSheet: View {
    let member: CircleDetailViewModel.MemberProgress
    let viewModel: CircleDetailViewModel
    @State private var confirmBlock = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    private static let cheerWidth = Spacing.xxxl * 2

    private var isMe: Bool {
        member.id == viewModel.me
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    if !member.profile.cosmetics.isEmpty {
                        MemberProfileHeader(profile: member.profile)
                    }
                    MemberMilo(profile: member.profile, size: Size.miloStage, state: .waving, framed: false)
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
                        Button(role: .destructive) { confirmBlock = true } label: {
                            Label("Block \(member.profile.displayName)", systemImage: "hand.raised")
                        }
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
                                MiloAvatarView(state: MiloAnimationState(cue: reaction.cue.rawValue), size: Size.miloRow, animated: false)
                                    .frame(width: Size.miloRow + Spacing.lg, height: Size.miloRow + Spacing.md)
                                Text(reaction.label).font(Typography.label).foregroundStyle(colors.textSecondary).lineLimit(1)
                            }
                            .padding(Spacing.sm)
                            .frame(minWidth: Self.cheerWidth)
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

/// Another member's banner and framed picture, as the server returned them for this viewer. Only drawn when they
/// wear something; otherwise the sheet is exactly what it was.
struct MemberProfileHeader: View {
    let profile: UserProfile

    var body: some View {
        ZStack(alignment: .bottom) {
            if ProfileBannerStyle(rewardID: profile.equippedBannerID) != nil {
                ProfileBannerView(rewardID: profile.equippedBannerID, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .padding(.bottom, Spacing.xl)
            }
            FramedAvatar(initials: profile.initials, url: profile.avatarURL, size: 80, frameID: profile.equippedFrameID)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(profile.displayName)'s profile picture")
        .accessibilityIdentifier("member.header")
    }
}
