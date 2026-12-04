import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
public final class ChallengeDetailViewModel {
    public private(set) var state: LoadState<ChallengeService.Detail> = .idle
    public private(set) var errorMessage: String?
    public private(set) var isWorking = false
    public var selectedGoalIDs: Set<GoalID> = []
    public let challengeID: ChallengeID
    private let dependencies: AppDependencies
    private let service: ChallengeService

    public init(challengeID: ChallengeID, dependencies: AppDependencies) {
        self.challengeID = challengeID
        self.dependencies = dependencies
        service = ChallengeService(dependencies: dependencies)
    }

    public var detail: ChallengeService.Detail? {
        state.value
    }

    public var now: Date {
        dependencies.dateProvider.now()
    }

    public var calendar: Calendar {
        dependencies.engine.calendar
    }

    public func load() async {
        if case .idle = state {
            state = .loading
        }
        do {
            let detail = try await service.detail(challengeID)
            if state.value == nil {
                selectedGoalIDs = Set(detail.eligibleGoals.map(\.id))
            }
            hidden = await dependencies.blocks.hidden(from: dependencies.currentUserID)
            state = .loaded(detail)
        } catch {
            state = .failed(message: "This challenge isn't available any more.")
        }
    }

    public func join() async -> Bool {
        guard let detail, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await service.join(detail.challenge, bringing: detail.eligibleGoals.filter { selectedGoalIDs.contains($0.id) })
            errorMessage = nil
            await load()
            return true
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't join. Please try again."
            return false
        }
    }

    public func leave() async {
        guard let detail else { return }
        await service.leave(detail.challenge)
        await load()
    }

    public func delete() async -> Bool {
        do {
            try await dependencies.challenges.delete(challengeID, by: dependencies.currentUserID)
            return true
        } catch {
            errorMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't delete the challenge."
            return false
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func name(_ userID: UserID) -> String {
        if userID == dependencies.currentUserID {
            return "You"
        }
        // Someone blocked in either direction keeps their place and their numbers, without a name.
        if hidden.contains(userID) {
            return "Member"
        }
        return detail?.profiles[userID]?.displayName ?? "Member"
    }

    public func isCurrentUser(_ userID: UserID) -> Bool {
        userID == dependencies.currentUserID
    }

    /// People blocked in either direction. Their Milos are left out of the challenge's pod.
    public private(set) var hidden: Set<UserID> = []

    /// The look to draw for someone on the board: their own, unless they are blocked in either
    /// direction, in which case the default Milo stands in.
    public func boardProfile(_ userID: UserID) -> UserProfile? {
        hidden.contains(userID) && userID != dependencies.currentUserID ? nil : detail?.profiles[userID]
    }

    /// Who is taking part, by name, with the viewer first. Capped so a big challenge stays a line.
    public func participantNames(_ detail: ChallengeService.Detail, limit: Int = 8) -> String {
        guard detail.canSeePeople else { return "" }
        let others = detail.participants.map(\.userID)
            .filter { $0 != dependencies.currentUserID && !hidden.contains($0) }
            .map(name)
            .sorted()
        let all = (detail.isParticipant ? ["You"] : []) + others
        guard !all.isEmpty else { return "" }
        let shown = all.prefix(limit).joined(separator: ", ")
        return all.count > limit ? "\(shown) and \(all.count - limit) more" : shown
    }

    /// The people taking part, as a pod. Uses the same seating and privacy rules as a circle's pod:
    /// only someone inside (taking part, or a member of the circle) sees who is in it.
    public func roster(_ detail: ChallengeService.Detail) -> PodRoster {
        guard detail.canSeePeople else {
            return .closed(memberCount: detail.participants.count)
        }
        let candidates = detail.participants.compactMap { participant in
            detail.profiles[participant.userID].map { profile in
                PodCandidate(
                    userID: participant.userID,
                    displayName: profile.displayName,
                    appearance: profile.miloAppearance,
                    hidesMilo: !profile.sharesMilo
                )
            }
        }
        let room = PodLayout.visibleCount(memberCount: candidates.count, availableWidth: 320).visible
        return PodRoster.make(
            candidates: candidates,
            viewer: dependencies.currentUserID,
            blocked: hidden,
            memberCount: detail.participants.count,
            limit: max(room, 1),
            catalog: dependencies.cosmetics
        )
    }

    /// Plain text for the system share sheet. Never includes who is taking part or anyone's numbers.
    public var shareText: String {
        guard let challenge = detail?.challenge else { return "" }
        return "\(challenge.title) on InIt. \(ChallengeFormatter.goalLine(challenge)). We're in it together."
    }
}

@MainActor
public struct ChallengeDetailView: View {
    @State private var viewModel: ChallengeDetailViewModel
    private let dependencies: AppDependencies
    private let onChanged: () -> Void
    @State private var showJoin = false
    @State private var showEditor = false
    @State private var confirmDelete = false
    @State private var confirmLeave = false
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(challengeID: ChallengeID, dependencies: AppDependencies, onChanged: @escaping () -> Void = {}) {
        _viewModel = State(initialValue: ChallengeDetailViewModel(challengeID: challengeID, dependencies: dependencies))
        self.dependencies = dependencies
        self.onChanged = onChanged
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                LoadStateView(viewModel.state, retry: viewModel.load) { detail in
                    banner(detail)
                    if !detail.challenge.detail.isEmpty {
                        Text(detail.challenge.detail).font(Typography.body).foregroundStyle(colors.textPrimary)
                    }
                    progressCard(detail)
                    if detail.isParticipant {
                        ownCard(detail)
                    }
                    actions(detail)
                    milestones(detail)
                    board(detail)
                    participants(detail)
                    activity(detail)
                    rules(detail)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.xxl)
        }
        .background(colors.background)
        .navigationTitle(viewModel.detail?.challenge.title ?? "Challenge")
        .inlineTitle()
        .toolbar {
            if let detail = viewModel.detail {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ShareLink(item: viewModel.shareText) { Label("Share challenge", systemImage: "square.and.arrow.up") }
                        if detail.canManage {
                            Button { showEditor = true } label: { Label("Edit challenge", systemImage: "pencil") }
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete challenge", systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityIdentifier("challenge.menu")
                }
            }
        }
        .sheet(isPresented: $showJoin) { joinSheet }
        .sheet(isPresented: $showEditor) {
            if let detail = viewModel.detail {
                ChallengeEditorView(viewModel: ChallengeEditorViewModel(
                    dependencies: dependencies,
                    circle: detail.circle,
                    challenge: detail.challenge
                )) { _ in
                    Task { await viewModel.load()
                        onChanged()
                    }
                }
            }
        }
        .confirmationDialog("Delete this challenge?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task {
                if await viewModel.delete() {
                    onChanged()
                    dismiss()
                }
            } }
        } message: { Text("Everyone's own goals and progress are kept. Only the challenge goes away.") }
        .confirmationDialog("Leave this challenge?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { Task { await viewModel.leave()
                onChanged()
            } }
        } message: { Text("Your goals and progress stay exactly as they are.") }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { viewModel.errorMessage != nil && !showJoin }, set: {
                if !$0 {
                    viewModel.clearError()
                }
            })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(viewModel.errorMessage ?? "") }
        .task { await viewModel.load() }
        .reloadingWhenPeopleChange { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.challenge")
    }

    // MARK: Sections

    private func banner(_ detail: ChallengeService.Detail) -> some View {
        let challenge = detail.challenge
        return VStack(alignment: .leading, spacing: Spacing.md) {
            ZStack(alignment: .bottomLeading) {
                if let url = challenge.coverURL {
                    // The photo fills a frame the width of the page. Framed directly, a wide photo reported
                    // its own width and pushed the whole screen sideways.
                    Color.clear.frame(height: 150).overlay { RemoteImage(url: url) }.clipped()
                } else {
                    Banner(seed: challenge.title.hashValue, height: 150)
                }
                InItSymbol(systemName: challenge.symbolName, scale: .title)
                    .padding(Spacing.md).background(colors.surface, in: Circle()).padding(Spacing.md)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            Text(challenge.title).font(Typography.title2).foregroundStyle(colors.textPrimary)
            FlowLayout(spacing: Spacing.xs) {
                Chip(challenge.kind.title, systemImage: challenge.kind.symbolName, tone: .accent)
                Chip(ChallengeFormatter.timeLine(challenge, now: viewModel.now, calendar: viewModel.calendar), systemImage: "calendar")
                if let circle = detail.circle {
                    HStack(spacing: Spacing.xs) {
                        CircleAvatar(circle, size: .tiny, showsRing: false)
                        Text(circle.name).font(Typography.caption.weight(.semibold)).foregroundStyle(colors.textPrimary)
                    }
                    .padding(.leading, Spacing.xs).padding(.trailing, Spacing.sm).padding(.vertical, Spacing.xxs)
                    .background(colors.surfaceTinted, in: Capsule())
                    .accessibilityElement(children: .combine)
                }
                if challenge.campaignID != nil {
                    Chip("Sponsored", systemImage: "megaphone", tone: .info)
                }
            }
            Text(
                "\(challenge.startDate.formatted(date: .abbreviated, time: .omitted)) to \(challenge.endDate.formatted(date: .abbreviated, time: .omitted))"
            )
            .font(Typography.caption).foregroundStyle(colors.textTertiary)
        }
    }

    private func progressCard(_ detail: ChallengeService.Detail) -> some View {
        let challenge = detail.challenge
        let progress = detail.progress
        return Card(tinted: true) {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: progress.fraction, size: 84, lineWidth: 10)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if challenge.measure.isCommitment {
                        Text(progress.participantCount == 0 ? "Nobody yet" : "\(Int((progress.total * 100).rounded()))% group average")
                            .font(Typography.title2).foregroundStyle(colors.textPrimary)
                        Text("How fully everyone is keeping their own commitments.").font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                    } else {
                        Text(ChallengeFormatter.amount(progress.total, measure: challenge.measure)).font(Typography.title2)
                            .foregroundStyle(colors.textPrimary)
                        Text(challenge.kind == .collective
                            ? "of \(ChallengeFormatter.amount(challenge.target, measure: challenge.measure)) together"
                            : "logged by everyone so far").font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    if progress.isComplete, challenge.kind == .collective {
                        Chip("Target reached", systemImage: "checkmark", tone: .success)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("challenge.progress")
    }

    private func ownCard(_ detail: ChallengeService.Detail) -> some View {
        let standing = detail.ownStanding
        return Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                MiloAvatarView(state: (standing?.contribution ?? 0) > 0 ? .encouraging : .waving, size: 44)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Your part").font(Typography.label).foregroundStyle(colors.textTertiary)
                    // A commitment score needs a finished (or met) period first. Until then there is no
                    // number, and showing 0% would read as a miss.
                    let unscored = detail.challenge.measure.isCommitment && (standing?.contribution ?? 0) == 0
                    Text(unscored ? "Not scored yet" : ChallengeFormatter.amount(
                        standing?.contribution ?? 0,
                        measure: detail.challenge.measure
                    ))
                    .font(Typography.headline).foregroundStyle(colors.textPrimary)
                    if (standing?.contribution ?? 0) == 0 {
                        Text(unscored ? "Your score starts with your first check-in or first full day." :
                            "Check in on a goal you brought and it shows up here.")
                            .font(Typography.caption)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if let rank = standing?.rank {
                    VStack(spacing: 0) {
                        Text("#\(rank)").font(Typography.numeral).foregroundStyle(colors.accentStrong)
                        if let change = detail.rankChanges[dependencies.currentUserID], change != 0 {
                            Label("\(abs(change))", systemImage: change > 0 ? "arrow.up" : "arrow.down").font(Typography.label)
                                .foregroundStyle(change > 0 ? colors.success : colors.textTertiary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Your rank is \(rank)")
                }
            }
        }
        .accessibilityIdentifier("challenge.own")
    }

    @ViewBuilder
    private func actions(_ detail: ChallengeService.Detail) -> some View {
        let challenge = detail.challenge
        HStack(spacing: Spacing.sm) {
            if detail.isParticipant {
                Button("Leave challenge") { confirmLeave = true }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("challenge.leave")
            } else if challenge.hasEnded(viewModel.now) {
                Chip("This challenge has ended", systemImage: "flag.checkered")
            } else {
                Button { showJoin = true } label: { Label("Join challenge", systemImage: "plus.circle.fill") }
                    .buttonStyle(.inIt(.primary, fullWidth: true))
                    .accessibilityIdentifier("challenge.join")
            }
            ShareLink(item: viewModel.shareText) { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.inItTertiary)
                .accessibilityLabel("Share challenge")
                .accessibilityIdentifier("challenge.share")
        }
    }

    private func milestones(_ detail: ChallengeService.Detail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Milestones")
            HStack(spacing: Spacing.sm) {
                ForEach(detail.progress.milestones) { milestone in
                    VStack(spacing: Spacing.xs) {
                        Image(systemName: milestone.isReached ? "checkmark.seal.fill" : "seal")
                            .font(.title2)
                            .foregroundStyle(milestone.isReached ? colors.success : colors.textTertiary)
                        Text("\(Int(milestone.fraction * 100))%").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Int(milestone.fraction * 100)) percent, \(milestone.isReached ? "reached" : "not yet")")
                }
            }
            .padding(.vertical, Spacing.sm)
        }
    }

    private func board(_ detail: ChallengeService.Detail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !detail.canSeePeople {
                // Looking in from outside: totals and a count, never who or how each person is doing.
                NoticeBanner("Join to see who's taking part and how everyone is doing.", kind: .info)
                    .accessibilityIdentifier("challenge.peopleHidden")
            } else if detail.progress.isRanked {
                SectionHeader(
                    "Leaderboard",
                    subtitle: detail.challenge.measure.isCommitment ? "Each person against their own commitment" : "Capped, so nobody wins by overdoing it"
                )
                // Once a challenge has ended, the sealed result is what's shown.
                let ranked: [ChallengeStanding] = detail.finalRows.map { rows in
                    rows.map { ChallengeStanding(userID: $0.userID, contribution: $0.score, score: $0.score, rank: $0.rank) }
                } ?? detail.progress.standings.filter { $0.rank != nil }
                if detail.finalRows != nil {
                    Chip("Final result", systemImage: "flag.checkered")
                }
                if ranked.isEmpty {
                    Text("Nobody has logged anything yet. First one in sets the pace.").font(Typography.footnote)
                        .foregroundStyle(colors.textSecondary)
                }
                ForEach(ranked) { standing in
                    Card(padding: Spacing.md, tinted: viewModel.isCurrentUser(standing.userID)) {
                        HStack(spacing: Spacing.md) {
                            Text("\(standing.rank ?? 0)").font(Typography.numeralSmall).foregroundStyle(colors.textSecondary)
                                .frame(width: 28)
                            // Each person's own Milo; the leader's looks proud. Nobody's ever looks down.
                            MemberMilo(
                                profile: viewModel.boardProfile(standing.userID),
                                size: Size.miloRow,
                                state: standing.rank == 1 ? .proud : .happy
                            )
                            Text(viewModel.name(standing.userID)).font(Typography.body).lineLimit(1)
                            Spacer(minLength: 0)
                            if let change = detail.rankChanges[standing.userID], change != 0 {
                                Image(systemName: change > 0 ? "arrow.up" : "arrow.down").font(Typography.label)
                                    .foregroundStyle(change > 0 ? colors.success : colors.textTertiary)
                                    .accessibilityLabel(change > 0 ? "Moved up \(change)" : "Moved down \(-change)")
                            }
                            Text(ChallengeFormatter.amount(standing.score, measure: detail.challenge.measure)).font(Typography.bodyEmphasis)
                                .foregroundStyle(colors.accentStrong)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .accessibilityIdentifier("challenge.leaderboard")
            } else if detail.challenge.touchesSensitiveGoals || !ChallengePolicy.allowsRanking(
                categories: detail.challenge.categories,
                circle: detail.circle
            ) {
                NoticeBanner("No leaderboard here. This kind of goal is about support, not comparison.", kind: .info)
                    .accessibilityIdentifier("challenge.noRanking")
            } else if detail.challenge.kind == .parallel {
                NoticeBanner("Side by side, not head to head: everyone is on their own goal, so there's no ranking.", kind: .info)
            }
        }
    }

    private func participants(_ detail: ChallengeService.Detail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader(
                "Taking part",
                subtitle: "\(detail.participants.count) \(detail.participants.count == 1 ? "person" : "people")" +
                    (detail.challenge.memberLimit.map { " · up to \($0)" } ?? "")
            )
            // Everyone taking part, in one pod. When a shared target is reached, the whole pod cheers.
            let roster = viewModel.roster(detail)
            let reached = detail.challenge.kind == .collective && detail.progress.isComplete
            if roster.memberCount > 0 {
                PodView(
                    members: roster.members { _ in reached ? .celebrating : .happy },
                    overflow: roster.overflow,
                    mood: reached ? .celebrating : .calm,
                    isClosed: roster.access == .closed,
                    animated: reached,
                    width: Size.podCompact,
                    showsViewerTag: true
                )
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.xxl)
                .accessibilityIdentifier("challenge.pod")
            }
            let names = viewModel.participantNames(detail)
            if !names.isEmpty {
                Text(names).font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func activity(_ detail: ChallengeService.Detail) -> some View {
        if detail.canSeePeople, !detail.progress.activity.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Activity")
                ForEach(detail.progress.activity.prefix(8)) { item in
                    HStack(alignment: .top, spacing: Spacing.md) {
                        Image(systemName: symbol(item.kind)).foregroundStyle(colors.accentStrong).frame(width: 24)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(line(item.kind, detail: detail)).font(Typography.subheadline).foregroundStyle(colors.textPrimary)
                            Text(item.date.formatted(.relative(presentation: .named))).font(Typography.caption)
                                .foregroundStyle(colors.textTertiary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func symbol(_ kind: ChallengeActivity.Kind) -> String {
        switch kind {
        case .joined: "person.badge.plus"
        case .contributed: "plus.circle"
        case .milestone: "flag.fill"
        }
    }

    private func line(_ kind: ChallengeActivity.Kind, detail: ChallengeService.Detail) -> String {
        switch kind {
        case let .joined(userID): "\(viewModel.name(userID)) joined"
        case let .contributed(userID, amount): "\(viewModel.name(userID)) added \(ChallengeFormatter.amount(amount, measure: detail.challenge.measure))"
        case let .milestone(fraction): "Together you passed \(Int(fraction * 100))%"
        }
    }

    private func rules(_ detail: ChallengeService.Detail) -> some View {
        let challenge = detail.challenge
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("How it works")
            Card(padding: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Label(ChallengeFormatter.goalLine(challenge), systemImage: "target")
                    Label(
                        challenge.categories
                            .isEmpty ? "Any goal can count" : "Counts: \(challenge.categories.map(\.displayName).joined(separator: ", "))",
                        systemImage: "square.grid.2x2"
                    )
                    Label(challenge.evidenceRule.title, systemImage: "checkmark.shield")
                    if challenge.measure.isCommitment {
                        Label(
                            "\(challenge.restDaysPerWeek) rest \(challenge.restDaysPerWeek == 1 ? "day" : "days") a week never count against you",
                            systemImage: "bed.double"
                        )
                    }
                    if let note = challenge.participationNote, !note.isEmpty {
                        Label(note, systemImage: "person.crop.circle.badge.checkmark")
                    }
                    if let reward = challenge.rewardDescription, !reward.isEmpty {
                        Label(reward, systemImage: "gift")
                    }
                }
                .font(Typography.footnote)
                .foregroundStyle(colors.textSecondary)
            }
        }
    }

    // MARK: Join

    private var joinSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let detail = viewModel.detail {
                        Text(
                            "Pick the goals you want to count. They're locked in as they are today, so the challenge stays fair if a goal changes later."
                        )
                        .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                        if detail.eligibleGoals.isEmpty {
                            EmptyState(
                                systemImage: "target",
                                title: "No goal fits yet",
                                message: noFitMessage(detail.challenge)
                            )
                        }
                        ForEach(detail.eligibleGoals) { goal in
                            let selected = viewModel.selectedGoalIDs.contains(goal.id)
                            Button {
                                if selected {
                                    viewModel.selectedGoalIDs.remove(goal.id)
                                } else {
                                    viewModel.selectedGoalIDs.insert(goal.id)
                                }
                            } label: {
                                Card(padding: Spacing.md) {
                                    HStack(spacing: Spacing.md) {
                                        Image(systemName: goal.category.symbolName).foregroundStyle(colors.accentStrong).frame(width: 24)
                                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                                            Text(goal.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                                            Text(ProgressFormatter.target(goal)).font(Typography.caption)
                                                .foregroundStyle(colors.textSecondary)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected ? colors.accentStrong : colors.textTertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("challenge.join.goal")
                        }
                        Text("Others see your total or percentage here, never your goal's name or details.")
                            .font(Typography.caption).foregroundStyle(colors.textTertiary)
                        if let message = viewModel.errorMessage {
                            NoticeBanner(message, kind: .error)
                        }
                        Button("Join with \(viewModel.selectedGoalIDs.count) \(viewModel.selectedGoalIDs.count == 1 ? "goal" : "goals")") {
                            Task {
                                if await viewModel.join() {
                                    showJoin = false
                                    onChanged()
                                }
                            }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(viewModel.selectedGoalIDs.isEmpty || viewModel.isWorking)
                        .accessibilityIdentifier("challenge.join.confirm")
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Join challenge")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showJoin = false
                viewModel.clearError()
            } } }
        }
    }

    private func noFitMessage(_ challenge: Challenge) -> String {
        let categories = challenge.categories.isEmpty ? "any" : challenge.categories.map { $0.displayName.lowercased() }
            .joined(separator: ", ")
        switch challenge.measure {
        case .duration: return "This one counts time. Create a goal measured in minutes (\(categories)) and come back."
        case let .count(unit): return "This one counts \(unit). Create a goal measured in \(unit) and come back."
        case .sessions, .commitment: return "Create a goal (\(categories)) and come back to bring it along."
        }
    }
}

/// A compact card for lists of challenges.
public struct ChallengeCard: View {
    private let summary: ChallengeService.Summary
    private let now: Date
    @Environment(\.colors) private var colors

    public init(_ summary: ChallengeService.Summary, now: Date) {
        self.summary = summary
        self.now = now
    }

    public var body: some View {
        let challenge = summary.challenge
        Card(padding: Spacing.md) {
            HStack(spacing: Spacing.md) {
                ZStack {
                    ProgressRing(progress: summary.fraction, size: 52, lineWidth: 6)
                    InItSymbol(systemName: challenge.symbolName, scale: .row)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(challenge.title).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(ChallengeFormatter.goalLine(challenge)).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                        .lineLimit(1)
                    FlowLayout(spacing: Spacing.xs) {
                        Chip(ChallengeFormatter.timeLine(challenge, now: now, calendar: .autoupdatingCurrent), systemImage: "calendar")
                        Chip("\(summary.participantCount) in", systemImage: "person.2")
                        if summary.isParticipant {
                            Chip("Joined", systemImage: "checkmark", tone: .success)
                        }
                        if challenge.campaignID != nil {
                            Chip("Sponsored", systemImage: "megaphone", tone: .info)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
