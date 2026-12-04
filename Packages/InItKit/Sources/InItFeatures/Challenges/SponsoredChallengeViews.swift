import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class SponsoredChallengeDetailViewModel {
    public let challenge: SponsoredChallenge
    public private(set) var participation: SponsoredParticipation?
    public private(set) var snapshot: ProgressSnapshot?
    public private(set) var participants = 0
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    private let dependencies: AppDependencies

    public init(challenge: SponsoredChallenge, dependencies: AppDependencies) {
        self.challenge = challenge
        self.dependencies = dependencies
    }

    public var isJoined: Bool {
        participation != nil
    }

    public var isComplete: Bool {
        snapshot?.isComplete ?? false
    }

    public var daysLeft: Int {
        max(
            0,
            Calendar.current.dateComponents([.day], from: dependencies.dateProvider.now(), to: challenge.endsAt).day ?? 0
        )
    }

    public func load() async {
        guard let repo = dependencies.sponsoredChallenges else { return }
        participation = await repo.participation(in: challenge.id, userID: dependencies.currentUserID)
        participants = await repo.participantCount(for: challenge.id)
        if let participation, let goal = try? await dependencies.goals.goal(id: participation.goalID) {
            let entries = await ((try? dependencies.goals.entries(for: goal.id)) ?? []).filter(\.isShareable)
            snapshot = dependencies.engine.snapshot(for: goal, entries: entries, asOf: dependencies.dateProvider.now())
        } else {
            snapshot = nil
        }
    }

    private func run(_ action: (any SponsoredChallengeRepository) async throws -> Void) async {
        guard let repo = dependencies.sponsoredChallenges else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action(repo)
            errorMessage = nil
        } catch let error as SponsoredChallengeError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Something went wrong. Please try again."
        }
        await load()
    }

    public func join() async {
        await run { _ = try await $0.join(
            challengeID: self.challenge.id,
            userID: self.dependencies.currentUserID,
            now: self.dependencies.dateProvider.now()
        ) }
    }

    public func leave() async {
        await run { try await $0.leave(challengeID: self.challenge.id, userID: self.dependencies.currentUserID) }
    }

    public func redeem() async {
        await run { _ = try await $0.redeem(
            challengeID: self.challenge.id,
            userID: self.dependencies.currentUserID,
            now: self.dependencies.dateProvider.now()
        ) }
    }
}

@MainActor
public struct SponsoredChallengeDetailView: View {
    @State private var viewModel: SponsoredChallengeDetailViewModel
    private let onChanged: () -> Void
    @Environment(\.colors) private var colors

    public init(challenge: SponsoredChallenge, dependencies: AppDependencies, onChanged: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: SponsoredChallengeDetailViewModel(challenge: challenge, dependencies: dependencies))
        self.onChanged = onChanged
    }

    public var body: some View {
        let challenge = viewModel.challenge
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    InItSymbol(systemName: challenge.symbolName, scale: .hero)
                    Text(challenge.title).font(Typography.title).foregroundStyle(colors.textPrimary)
                    Text(challenge.summary).font(Typography.body).foregroundStyle(colors.textSecondary)
                    FlowLayout(spacing: Spacing.xs) {
                        if challenge.isSponsored {
                            Chip("Sponsored", systemImage: "megaphone", tone: .info)
                        }
                        Chip(challenge.category.displayName, systemImage: challenge.category.symbolName)
                        Chip("\(viewModel.daysLeft) days left", systemImage: "calendar")
                        Chip("\(viewModel.participants) joined", systemImage: "person.2")
                    }
                }
                if let sponsor = challenge.sponsor {
                    sponsorCard(sponsor)
                }
                if viewModel.isJoined {
                    progressCard
                }
                if let reward = challenge.reward {
                    rewardCard(reward)
                }
                if let message = viewModel.errorMessage {
                    NoticeBanner(message, kind: .error)
                }
                if viewModel.isJoined {
                    Button("Leave challenge") { Task { await viewModel.leave()
                        onChanged()
                    } }
                    .buttonStyle(.inIt(.secondary, fullWidth: true)).accessibilityIdentifier("challenge.leave")
                } else {
                    Button("Join challenge") { Task { await viewModel.join()
                        onChanged()
                    } }
                    .buttonStyle(.inIt(.primary, fullWidth: true)).disabled(viewModel.isWorking)
                    .accessibilityIdentifier("challenge.join")
                    Text("Optional. Joining adds a private goal to your Today. Skipping changes nothing about InIt.")
                        .font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.lg)
        }
        .background(colors.background)
        .navigationTitle("Challenge")
        .inlineTitle()
        .task { await viewModel.load() }
    }

    private func sponsorCard(_ sponsor: Sponsor) -> some View {
        Card(padding: Spacing.md, tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Sponsored by").font(Typography.label).foregroundStyle(colors.textTertiary)
                Text(sponsor.name).font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(sponsor.blurb).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                if sponsor.isFictional {
                    Chip("Fictional sample sponsor", systemImage: "theatermasks", tone: .warning)
                }
                Text("Sponsors see only totals, never who you are or what you logged.").font(Typography.caption)
                    .foregroundStyle(colors.textTertiary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("challenge.sponsor")
    }

    private var progressCard: some View {
        Card {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: viewModel.snapshot?.completionFraction ?? 0, size: 72, lineWidth: 9)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(viewModel.isComplete ? "Challenge complete!" : "Your progress").font(Typography.headline)
                    if let snapshot = viewModel.snapshot {
                        Text(ProgressFormatter.summary(snapshot, metric: viewModel.challenge.metric)).font(Typography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                    }
                    Text("Check in from Today like any other goal.").font(Typography.caption).foregroundStyle(colors.textTertiary)
                }
            }
        }
    }

    private func rewardCard(_ reward: ChallengeReward) -> some View {
        Card(tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label(reward.title, systemImage: "gift.fill").font(Typography.headline).foregroundStyle(colors.textPrimary)
                Text(reward.detail).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                if let code = viewModel.participation?.rewardCode {
                    HStack {
                        Text(code).font(Typography.numeral).foregroundStyle(colors.textPrimary)
                            .accessibilityIdentifier("challenge.rewardCode")
                        Spacer()
                        Chip("Claimed", systemImage: "checkmark", tone: .success)
                    }
                } else if viewModel.isJoined {
                    Button(viewModel.isComplete ? "Claim reward" : "Finish to unlock") { Task { await viewModel.redeem() } }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(!viewModel.isComplete || viewModel.isWorking)
                        .accessibilityIdentifier("challenge.redeem")
                }
            }
        }
    }
}

/// Compact card used in Explore's challenge rail.
public struct SponsoredChallengeCard: View {
    private let challenge: SponsoredChallenge
    @Environment(\.colors) private var colors

    public init(_ challenge: SponsoredChallenge) {
        self.challenge = challenge
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                IconBadge(systemImage: challenge.symbolName)
                Spacer()
                if challenge.isSponsored {
                    Chip("Sponsored", tone: .info)
                }
            }
            Text(challenge.title).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(2)
            Text(challenge.sponsor.map { "by \($0.name)" } ?? "Community challenge").font(Typography.caption)
                .foregroundStyle(colors.textSecondary).lineLimit(1)
            if let reward = challenge.reward {
                Label(reward.title, systemImage: "gift").font(Typography.caption).foregroundStyle(colors.accentStrong).lineLimit(1)
            }
        }
        .frame(width: 210, alignment: .leading)
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: 1))
    }
}
