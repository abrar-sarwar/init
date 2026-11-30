import InItCore
import InItDesignSystem
import Observation
import SwiftUI
#if canImport(PhotosUI)
    import PhotosUI
#endif

@MainActor
@Observable
public final class ChallengeEditorViewModel {
    public enum MeasureKind: String, CaseIterable, Identifiable, Sendable {
        case duration
        case count
        case sessions
        case commitment
        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .duration: "Hours"
            case .count: "Amount"
            case .sessions: "Sessions"
            case .commitment: "Own commitments"
            }
        }

        public var hint: String {
            switch self {
            case .duration: "Adds up time from goals measured in minutes."
            case .count: "Adds up amounts from goals counted in the same unit, like steps or pages."
            case .sessions: "Counts each logged session once, whatever it measured."
            case .commitment: "Scores how fully each person keeps their own goal, so different goals can share one challenge."
            }
        }
    }

    public var title = ""
    public var detail = ""
    public var emoji = "🎯"
    public var startDate: Date
    public var endDate: Date
    public var kind: ChallengeKind = .collective {
        didSet {
            if kind == .parallel {
                measureKind = .commitment
            }
        }
    }

    public var measureKind: MeasureKind = .duration
    public var unitLabel = ""
    public var targetText = ""
    public var categories: Set<GoalCategory> = []
    public var evidenceRule: ChallengeEvidenceRule = .any
    public var memberLimitText = ""
    public var visibility: ChallengeVisibility = .circle
    public var leaderboardEnabled = false
    public var rewardDescription = ""
    public var participationNote = ""
    public var restDaysPerWeek = 1
    public private(set) var coverURL: URL?
    public private(set) var validationMessage: String?
    public private(set) var isSaving = false
    public let isEditing: Bool
    public let circle: InItCore.Circle?
    private let existing: Challenge?
    private let dependencies: AppDependencies

    public init(dependencies: AppDependencies, circle: InItCore.Circle?, challenge: Challenge? = nil) {
        self.dependencies = dependencies
        self.circle = circle
        existing = challenge
        isEditing = challenge != nil
        let today = dependencies.engine.calendar.startOfDay(for: dependencies.dateProvider.now())
        startDate = today
        // Calendar days, not seconds: fourteen days later is still midnight across a clock change.
        endDate = dependencies.engine.calendar.date(byAdding: .day, value: 14, to: today) ?? today.addingTimeInterval(14 * 86_400)
        if let challenge {
            title = challenge.title
            detail = challenge.detail
            emoji = challenge.emoji
            startDate = challenge.startDate
            endDate = challenge.endDate
            kind = challenge.kind
            switch challenge.measure {
            case .duration:
                measureKind = .duration
                targetText = Self.format(challenge.target / 3600)
            case let .count(unit):
                measureKind = .count
                unitLabel = unit
                targetText = Self.format(challenge.target)
            case let .sessions(unit):
                measureKind = .sessions
                unitLabel = unit
                targetText = Self.format(challenge.target)
            case .commitment:
                measureKind = .commitment
            }
            categories = Set(challenge.categories)
            evidenceRule = challenge.evidenceRule
            memberLimitText = challenge.memberLimit.map(String.init) ?? ""
            visibility = challenge.visibility
            leaderboardEnabled = challenge.leaderboardEnabled
            rewardDescription = challenge.rewardDescription ?? ""
            participationNote = challenge.participationNote ?? ""
            restDaysPerWeek = challenge.restDaysPerWeek
            coverURL = challenge.coverURL
        }
    }

    static func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
    }

    public var needsTarget: Bool {
        measureKind != .commitment && kind != .parallel
    }

    public var needsUnit: Bool {
        measureKind == .count || measureKind == .sessions
    }

    /// Ranking is off the table as soon as a sensitive category or circle is involved.
    public var rankingAllowed: Bool {
        ChallengePolicy.allowsRanking(categories: Array(categories), circle: circle)
    }

    public var availableKinds: [ChallengeKind] {
        rankingAllowed ? ChallengeKind.allCases : [.collective, .parallel]
    }

    /// Once people are scoring, the scoring can't move under them.
    public var scoringLocked: Bool {
        existing.map { $0.hasStarted(dependencies.dateProvider.now()) } ?? false
    }

    public func toggle(_ category: GoalCategory) {
        if categories.contains(category) {
            categories.remove(category)
        } else {
            categories.insert(category)
        }
        if !rankingAllowed {
            leaderboardEnabled = false
            if kind == .competitive {
                kind = .collective
            }
        }
    }

    private var measure: ChallengeMeasure {
        let unit = unitLabel.trimmingCharacters(in: .whitespaces)
        switch measureKind {
        case .duration: return .duration
        case .count: return .count(unitLabel: unit)
        case .sessions: return .sessions(unitLabel: unit.isEmpty ? "sessions" : unit)
        case .commitment: return .commitment
        }
    }

    private var target: Double? {
        guard needsTarget else { return 0 }
        guard let value = Double(targetText.replacingOccurrences(of: ",", with: "")), value > 0 else { return nil }
        return measureKind == .duration ? value * 3600 : value
    }

    public func build() -> Challenge? {
        guard let target else {
            validationMessage = ChallengeError.invalidTarget.errorDescription
            return nil
        }
        if measureKind == .count, unitLabel.trimmingCharacters(in: .whitespaces).isEmpty {
            validationMessage = "What is being counted? (steps, pages, sessions…)"
            return nil
        }
        var limit: Int?
        let limitText = memberLimitText.trimmingCharacters(in: .whitespaces)
        if !limitText.isEmpty {
            guard let parsed = Int(limitText), parsed > 0 else {
                validationMessage = "The member limit needs to be a whole number, or empty for no limit."
                return nil
            }
            limit = parsed
        }
        let challenge = Challenge(
            id: existing?.id ?? ChallengeID(),
            circleID: existing?.circleID ?? circle?.id,
            creatorID: existing?.creatorID ?? dependencies.currentUserID,
            title: title,
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
            emoji: emoji.isEmpty ? "🎯" : String(emoji.prefix(2)),
            coverURL: coverURL,
            startDate: startDate,
            endDate: endDate,
            kind: kind,
            measure: measure,
            target: target,
            categories: GoalCategory.allCases.filter(categories.contains),
            evidenceRule: evidenceRule,
            memberLimit: limit,
            visibility: visibility,
            leaderboardEnabled: leaderboardEnabled && rankingAllowed,
            rewardDescription: rewardDescription.isEmpty ? nil : rewardDescription,
            restDaysPerWeek: restDaysPerWeek,
            participationNote: participationNote.isEmpty ? nil : participationNote,
            campaignID: existing?.campaignID,
            createdAt: existing?.createdAt ?? dependencies.dateProvider.now()
        )
        do {
            try ChallengePolicy.validate(challenge, circle: circle)
            validationMessage = nil
            return challenge
        } catch {
            validationMessage = (error as? any LocalizedError)?.errorDescription ?? "Check the details and try again."
            return nil
        }
    }

    /// Saves through the repository, which re-checks permissions and the after-start lock.
    public func save() async -> Challenge? {
        guard let challenge = build(), !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            if isEditing {
                try await dependencies.challenges.update(challenge, by: dependencies.currentUserID, now: dependencies.dateProvider.now())
            } else {
                try await dependencies.challenges.create(challenge, by: dependencies.currentUserID)
            }
            return challenge
        } catch {
            validationMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't save the challenge."
            return nil
        }
    }

    public func setCover(data: Data) async {
        do {
            coverURL = try await dependencies.media.store(
                data,
                kind: .circleBanner,
                fileExtension: "jpg",
                ownerID: dependencies.currentUserID
            )
        } catch {
            validationMessage = (error as? any LocalizedError)?.errorDescription ?? "Couldn't use that photo."
        }
    }
}

