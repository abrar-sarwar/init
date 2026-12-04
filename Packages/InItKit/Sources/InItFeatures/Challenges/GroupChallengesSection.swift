import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Sends the viewer's own progress to the group challenges they belong to. One contribution per
/// progress entry, so running it again (every Today load) changes nothing; Apple Health readings
/// never leave the device.
public struct GroupChallengeSync: Sendable {
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public func sync() async {
        guard let repository = dependencies.groupChallenges else { return }
        let me = dependencies.currentUserID
        let now = dependencies.dateProvider.now()
        guard let joined = try? await repository.challenges(viewer: me).filter({ $0.status == .member && $0.challenge.hasStarted(now) }),
              !joined.isEmpty else { return }
        let goals = await (try? dependencies.goals.goals(ownedBy: me)) ?? []
        var entries: [GoalID: [ProgressEntry]] = [:]
        for goal in goals {
            entries[goal.id] = await (try? dependencies.goals.entries(for: goal.id)) ?? []
        }
        for group in joined {
            let contributions = GroupChallengeRules.contributions(to: group.challenge, goals: goals, entries: entries, now: now)
            guard !contributions.isEmpty else { continue }
            try? await repository.contribute(contributions, to: group.id, viewer: me)
        }
    }
}

@MainActor
@Observable
final class GroupChallengesModel {
    private(set) var invitations: [GroupChallenge] = []
    private(set) var active: [GroupChallenge] = []
    private(set) var message: String?
    private let dependencies: AppDependencies

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    func load() async {
        guard let repository = dependencies.groupChallenges else { return }
        let now = dependencies.dateProvider.now()
        let viewer = dependencies.currentUserID
        let loaded = await (try? repository.challenges(viewer: viewer)) ?? []
        // A group commitment is stored as a group challenge too; it shows once, on its own card (group commitments).
        let commitmentIDs = await Set(
            ((try? dependencies.groupCommitments.overviews(viewer: viewer, circleID: nil)) ?? []).map(\.id.rawValue)
        )
        let all = Self.excludingCommitments(loaded, commitmentIDs: commitmentIDs)
        invitations = all.filter { $0.status == .pending && !$0.challenge.hasEnded(now) }
        active = all.filter { $0.status == .member }
    }

    /// Drops anything that is a group commitment, so an invitation never shows in two places.
    static func excludingCommitments(_ all: [GroupChallenge], commitmentIDs: Set<UUID>) -> [GroupChallenge] {
        all.filter { !commitmentIDs.contains($0.id.rawValue) }
    }

    func respond(_ group: GroupChallenge, accept: Bool) async {
        guard let repository = dependencies.groupChallenges else { return }
        do {
            try await repository.respond(to: group.id, accept: accept, viewer: dependencies.currentUserID)
            message = nil
            if accept {
                await GroupChallengeSync(dependencies: dependencies).sync()
            }
        } catch {
            message = "That invitation couldn't be answered. It may have been withdrawn."
        }
        await load()
    }
}

/// Today's challenges with friends: invitations waiting for an answer, and challenges in progress.
/// Hidden entirely when there are none, so it never takes up space for nothing.
struct GroupChallengesSection: View {
    let dependencies: AppDependencies
    let reloadToken: Int
    /// Only what waits on an answer: the person hid challenges on Today, but an invitation still needs a reply.
    var invitationsOnly = false
    @State private var model: GroupChallengesModel
    @Environment(\.colors) private var colors

