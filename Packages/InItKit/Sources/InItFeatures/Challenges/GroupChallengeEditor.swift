import InItCore
import InItDesignSystem
import Observation
import SwiftUI

/// Creating a challenge with friends, by hand or from Milo's draft. Nothing is created and nobody
/// is invited until the person taps Create; invited friends then choose whether to join.
@MainActor
@Observable
public final class GroupChallengeEditorViewModel {
    public var title: String
    public var detail: String
    public var kind: ChallengeKind
    public var measure: ChallengeMeasure
    /// Collective target in display units: hours for time, the unit otherwise.
    public var targetText: String
    public var days: Int
    public var category: GoalCategory
    public private(set) var friends: [FriendProfile] = []
    public var invited: Set<UserID> = []
    public private(set) var errorMessage: String?
    public private(set) var isSaving = false
    public private(set) var created: (challenge: Challenge, invited: Int)?
    /// Milo's draft this started from, if any.
    public let proposal: GroupChallengeProposal?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies, proposal: GroupChallengeProposal? = nil) {
        self.dependencies = dependencies
        self.proposal = proposal
        title = proposal?.title ?? ""
        detail = proposal.map { "\($0.reason) \($0.commitment)" } ?? ""
        kind = proposal?.kind ?? .collective
        measure = proposal?.measure ?? .duration
        days = proposal?.days ?? 14
        category = proposal?.category ?? .education
        targetText = proposal.map { Self.displayTarget($0.target, measure: $0.measure) } ?? "20"
    }

    /// Friends exist only with the backend; without it a challenge is just for the person.
    public var canInvite: Bool {
        dependencies.groupChallenges != nil && dependencies.friends != nil
    }

    public var needsTarget: Bool {
        kind == .collective && !measure.isCommitment
    }

    public var unitWord: String {
        switch measure {
        case .duration: "hours"
        case let .count(unit), let .sessions(unit): unit
        case .commitment: ""
        }
    }

    static func displayTarget(_ value: Double, measure: ChallengeMeasure) -> String {
        let shown = measure == .duration ? value / 3600 : value
        return shown.formatted(.number.precision(.fractionLength(0 ... 1)).grouping(.never))
    }

    public func load() async {
        guard let repository = dependencies.friends else { return }
        let hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
        friends = await ((try? repository.connections(viewer: dependencies.currentUserID)) ?? [])
            .filter { $0.status == .friends && !hidden.contains($0.person.id) }
            .map(\.person)
    }

    public func toggle(_ friend: FriendProfile) {
        if invited.contains(friend.id) {
            invited.remove(friend.id)
        } else {
            invited.insert(friend.id)
        }
    }

    /// The challenge exactly as it would be created, or `nil` with a reason.
    public func build() -> Challenge? {
        let now = dependencies.dateProvider.now()
        let calendar = dependencies.engine.calendar
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let end = calendar.date(byAdding: .day, value: max(1, days), to: start) ?? start
        var target = 0.0
        if needsTarget {
            guard let value = Double(targetText.replacingOccurrences(of: ",", with: "")), value > 0 else {
                errorMessage = "Set a target for the group."
                return nil
            }
            target = measure == .duration ? value * 3600 : value
        }
        let challenge = Challenge(
            circleID: nil, creatorID: dependencies.currentUserID, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail, startDate: start, endDate: end, kind: kind, measure: measure, target: target, categories: [category]
        )
        do {
            try ChallengePolicy.validate(challenge, circle: nil)
            errorMessage = nil
            return challenge
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? "That challenge isn't quite right yet."
            return nil
        }
    }

    public func create() async {
        guard !isSaving, let challenge = build() else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            if let group = dependencies.groupChallenges {
                let count = try await group.create(challenge, inviting: Array(invited), viewer: dependencies.currentUserID)
                created = (challenge, count)
            } else {
                try await dependencies.challenges.create(challenge, by: dependencies.currentUserID)
                created = (challenge, 0)
            }
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't create the challenge. Try again."
        }
    }
}

