import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// An invitation to a group commitment: what is being asked, who started it, what gets shared, and a clear
/// yes or no. Being ranked is its own switch and is never on unless the person turns it on.
struct CommitmentInvitationCard: View {
    let overview: CommitmentOverview
    let isWorking: Bool
    /// shareAmount, rankMe, countAutomatically
    let onAccept: (Bool, Bool, Bool) -> Void
    let onDecline: () -> Void

    @State private var shareAmount = false
    @State private var rankMe = false
    @State private var automatic = true
    @Environment(\.colors) private var colors

    private var commitment: GroupCommitment {
        overview.commitment
    }

    private var automaticDescription: String? {
        CommitmentKind.matching(commitment)?.automaticDescription
    }

    var body: some View {
        Card(padding: Spacing.md, style: .tinted) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Text(commitment.title).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(2)
                    Spacer(minLength: 0)
                    Chip(commitment.mode.title, systemImage: commitment.mode.challengeKind.symbolName, tone: .accent)
                }
                if let started = CommitmentInvitationCopy.startedBy(overview) {
                    Text(started).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Text(CommitmentInvitationCopy.ask(commitment)).font(Typography.callout).foregroundStyle(colors.textPrimary)
                Text(CommitmentInvitationCopy.sharing(commitment)).font(Typography.caption).foregroundStyle(colors.textSecondary)
                options
                HStack(spacing: Spacing.sm) {
                    Button("Join") { onAccept(shareAmount, rankMe, automatic && automaticDescription != nil) }
                        .buttonStyle(.inIt(.primary))
                        .accessibilityIdentifier("commitment.invitation.accept")
                    Button("Not now", action: onDecline)
                        .buttonStyle(.inIt(.tertiary))
                        .accessibilityIdentifier("commitment.invitation.decline")
                    Spacer(minLength: 0)
                }
                .disabled(isWorking)
            }
        }
        // Contain, so the children keep their own identifiers (a bare container identifier replaces them all).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commitment.invitation.\(overview.id.rawValue.uuidString)")
    }

    @ViewBuilder
    private var options: some View {
        if commitment.mode == .competitive, commitment.competitiveMetric != nil {
            Toggle("Include me in the ranking", isOn: $rankMe).font(Typography.callout)
        } else if commitment.metric.sharing != .personalOnly {
            Toggle("Share my amounts too", isOn: $shareAmount).font(Typography.callout)
        }
        if automaticDescription != nil {
            Toggle("Count it for me", isOn: $automatic).font(Typography.callout)
        }
    }
}

#if os(iOS)
    #Preview("Invitation") {
        let commitment = DevelopmentFixtures.sampleGroupCommitments[0]
        CommitmentInvitationCard(
            overview: CommitmentOverview(
                commitment: commitment,
                viewerState: .invited,
                invitedBy: commitment.creatorID,
                invitedByName: "Maya"
            ),
            isWorking: false, onAccept: { _, _, _ in }, onDecline: {}
        )
        .padding(Spacing.screenMargin)
        .theme(.matcha)
    }

    #Preview("Invitation, competitive") {
        let commitment = DevelopmentFixtures.sampleGroupCommitments[2]
        CommitmentInvitationCard(
            overview: CommitmentOverview(commitment: commitment, viewerState: .invited, invitedByName: "Sam"),
            isWorking: false, onAccept: { _, _, _ in }, onDecline: {}
        )
        .padding(Spacing.screenMargin)
        .theme(.matcha)
    }
#endif