    init(dependencies: AppDependencies, reloadToken: Int, invitationsOnly: Bool = false) {
        self.dependencies = dependencies
        self.reloadToken = reloadToken
        self.invitationsOnly = invitationsOnly
        _model = State(initialValue: GroupChallengesModel(dependencies: dependencies))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            let active = invitationsOnly ? [] : model.active
            if !model.invitations.isEmpty || !active.isEmpty {
                SectionHeader("With friends")
            }
            ForEach(model.invitations) { group in
                invitation(group)
            }
            ForEach(active) { group in
                NavigationLink {
                    GroupChallengeDetailView(group: group, dependencies: dependencies)
                } label: {
                    HStack(spacing: Spacing.md) {
                        Text(group.challenge.emoji).font(Typography.title3).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(group.challenge.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text(ChallengeFormatter.timeLine(
                                group.challenge,
                                now: dependencies.dateProvider.now(),
                                calendar: dependencies.engine.calendar
                            ))
                            .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(Typography.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.groupChallenge.\(group.challenge.title)")
            }
            if let message = model.message {
                NoticeBanner(message, kind: .info)
            }
        }
        .task(id: reloadToken) { await model.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.groupChallenges")
    }

    private func invitation(_ group: GroupChallenge) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Challenge invitation").eyebrowStyle().foregroundStyle(colors.textTertiary)
            Text(group.challenge.title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            if !group.challenge.detail.isEmpty {
                Text(group.challenge.detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Text(
                "\(ChallengeFormatter.goalLine(group.challenge)) · \(ChallengeFormatter.timeLine(group.challenge, now: dependencies.dateProvider.now(), calendar: dependencies.engine.calendar))"
            )
            .font(Typography.caption).foregroundStyle(colors.textSecondary)
            Text("If you join, progress on your matching goals counts here. Goal names are never shared.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
            HStack(spacing: Spacing.sm) {
                Button("Join") { Task { await model.respond(group, accept: true) } }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("groupChallenge.accept")
                Button("No thanks") { Task { await model.respond(group, accept: false) } }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("groupChallenge.decline")
            }
        }
        .padding(Spacing.md)
        .background(colors.surfaceTinted, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groupChallenge.invitation")
    }
}

/// One challenge with friends: the objective, who's in, how far the group has come, and your part.
struct GroupChallengeDetailView: View {
    let group: GroupChallenge
    let dependencies: AppDependencies
    @State private var standings: [GroupChallengeStanding] = []
    @State private var invitations: [GroupChallengeInvitation] = []
    @State private var confirmLeave = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    private var challenge: Challenge {
        group.challenge
    }

    private var me: UserID {
        dependencies.currentUserID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(challenge.title).font(Typography.title2).foregroundStyle(colors.textPrimary)
                    if !challenge.detail.isEmpty {
                        Text(challenge.detail).font(Typography.body).foregroundStyle(colors.textSecondary)
                    }
                    Text(
                        "\(ChallengeFormatter.goalLine(challenge)) · \(ChallengeFormatter.timeLine(challenge, now: dependencies.dateProvider.now(), calendar: dependencies.engine.calendar))"
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                if let fraction = GroupChallengeRules.collectiveFraction(challenge, standings: standings) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        ProgressBar(progress: fraction)
                        Text(
                            "Together: \(ChallengeFormatter.amount(standings.reduce(0) { $0 + $1.total }, measure: challenge.measure)) of \(ChallengeFormatter.amount(challenge.target, measure: challenge.measure))"
                        )
                        .font(Typography.footnote).foregroundStyle(colors.textPrimary)
                        .accessibilityIdentifier("groupChallenge.collective")
                        let reached = GroupChallengeRules.milestonesReached(challenge, standings: standings)
                        if !reached.isEmpty {
                            Label(
                                "Milestones reached: \(reached.map { "\(Int($0 * 100))%" }.joined(separator: ", "))",
                                systemImage: "flag.fill"
                            )
                            .font(Typography.caption).foregroundStyle(colors.success)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Who's in", subtitle: "\(standings.count) taking part")
                    ForEach(standings) { standing in
                        HStack(spacing: Spacing.md) {
                            MiloAvatarView(state: .happy, size: Size.miloRow, animated: false, seed: standing.userID.description.hashValue)
                                .accessibilityHidden(true)
                            Text(standing.userID == me ? "You" : standing.displayName).font(Typography.bodyEmphasis)
                                .foregroundStyle(colors.textPrimary)
                            Spacer(minLength: 0)
                            // Parallel challenges are about each person's own commitment, so amounts aren't compared.
                            if challenge.kind != .parallel {
                                Text(ChallengeFormatter.amount(standing.total, measure: challenge.measure))
                                    .font(Typography.numeralSmall).foregroundStyle(colors.textSecondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("groupChallenge.member")
                    }
                }
                if challenge.creatorID == me, !invitations.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        SectionHeader("Invitations")
                        ForEach(invitations) { invitation in
                            HStack {
                                Text(name(of: invitation.inviteeID)).font(Typography.body)
                                Spacer(minLength: 0)
                                Chip(invitation.status.rawValue.capitalized, tone: invitation.status == .accepted ? .success : .neutral)
                                if invitation.status == .pending {
                                    Button("Withdraw") { Task { await withdraw(invitation.inviteeID) } }
                                        .buttonStyle(.inItTertiary)
                                }
                            }
                        }
                    }
                }
                Text("Your progress counts from your own goals that match this challenge. Missing a day takes nothing from anyone.")
                    .font(Typography.caption).foregroundStyle(colors.textTertiary)
                Button("Leave challenge", role: .destructive) { confirmLeave = true }
                    .buttonStyle(.inIt(.destructive, fullWidth: true))
                    .accessibilityIdentifier("groupChallenge.leave")
            }
            .padding(Spacing.screenMargin)
        }
        .background(colors.background)
        .navigationTitle(challenge.title)
        .inlineTitle()
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Leave this challenge?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task {
                    try? await dependencies.groupChallenges?.leave(challenge.id, viewer: me)
                    dismiss()
                }
            }
        }
        .accessibilityIdentifier("screen.groupChallenge")
    }

    private func name(of user: UserID) -> String {
        standings.first { $0.userID == user }?.displayName ?? "Invited friend"
    }

    private func load() async {
        guard let repository = dependencies.groupChallenges else { return }
        await GroupChallengeSync(dependencies: dependencies).sync()
        let hidden = await dependencies.blocks.hidden(from: me)
        standings = await ((try? repository.standings(for: challenge.id, viewer: me)) ?? []).filter { !hidden.contains($0.userID) }
        if challenge.creatorID == me {
            invitations = await (try? repository.invitations(for: challenge.id, viewer: me)) ?? []
        }
    }

    private func withdraw(_ invitee: UserID) async {
        try? await dependencies.groupChallenges?.withdraw(invitation: invitee, from: challenge.id, viewer: me)
        await load()
    }
}