@MainActor
public struct GroupChallengeEditorView: View {
    @State private var viewModel: GroupChallengeEditorViewModel
    private let onCreated: (Challenge) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors

    public init(viewModel: GroupChallengeEditorViewModel, onCreated: @escaping (Challenge) -> Void = { _ in }) {
        _viewModel = State(initialValue: viewModel)
        self.onCreated = onCreated
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    if viewModel.proposal != nil {
                        MiloSays(
                            "Milo's draft. Change anything before you create it.",
                            state: .encouraging,
                            size: Size.miloRow + Spacing.md
                        )
                    }
                    InItTextField("Challenge name", text: $viewModel.title, systemImage: "flag", identifier: "groupChallenge.title")
                    InItTextField(
                        "What's it about? (optional)",
                        text: $viewModel.detail,
                        systemImage: "text.alignleft",
                        identifier: "groupChallenge.detail"
                    )
                    ChallengeKindChips(selection: $viewModel.kind, isDisabled: { kind in
                        kind == .competitive && (viewModel.category.isSensitiveByDefault || SensitiveMetricTag.looksBodyRelated(
                            title: viewModel.title + " " + viewModel.detail,
                            unit: viewModel.unitWord
                        ))
                    })
                    Text(viewModel.kind.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    if viewModel.needsTarget {
                        HStack(spacing: Spacing.sm) {
                            InItTextField(
                                "Group target",
                                text: $viewModel.targetText,
                                systemImage: "target",
                                identifier: "groupChallenge.target"
                            )
                            .numberPad()
                            Text(viewModel.unitWord).font(Typography.body).foregroundStyle(colors.textSecondary)
                        }
                    }
                    Stepper(value: $viewModel.days, in: 2 ... 90) {
                        Text("\(viewModel.days) days, from tomorrow").font(Typography.body)
                    }
                    .accessibilityIdentifier("groupChallenge.days")
                    invites
                    if let message = viewModel.errorMessage {
                        NoticeBanner(message, kind: .error)
                    }
                    Button { Task { await viewModel.create() } } label: {
                        Text(viewModel.invited.isEmpty ? "Create challenge" : "Create and invite \(viewModel.invited.count)")
                    }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .disabled(viewModel.isSaving)
                    .accessibilityIdentifier("groupChallenge.create")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.md)
            }
            .background(colors.background)
            .navigationTitle("New challenge")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await viewModel.load() }
            .onChange(of: viewModel.created?.challenge.id) { _, id in
                guard id != nil, let created = viewModel.created else { return }
                onCreated(created.challenge)
                dismiss()
            }
        }
        .accessibilityIdentifier("screen.groupChallengeEditor")
    }

    @ViewBuilder private var invites: some View {
        if viewModel.canInvite {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                SectionHeader("Invite friends", subtitle: "They choose whether to join.")
                if viewModel.friends.isEmpty {
                    Text("Add friends first, then invite them here.").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                FlowLayout(spacing: Spacing.xs) {
                    ForEach(viewModel.friends) { friend in
                        SelectableChip(friend.displayName, isSelected: viewModel.invited.contains(friend.id)) { viewModel.toggle(friend) }
                            .accessibilityIdentifier("groupChallenge.invite.\(friend.handle)")
                    }
                }
            }
        } else {
            Text("Inviting friends needs an InIt account. You can still take this challenge on yourself.")
                .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }
}

/// The three kinds of challenge with friends. Side by side they are wider than any phone, so they
/// wrap rather than push the form off the screen.
struct ChallengeKindChips: View {
    @Binding var selection: ChallengeKind
    var isDisabled: (ChallengeKind) -> Bool = { _ in false }

    var body: some View {
        FlowLayout(spacing: Spacing.xs) {
            ForEach(ChallengeKind.allCases) { kind in
                SelectableChip(kind.title, isSelected: selection == kind) { selection = kind }
                    .disabled(isDisabled(kind))
                    .accessibilityIdentifier("groupChallenge.kind.\(kind.rawValue)")
            }
        }
    }
}
