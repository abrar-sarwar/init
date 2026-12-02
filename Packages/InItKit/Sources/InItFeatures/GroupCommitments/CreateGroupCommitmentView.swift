import InItCore
import InItDesignSystem
import InItFixtures
import SwiftUI

/// Start a group commitment in a few taps: pick how (together, side by side, friendly competition), what is
/// being kept, and a title. Targets, dates, rest days and sharing have sensible defaults under "More options".
public struct CreateGroupCommitmentView: View {
    @State private var model: CreateGroupCommitmentViewModel
    @State private var showMore = false
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    private let onCreated: (GroupCommitmentID) -> Void

    public init(
        dependencies: AppDependencies, circleID: CircleID? = nil, roles: [CircleID: CircleMembershipRole] = [:],
        onCreated: @escaping (GroupCommitmentID) -> Void = { _ in }
    ) {
        _model = State(initialValue: CreateGroupCommitmentViewModel(dependencies: dependencies, circleID: circleID, roles: roles))
        self.onCreated = onCreated
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if model.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, Spacing.xxl)
                    } else if model.choices.isEmpty {
                        EmptyState(
                            systemImage: "person.3", title: "Join a circle first",
                            message: "Group commitments belong to a circle. Join or start one and come back."
                        )
                    } else {
                        form
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .navigationTitle("New commitment")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .task { await model.load() }
        }
        .accessibilityIdentifier("groupCommitment.create")
    }

    // MARK: Form

    @ViewBuilder
    private var form: some View {
        if model.choices.count > 1 {
            circlePicker
        }
        modeSection
        kindSection
        titleSection
        CountingChoice(
            description: model.draft.kind.automaticDescription,
            automatic: Binding(
                get: { model.draft.automaticSource != nil },
                set: { model.draft.automaticSource = $0 ? model.draft.kind.automaticSource : nil }
            )
        )
        if let reason = model.refusal {
            NoticeBanner(reason, kind: .info)
        }
        moreOptions
        if let message = model.errorMessage {
            NoticeBanner(message, kind: .error)
        }
        Button(model.isSaving ? "Creating" : "Start it") {
            Task {
                if let id = await model.create() {
                    onCreated(id)
                    dismiss()
                }
            }
        }
        .buttonStyle(.inIt(.primary, fullWidth: true))
        .disabled(!model.canCreate)
        .accessibilityIdentifier("groupCommitment.create.submit")
        Text(inviteLine).font(Typography.caption).foregroundStyle(colors.textSecondary)
    }

    private var inviteLine: String {
        let name = model.selectedChoice?.circle.name ?? "your circle"
        return "Everyone in \(name) gets an invitation. Nobody is added until they say yes."
    }

    private var circlePicker: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Circle").font(Typography.label).foregroundStyle(colors.textSecondary)
            Picker("Circle", selection: Binding(get: { model.draft.circleID }, set: { model.select(circle: $0) })) {
                ForEach(model.choices) { Text($0.circle.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("groupCommitment.create.circle")
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("How").font(Typography.label).foregroundStyle(colors.textSecondary)
            ForEach(CommitmentMode.allCases) { mode in
                let allowed = model.allowedModes.contains(mode)
                Button { model.select(mode: mode) } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack {
                            Image(systemName: mode.challengeKind.symbolName).accessibilityHidden(true)
                            Text(mode.title).font(Typography.bodyEmphasis)
                            Spacer(minLength: 0)
                            if model.draft.mode == mode {
                                Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                            }
                        }
                        Text(allowed ? mode.detail : (CommitmentCreationPolicy.refusal(for: mode, role: model.role) ?? mode.detail))
                            .font(Typography.caption)
                            .foregroundStyle(model.draft.mode == mode ? colors.textOnSelected : colors.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(model.draft.mode == mode ? colors.textOnSelected : colors.textPrimary)
                    .background(
                        model.draft.mode == mode ? colors.selected : colors.surface,
                        in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    )
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(model.draft.mode == mode ? Color.clear : colors.border, lineWidth: Size.hairline))
                    .opacity(allowed ? 1 : 0.55)
                }
                .buttonStyle(.plain)
                .disabled(!allowed)
                .accessibilityAddTraits(model.draft.mode == mode ? [.isSelected] : [])
                .accessibilityIdentifier("groupCommitment.create.mode.\(mode.rawValue)")
            }
        }
    }

    private var kindSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("What you're keeping").font(Typography.label).foregroundStyle(colors.textSecondary)
            // One column at accessibility text sizes: two chips no longer fit side by side and ran off the screen.
            let columns = typeSize.isAccessibilitySize
                ? [GridItem(.flexible(), spacing: Spacing.sm, alignment: .leading)]
                : [GridItem(.adaptive(minimum: 130), spacing: Spacing.sm)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.sm) {
                ForEach(model.kinds) { kind in
                    SelectableChip(kind.title, systemImage: kind.symbolName, isSelected: model.draft.kind == kind) {
                        model.select(kind: kind)
                    }
                    .accessibilityIdentifier("groupCommitment.create.kind.\(kind.id)")
                }
            }
            if model.draft.mode == .competitive {
                Text("Only things that are safe to compare can be ranked.").font(Typography.caption).foregroundStyle(colors.textSecondary)
            } else if model.draft.kind.isTickOnly {
                Text("This stays personal: the group only sees done or not done.").font(Typography.caption)
                    .foregroundStyle(colors.textSecondary)
            }
        }
    }

    private var titleSection: some View {
        InItTextField(
            "Title",
            text: Binding(get: { model.draft.title }, set: { model.setTitle($0) }),
            identifier: "groupCommitment.create.title"
        )
    }

    // MARK: More options

    private var moreOptions: some View {
        DisclosureGroup("More options", isExpanded: $showMore) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                if !model.draft.kind.isTickOnly {
                    Stepper(
                        "Daily target: \(GroupCommitmentFormatter.amount(model.draft.dailyTarget, unit: model.draft.kind.unitLabel))",
                        value: $model.draft.dailyTarget, in: model.draft.kind.step ... 1_000_000, step: model.draft.kind.step
                    )
                }
                if model.draft.mode == .together {
                    Stepper(
                        "Shared target: \(GroupCommitmentFormatter.amount(model.draft.sharedTarget, unit: sharedUnit))",
                        value: $model.draft.sharedTarget, in: 1 ... 10_000_000, step: sharedStep
                    )
                    Picker("Target is", selection: $model.draft.targetPeriod) {
                        Text("Each week").tag(TargetPeriod.weekly)
                        Text("In all").tag(TargetPeriod.overall)
                    }
                    .pickerStyle(.segmented)
                }
                DatePicker("Starts", selection: dateBinding(\.startDay, set: { model.setStart($0) }), displayedComponents: .date)
                DatePicker(
                    "Ends",
                    selection: dateBinding(\.endDay, set: { model.setEnd($0) }),
                    in: startDate...,
                    displayedComponents: .date
                )
                Stepper("Rest days a week: \(model.draft.restDaysPerWeek)", value: $model.draft.restDaysPerWeek, in: 0 ... 6)
                if !model.draft.kind.isTickOnly, model.draft.mode != .competitive {
                    Toggle("Share my amounts too", isOn: Binding(
                        get: { model.draft.sharing == .amount },
                        set: { model.draft.sharing = $0 ? .amount : .completionOnly }
                    ))
                }
                if model.draft.mode == .competitive, model.refusal == nil {
                    Toggle("Include me in the ranking", isOn: $model.draft.competitiveConsent)
                    Text("Being ranked shows your amounts to the group. You can change this later.")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            .padding(.top, Spacing.sm)
        }
        .font(Typography.bodyEmphasis)
        .tint(colors.accentStrong)
    }

    private var sharedUnit: String {
        model.draft.kind.isTickOnly ? "days" : model.draft.kind.unitLabel
    }

    private var sharedStep: Double {
        max(1, model.draft.kind.defaultDailyTarget >= 100 ? 500 : model.draft.kind.step)
    }

    private var startDate: Date {
        Self.date(of: model.draft.startDay)
    }

    private static func date(of day: LocalDay) -> Date {
        MemberCalendar.startOfDay(day, timeZoneID: TimeZone.current.identifier).addingTimeInterval(12 * 3600)
    }

    private func dateBinding(_ keyPath: KeyPath<CommitmentDraft, LocalDay>, set: @escaping (LocalDay) -> Void) -> Binding<Date> {
        Binding(
            get: { Self.date(of: model.draft[keyPath: keyPath]) },
            set: { set(MemberCalendar.localDay(of: $0, timeZoneID: TimeZone.current.identifier)) }
        )
    }
}

#if os(iOS)
    #Preview("Create, owner") {
        CreateGroupCommitmentView(
            dependencies: .preview, circleID: DevelopmentFixtures.commitmentCircle.id,
            roles: [DevelopmentFixtures.commitmentCircle.id: .owner]
        )
        .theme(.matcha)
    }

    #Preview("Create, member") {
        CreateGroupCommitmentView(
            dependencies: .preview, circleID: DevelopmentFixtures.commitmentCircle.id,
            roles: [DevelopmentFixtures.commitmentCircle.id: .member]
        )
        .theme(.matcha)
    }
#endif
