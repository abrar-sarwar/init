import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// One group commitment: the group's progress as a ring, who is in it and what they chose to share,
/// the viewer's own controls, and a kind word for someone who hasn't kept today yet.
///
/// Entry point for integration: push `GroupCommitmentDetailView(commitmentID:dependencies:)` from a circle's
/// detail screen, a Today row or `CircleTodaySummaryCard`.
public struct GroupCommitmentDetailView: View {
    @State private var model: GroupCommitmentViewModel
    @State private var sharing: SharingDetail = .completionOnly
    @State private var consent = false
    @State private var confirmEnd = false
    @State private var confirmLeave = false
    @State private var countsAutomatically = true
    @State private var amountText = ""
    @Environment(\.colors) private var colors

    public init(commitmentID: GroupCommitmentID, dependencies: AppDependencies) {
        _model = State(initialValue: GroupCommitmentViewModel(commitmentID: commitmentID, dependencies: dependencies))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                switch model.state {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Spacing.xxl)
                case let .failed(message):
                    EmptyState(systemImage: "person.3", title: "Not available", message: message)
                case let .loaded(detail):
                    content(detail)
                }
                if let notice = model.notice {
                    NoticeBanner(notice, kind: .info)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .background(colors.background)
        .navigationTitle("Commitment")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .task { await model.load() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("groupCommitment.detail")
    }

    @ViewBuilder
    private func content(_ detail: GroupCommitmentDetail) -> some View {
        header(detail)
        hero(detail)
        if detail.isOpenForViewerToday, detail.automaticIsNotReady {
            notReadyCard(detail)
        }
        if detail.canCheckInByHand {
            checkInCard(detail)
        } else if detail.isOpenForViewerToday {
            automaticCard
        }
        if detail.commitment.mode == .competitive {
            rankingSection(detail)
        }
        membersSection(detail)
        yourPart(detail)
        if detail.canEnd, detail.commitment.isOpen(now: detail.now) {
            Button("End for everyone", role: .destructive) { confirmEnd = true }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .confirmationDialog("End this commitment for everyone?", isPresented: $confirmEnd, titleVisibility: .visible) {
                    Button("End it", role: .destructive) { Task { await model.end() } }
                } message: {
                    Text("What people have done so far stays. Nothing new will count.")
                }
        }
    }

    // MARK: Pieces

    private func header(_ detail: GroupCommitmentDetail) -> some View {
        let commitment = detail.commitment
        let zone = detail.viewerParticipation?.timeZoneID ?? TimeZone.current.identifier
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(commitment.title).font(Typography.title2).foregroundStyle(colors.textPrimary)
            // Wraps instead of running off the screen at large text sizes (which pushed the whole page past its margins).
            FlowLayout(spacing: Spacing.sm) {
                Chip(commitment.mode.title, systemImage: commitment.mode.challengeKind.symbolName, tone: .accent)
                Chip(GroupCommitmentFormatter.timeLine(commitment, now: detail.now, timeZoneID: zone), tone: .neutral)
            }
            Text(commitment.mode.detail).font(Typography.callout).foregroundStyle(colors.textSecondary)
        }
    }