@MainActor
public struct ChallengeEditorView: View {
    @State private var viewModel: ChallengeEditorViewModel
    private let onSaved: (Challenge) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colors) private var colors
    #if canImport(PhotosUI)
        @State private var coverItem: PhotosPickerItem?
    #endif

    public init(viewModel: ChallengeEditorViewModel, onSaved: @escaping (Challenge) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    basics
                    typeSection
                    measureSection
                    datesSection
                    whoSection
                    extras
                    if let message = viewModel.validationMessage {
                        NoticeBanner(message, kind: .error).accessibilityIdentifier("challenge.editor.error")
                    }
                    Button {
                        Task {
                            if let saved = await viewModel.save() {
                                onSaved(saved)
                                dismiss()
                            }
                        }
                    } label: { Text(viewModel.isEditing ? "Save changes" : "Create challenge") }
                        .buttonStyle(.inIt(.primary, fullWidth: true))
                        .disabled(viewModel.isSaving)
                        .accessibilityIdentifier("challenge.editor.save")
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(colors.background)
            .navigationTitle(viewModel.isEditing ? "Edit challenge" : "New challenge")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title).font(Typography.headline).foregroundStyle(colors.textPrimary)
            content()
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(Typography.caption).foregroundStyle(colors.textTertiary)
    }

    private var basics: some View {
        section("The challenge") {
            HStack(spacing: Spacing.sm) {
                InItTextField("🎯", text: $viewModel.emoji).frame(width: 64)
                InItTextField("Challenge name", text: $viewModel.title, systemImage: "flag", identifier: "challenge.editor.title")
            }
            InItTextField(
                "What's it about? (optional)",
                text: $viewModel.detail,
                systemImage: "text.alignleft",
                identifier: "challenge.editor.detail"
            )
            coverPicker
        }
    }

    @ViewBuilder private var coverPicker: some View {
        #if canImport(PhotosUI)
            PhotosPicker(selection: $coverItem, matching: .images) {
                Label(viewModel.coverURL == nil ? "Add a cover photo" : "Change cover photo", systemImage: "photo")
            }
            .buttonStyle(.inItTertiary)
            .onChange(of: coverItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let jpeg = ImageDownscaler.jpegData(from: data, maxDimension: 1600) {
                        await viewModel.setCover(data: jpeg)
                    }
                }
            }
        #endif
    }

    private var typeSection: some View {
        section("How do people take part?") {
            ForEach(viewModel.availableKinds) { kind in
                Button { viewModel.kind = kind } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: kind.symbolName).foregroundStyle(colors.accentStrong).frame(width: 28)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(kind.title).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text(kind.detail).font(Typography.caption).foregroundStyle(colors.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: viewModel.kind == kind ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(viewModel.kind == kind ? colors.accentStrong : colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(
                        viewModel.kind == kind ? colors.accentStrong : colors.border,
                        lineWidth: viewModel.kind == kind ? 2 : 1
                    ))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.scoringLocked)
                .accessibilityIdentifier("challenge.editor.kind.\(kind.rawValue)")
                .accessibilityAddTraits(viewModel.kind == kind ? .isSelected : [])
            }
            if !viewModel.rankingAllowed {
                NoticeBanner(
                    "Ranking is switched off because this touches money, recovery, habits, sleep or wellbeing. Together and side-by-side challenges work well here.",
                    kind: .info
                )
                .accessibilityIdentifier("challenge.editor.sensitive")
            }
            if viewModel.scoringLocked {
                NoticeBanner("This challenge has started, so its type, measure, target and dates are locked.", kind: .info)
            }
        }
    }

    private var measureSection: some View {
        section("What counts?") {
            if viewModel.kind != .parallel {
                FlowLayout(spacing: Spacing.xs) {
                    ForEach(ChallengeEditorViewModel.MeasureKind.allCases) { kind in
                        SelectableChip(kind.title, isSelected: viewModel.measureKind == kind) { viewModel.measureKind = kind }
                            .accessibilityIdentifier("challenge.editor.measure.\(kind.rawValue)")
                    }
                }
                .disabled(viewModel.scoringLocked)
            }
            hint(viewModel.measureKind.hint)
            if viewModel.needsTarget {
                HStack(spacing: Spacing.sm) {
                    InItTextField(
                        viewModel.measureKind == .duration ? "Target hours" : "Target",
                        text: $viewModel.targetText,
                        systemImage: "number",
                        identifier: "challenge.editor.target"
                    )
                    .numberPad()
                    if viewModel.needsUnit {
                        InItTextField("Unit (steps, pages…)", text: $viewModel.unitLabel, identifier: "challenge.editor.unit")
                            .plainTextField()
                    }
                }
                .disabled(viewModel.scoringLocked)
                hint(viewModel.kind == .competitive
                    ? "The most one person's score can count for. Past it, extra effort is its own reward."
                    : "The total everyone reaches together.")
            }
            if viewModel.measureKind == .commitment {
                Stepper("Rest days a week: \(viewModel.restDaysPerWeek)", value: $viewModel.restDaysPerWeek, in: 0 ... 3)
                    .font(Typography.body)
                    .disabled(viewModel.scoringLocked)
                hint("Rest days never count against anyone.")
            }
            Text("Which goals can count?").font(Typography.subheadline).foregroundStyle(colors.textPrimary).padding(.top, Spacing.xs)
            FlowLayout(spacing: Spacing.xs) {
                ForEach(GoalCategory.interestOptions) { category in
                    SelectableChip(
                        category.displayName,
                        systemImage: category.symbolName,
                        isSelected: viewModel.categories.contains(category)
                    ) {
                        viewModel.toggle(category)
                    }
                    .accessibilityIdentifier("challenge.editor.category.\(category.rawValue)")
                }
            }
            .disabled(viewModel.scoringLocked)
            hint(viewModel.categories.isEmpty ? "Nothing selected: any goal can count." : "Only goals in the selected areas count.")
            Picker("Evidence", selection: $viewModel.evidenceRule) {
                ForEach(ChallengeEvidenceRule.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.scoringLocked)
            hint("This only decides what counts in this challenge. Every check-in still counts in full toward the person's own goal.")
        }
    }

    private var datesSection: some View {
        section("When?") {
            DatePicker("Starts", selection: $viewModel.startDate, displayedComponents: .date).font(Typography.body)
            DatePicker("Ends", selection: $viewModel.endDate, in: viewModel.startDate..., displayedComponents: .date).font(Typography.body)
        }
        .disabled(viewModel.scoringLocked)
    }

    private var whoSection: some View {
        section("Who can join?") {
            Picker("Visibility", selection: $viewModel.visibility) {
                ForEach(ChallengeVisibility.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            InItTextField(
                "Member limit (optional)",
                text: $viewModel.memberLimitText,
                systemImage: "person.2",
                identifier: "challenge.editor.limit"
            )
            .numberPad()
            InItTextField(
                "Who is it for? (optional)",
                text: $viewModel.participationNote,
                systemImage: "person.crop.circle.badge.checkmark"
            )
            if viewModel.kind == .collective, viewModel.rankingAllowed {
                Toggle(isOn: $viewModel.leaderboardEnabled) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Show who added what").font(Typography.bodyEmphasis)
                        Text("A friendly contributor board. Off by default.").font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                }
                .tint(colors.accentStrong)
            }
        }
    }

    private var extras: some View {
        section("Reward (optional)") {
            InItTextField("Bragging rights, a group dinner…", text: $viewModel.rewardDescription, systemImage: "gift")
            hint("Just a description. InIt never sells rewards or charges for challenges.")
        }
    }
}