    private func hero(_ detail: GroupCommitmentDetail) -> some View {
        let progress = detail.progress
        return Card(style: progress.isComplete ? .selected : .tinted) {
            HStack(spacing: Spacing.lg) {
                ProgressRing(progress: progress.fraction, size: Size.miloCompanion + Spacing.lg)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(GroupCommitmentFormatter.headline(progress, commitment: detail.commitment)).font(Typography.headline)
                    if let today = progress.todayFraction {
                        Text("Today: \(progress.keptToday) of \(progress.expectedToday) kept").font(Typography.callout)
                        ProgressBar(progress: today)
                    }
                    if !progress.milestones.isEmpty {
                        FlowLayout(spacing: Spacing.xs) {
                            ForEach(progress.milestones, id: \.self) { Chip("\($0)%", systemImage: "flag.fill", tone: .success) }
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func rankingSection(_ detail: GroupCommitmentDetail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Friendly ranking", subtitle: "Only people who chose to be ranked appear here.")
            if let ranking = detail.progress.ranking, !ranking.isEmpty {
                ForEach(ranking) { row in
                    HStack {
                        Text("\(row.rank)").font(Typography.numeralSmall).frame(width: Spacing.xl).foregroundStyle(colors.accentStrong)
                        Text(row.userID == model.viewerID ? "You" : (row.displayName ?? "A member")).font(Typography.bodyEmphasis)
                        Spacer()
                        Text(GroupCommitmentFormatter.amount(row.score, unit: detail.commitment.metric.unitLabel))
                            .font(Typography.numeralSmall)
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text("Nobody has opted in yet.").font(Typography.callout).foregroundStyle(colors.textSecondary)
            }
        }
    }

    private func membersSection(_ detail: GroupCommitmentDetail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Who's in", subtitle: detail.commitment.mode == .together ? "Everyone's part adds up." : nil)
            if detail.progress.members.isEmpty {
                Text("No one has joined yet.").font(Typography.callout).foregroundStyle(colors.textSecondary)
            }
            ForEach(detail.progress.members) { row in
                memberRow(row, detail: detail)
            }
        }
    }

    private func memberRow(_ row: CommitmentMemberRow, detail: GroupCommitmentDetail) -> some View {
        let name = row.isViewer ? "You" : (row.displayName ?? "A member")
        return HStack(spacing: Spacing.md) {
            Avatar(initials: String(name.prefix(1)), size: Size.iconBadge)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                    if row.state != .joined {
                        Chip(row.state.rawValue.capitalized, tone: .neutral)
                    }
                }
                if let consistency = row.consistency {
                    ProgressBar(progress: consistency)
                    Text("\(row.daysKept) of \(row.daysExpected) days kept").font(Typography.caption).foregroundStyle(colors.textSecondary)
                } else {
                    Text("Just started").font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                if let amount = row.amount {
                    Text(GroupCommitmentFormatter.amount(amount, unit: detail.commitment.metric.unitLabel))
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if row.keptToday == true {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.success).accessibilityLabel("Kept today")
            } else if detail.canEncourage(row), let id = row.userID {
                encourageMenu(for: id, name: name)
            }
        }
        .padding(Spacing.md)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .contextMenu {
            if detail.canRemove, !row.isViewer, let id = row.userID, row.state != .removed {
                Button("Remove from this commitment", role: .destructive) { Task { await model.remove(id) } }
            }
        }
    }

    private func encourageMenu(for id: UserID, name: String) -> some View {
        Menu {
            ForEach(EncouragementPreset.allCases) { preset in
                Button(preset.text) { Task { await model.encourage(id, preset: preset) } }
            }
        } label: {
            Image(systemName: model.encouraged.contains(id) ? "heart.fill" : "hand.thumbsup")
                .foregroundStyle(colors.accentStrong)
                .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
        }
        .disabled(model.encouraged.contains(id))
        .accessibilityLabel("Encourage \(name)")
    }

    @ViewBuilder
    private func yourPart(_ detail: GroupCommitmentDetail) -> some View {
        let commitment = detail.commitment
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Your part")
            if detail.canJoin {
                Card {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        Text(CommitmentInvitationCopy.ask(commitment)).font(Typography.callout)
                        Text(CommitmentInvitationCopy.sharing(commitment)).font(Typography.caption).foregroundStyle(colors.textSecondary)
                        sharingPicker(commitment)
                        if commitment.competitiveMetric != nil {
                            Toggle("Include me in the ranking", isOn: $consent).font(Typography.body)
                            Text("Ranking shows your amounts to the group.").font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        CountingChoice(
                            description: CommitmentKind.matching(commitment)?.automaticDescription,
                            automatic: $countsAutomatically
                        )
                        Button(detail.viewerState == .left ? "Rejoin" : "Join") {
                            Task {
                                await model.join(
                                    sharing: sharing, competitiveConsent: consent,
                                    automaticSource: countsAutomatically ? CommitmentKind.matching(commitment)?.automaticSource : nil
                                )
                            }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .accessibilityIdentifier("groupCommitment.join")
                        if detail.viewerState == .invited {
                            Button("Not now") { Task { await model.decline() } }
                                .buttonStyle(.inIt(.tertiary, fullWidth: true))
                                .accessibilityIdentifier("groupCommitment.decline")
                        }
                    }
                }
            } else if detail.viewerState == .removed {
                Text(GroupCommitmentError.removed.errorDescription ?? "").font(Typography.callout).foregroundStyle(colors.textSecondary)
            } else if detail.viewerIsIn {
                Card {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        sharingPicker(commitment)
                        if commitment.competitiveMetric != nil {
                            Toggle("Include me in the ranking", isOn: Binding(
                                get: { detail.viewerParticipation?.settings.competitiveConsent ?? false },
                                set: { value in Task { await model.setCompetitiveConsent(value) } }
                            ))
                        }
                        Toggle("Show me without my name", isOn: Binding(
                            get: { detail.viewerParticipation?.hidesName ?? false },
                            set: { value in Task { await model.setHidesName(value) } }
                        ))
                        if commitment.mode == .sideBySide, commitment.metric.sharing != .personalOnly {
                            individualTarget(detail)
                        }
                        viewerActions(detail)
                    }
                }
                .confirmationDialog("Leave this commitment?", isPresented: $confirmLeave, titleVisibility: .visible) {
                    Button("Leave", role: .destructive) { Task { await model.leave() } }
                } message: {
                    Text("What you've done stays in the group's total. You can come back until it ends.")
                }
            }
        }
        .onAppear {
            sharing = detail.viewerParticipation?.settings.sharing ?? .completionOnly
            consent = detail.viewerParticipation?.settings.competitiveConsent ?? false
        }
    }

    /// Said plainly when this commitment is counted from the person's own tracking: there is nothing to tap.
    private var automaticCard: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label(GroupCountingCopy.countedForYou, systemImage: "leaf.fill").font(Typography.headline)
                Text("Your tracking adds to this by itself. Prefer to say when you did it?")
                    .font(Typography.callout).foregroundStyle(colors.textSecondary)
                Button("Count it myself") { Task { await model.countByHand() } }
                    .buttonStyle(.inIt(.secondary, fullWidth: true))
                    .accessibilityIdentifier("commitment.countByHand")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commitment.automaticCard")
    }

    /// The source behind "by itself" isn't ready: said plainly, with a way to fix it and a way around it. The hand
    /// check-in below stays available.
    private func notReadyCard(_ detail: GroupCommitmentDetail) -> some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(detail.notReadyLine ?? "").font(Typography.callout).foregroundStyle(colors.textPrimary)
                HStack(spacing: Spacing.sm) {
                    Button("Connect") { Task { await model.connectSource() } }
                        .buttonStyle(.inIt(.primary))
                        .accessibilityIdentifier("commitment.connectSource")
                    Button("Count it myself") { Task { await model.countByHand() } }
                        .buttonStyle(.inIt(.secondary))
                        .accessibilityIdentifier("commitment.countByHand")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commitment.sourceNotReady")
    }

    /// Today's check-in for someone counting by hand: one tap, or a different amount.
    private func checkInCard(_ detail: GroupCommitmentDetail) -> some View {
        let commitment = detail.commitment
        let tickOnly = commitment.metric.sharing == .personalOnly
        let target = detail.viewerDailyTarget
        return Card(style: detail.keptToday ? .selected : .plain) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if detail.keptToday {
                    Label("Counted for today", systemImage: "checkmark.circle.fill").font(Typography.headline)
                } else {
                    Text("Today")
                        .font(Typography.label).foregroundStyle(colors.textSecondary)
                    Button(tickOnly ? "I kept it today" :
                        "Done: \(GroupCommitmentFormatter.amount(target, unit: commitment.metric.unitLabel))") {
                            Task { await model.checkIn() }
                        }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("groupCommitment.checkIn")
                }
                if CommitmentKind.matching(commitment)?.automaticSource != nil {
                    Button("Count it for me") { Task { await model.countAutomatically() } }
                        .buttonStyle(.inIt(.secondary, fullWidth: true))
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("commitment.countAutomatically")
                }
                if !tickOnly {
                    HStack(spacing: Spacing.sm) {
                        InItTextField(detail.keptToday ? "Add more" : "Or a different amount", text: $amountText)
                        #if os(iOS)
                            .keyboardType(.decimalPad)
                        #endif
                        Button("Log") {
                            let value = Double(amountText.replacingOccurrences(of: ",", with: "."))
                            amountText = ""
                            Task { await model.checkIn(amount: value) }
                        }
                        .buttonStyle(.inIt(.tertiary))
                        .disabled(Double(amountText.replacingOccurrences(of: ",", with: ".")) == nil || model.isWorking)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groupCommitment.today")
    }

    private func individualTarget(_ detail: GroupCommitmentDetail) -> some View {
        let unit = detail.commitment.metric.unitLabel
        let current = detail.viewerParticipation?.settings.individualDailyTarget ?? detail.commitment.dailyTarget
        let step = max(1, (detail.commitment.dailyTarget / 8).rounded())
        return HStack {
            Stepper(
                "My daily target: \(GroupCommitmentFormatter.amount(current, unit: unit))",
                onIncrement: { Task { await model.setIndividualTarget(current + step) } },
                onDecrement: {
                    if current - step > 0 {
                        Task { await model.setIndividualTarget(current - step) }
                    }
                }
            )
            .font(Typography.body)
        }
    }

    @ViewBuilder
    private func sharingPicker(_ commitment: GroupCommitment) -> some View {
        if commitment.metric.sharing == .personalOnly {
            Text(GroupCommitmentError.metricNotShareable.errorDescription ?? "").font(Typography.callout)
                .foregroundStyle(colors.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("What the group sees from you").font(Typography.label).foregroundStyle(colors.textSecondary)
                Picker("What the group sees", selection: Binding(get: { sharing }, set: { value in
                    sharing = value
                    if model.state.value?.viewerIsIn == true {
                        Task { await model.setSharing(value) }
                    }
                })) {
                    ForEach(SharingDetail.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    /// One row when the three fit (a Pro Max at default text); otherwise Leave moves to its own line
    /// instead of every label being squeezed onto two.
    private func viewerActions(_ detail: GroupCommitmentDetail) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                pauseButton(detail)
                restDayButton(detail)
                Spacer(minLength: 0)
                leaveButton
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    pauseButton(detail)
                    restDayButton(detail)
                }
                leaveButton
            }
        }
    }

    private func pauseButton(_ detail: GroupCommitmentDetail) -> some View {
        Button(detail.viewerState == .paused ? "Resume" : "Pause") {
            Task { await model.setPaused(detail.viewerState != .paused) }
        }
        .buttonStyle(.inIt(.tertiary))
    }

    private var leaveButton: some View {
        Button("Leave", role: .destructive) { confirmLeave = true }
            .buttonStyle(.inIt(.secondary))
    }

    /// One tap rests tomorrow (the allowance is enforced by the store); a second tap takes it back.
    private func restDayButton(_ detail: GroupCommitmentDetail) -> some View {
        let zone = detail.viewerParticipation?.timeZoneID ?? "UTC"
        let tomorrow = MemberCalendar.localDay(of: detail.now, timeZoneID: zone).adding(days: 1)
        let resting = detail.viewerParticipation?.restDays.contains(tomorrow) ?? false
        return Button(resting ? "Undo rest tomorrow" : "Rest tomorrow") {
            Task { await model.setRestDay(tomorrow, isRest: !resting) }
        }
        .buttonStyle(.inIt(.tertiary))
        .disabled(tomorrow > detail.commitment.endDay)
    }
}

#if os(iOS)
    #Preview("Together") {
        NavigationStack {
            GroupCommitmentDetailView(commitmentID: DevelopmentFixtures.togetherStepsID, dependencies: .preview)
        }
        .theme(.matcha)
    }

    #Preview("Competitive") {
        NavigationStack {
            GroupCommitmentDetailView(commitmentID: DevelopmentFixtures.competitiveStepsID, dependencies: .preview)
        }
        .theme(.matcha)
    }
#endif
