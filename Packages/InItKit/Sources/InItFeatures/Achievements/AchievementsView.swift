import InItCore
import InItDesignSystem
import SwiftUI

/// Everything there is to collect. A gallery, not a scoreboard: nothing here can be lost, nothing is
/// for sale, and a locked badge shows how close it is rather than how far behind.
@MainActor
public struct AchievementsView: View {
    @State private var viewModel: AchievementsViewModel
    @State private var selected: AchievementsViewModel.Row?
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    public init(viewModel: AchievementsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    private let columns = [GridItem(.adaptive(minimum: 96, maximum: 130), spacing: Spacing.md, alignment: .top)]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header
                    if !viewModel.recent.isEmpty {
                        recentStrip
                    }
                    if !viewModel.featured.isEmpty {
                        featuredRow
                    }
                    filterBar
                    LazyVGrid(columns: columns, spacing: Spacing.lg) {
                        ForEach(viewModel.visibleRows) { row in
                            cell(row)
                        }
                    }
                    circleSection
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .background(colors.background)
            .navigationTitle("Achievements")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("achievements.done") }
            }
        }
        .task { await viewModel.load() }
        .sheet(item: $selected) { row in
            AchievementDetailView(row: row, viewModel: viewModel)
                .presentationDetents([.large])
        }
        .accessibilityIdentifier("screen.achievements")
    }

    // MARK: Header

    private var header: some View {
        Card(padding: Spacing.md, tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.lg) {
                    ZStack {
                        ProgressRing(progress: viewModel.completion, size: 76, lineWidth: 8)
                        VStack(spacing: 0) {
                            Text("\(viewModel.earnedCount)").font(Typography.numeral).foregroundStyle(colors.textPrimary)
                            Text("of \(viewModel.totalCount)").font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(viewModel.earnedCount) of \(viewModel.totalCount) collected")
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Your collection").font(Typography.title3).foregroundStyle(colors.textPrimary)
                        Text("Earned by showing up. Nothing here can be lost, and nothing is for sale.")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    MiloAvatarView(
                        state: viewModel.earnedCount > 0 ? .proud : .encouraging,
                        size: Size.miloRow + Spacing.md,
                        animated: false
                    )
                    .accessibilityHidden(true)
                }
                rarityCounts
            }
        }
        .accessibilityIdentifier("achievements.summary")
    }

    private var rarityCounts: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(AchievementRarity.allCases, id: \.self) { rarity in
                let earned = viewModel.rows.filter { $0.definition.rarity == rarity && $0.isEarned }.count
                let total = viewModel.rows.filter { $0.definition.rarity == rarity }.count
                if total > 0 {
                    HStack(spacing: Spacing.xxs) {
                        AchievementBadgeView(
                            artworkID: "pod-single",
                            rarity: rarity.badge,
                            state: earned > 0 ? .earned : .locked(progress: 0),
                            size: 16
                        )
                        Text("\(earned)/\(total)").font(Typography.caption).foregroundStyle(colors.textSecondary).lineLimit(1).fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(rarity.title): \(earned) of \(total)")
                }
            }
        }
    }

    // MARK: Strips

    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Recently unlocked")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    ForEach(viewModel.recent) { row in
                        Button { selected = row } label: {
                            VStack(spacing: Spacing.xs) {
                                AchievementBadgeView(artworkID: row.definition.artworkID, rarity: row.definition.rarity.badge, size: 64)
                                Text(row.definition.title).font(Typography.caption).foregroundStyle(colors.textPrimary).lineLimit(1)
                            }
                            .frame(width: Size.achievementTile)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(row.definition.title), \(row.definition.rarity.title), earned")
                    }
                }
            }
        }
        .accessibilityIdentifier("achievements.recent")
    }

    private var featuredRow: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("On your profile", subtitle: "Up to three, chosen by you")
            HStack(spacing: Spacing.lg) {
                ForEach(viewModel.featured) { row in
                    Button { selected = row } label: {
                        AchievementBadgeView(artworkID: row.definition.artworkID, rarity: row.definition.rarity.badge, size: 72)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Featured: \(row.definition.title)")
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("achievements.featured")
    }

    // MARK: Grid

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(viewModel.filters) { filter in
                    Button { viewModel.filter = filter } label: {
                        Chip(filter.title, tone: viewModel.filter == filter ? .success : .neutral)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("achievements.filter.\(filter.id)")
                    .accessibilityAddTraits(viewModel.filter == filter ? .isSelected : [])
                }
            }
        }
    }

    private func cell(_ row: AchievementsViewModel.Row) -> some View {
        Button { selected = row } label: {
            VStack(spacing: Spacing.xs) {
                AchievementBadgeView(
                    artworkID: row.definition.artworkID,
                    rarity: row.definition.rarity.badge,
                    state: row.badgeState,
                    size: 76
                )
                Text(row.definition.title)
                    .font(Typography.caption).foregroundStyle(row.isEarned ? colors.textPrimary : colors.textSecondary)
                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let unlock = row.unlock {
                    Text(unlock.unlockedAt.formatted(date: .abbreviated, time: .omitted)).font(Typography.label)
                        .foregroundStyle(colors.textTertiary)
                } else {
                    Text(row.progressText).font(Typography.label).foregroundStyle(colors.textTertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(row.definition.title), \(row.definition.rarity.title). "
                + (row.isEarned ? "Earned." : "Locked, \(row.progressText).")
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("achievement.\(row.definition.id.rawValue)")
    }

    // MARK: Circles

    private var circleSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Circle achievements")
            if viewModel.circleAchievements.isEmpty {
                ComingSoonCard(
                    systemImage: "person.3.fill",
                    title: "Milestones your circles earn together",
                    detail: "When a circle reaches something as a group, it will be shown here. Nothing is counted yet."
                )
            } else {
                LazyVGrid(columns: columns, spacing: Spacing.lg) {
                    ForEach(viewModel.circleAchievements) { entry in
                        VStack(spacing: Spacing.xs) {
                            AchievementBadgeView(
                                artworkID: entry.artworkID, rarity: entry.rarity.badge,
                                state: entry
                                    .earnedAt == nil ? .locked(progress: Double(entry.progress) / Double(max(entry.target, 1))) : .earned,
                                size: 76
                            )
                            Text(entry.title).font(Typography.caption).foregroundStyle(colors.textPrimary).multilineTextAlignment(.center)
                            Text(entry.circleName).font(Typography.label).foregroundStyle(colors.textTertiary)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("achievements.circles")
    }
}

/// One achievement in full: large artwork, what it asks, how far along, what it unlocks, and who may see it.
@MainActor
struct AchievementDetailView: View {
    let row: AchievementsViewModel.Row
    let viewModel: AchievementsViewModel
    @Environment(\.colors) private var colors
    @Environment(\.dismiss) private var dismiss

    private var live: AchievementsViewModel.Row {
        viewModel.rows.first { $0.id == row.id } ?? row
    }

    var body: some View {
        let current = live
        ScrollView {
            VStack(spacing: Spacing.lg) {
                AchievementBadgeView(
                    artworkID: current.definition.artworkID, rarity: current.definition.rarity.badge, state: current.badgeState,
                    size: 168, animated: true
                )
                .padding(.top, Spacing.xl)
                VStack(spacing: Spacing.xs) {
                    Text("\(current.definition.rarity.title) · \(current.definition.category.title)")
                        .font(Typography.label).tracking(Typography.eyebrowTracking).textCase(.uppercase)
                        .foregroundStyle(colors.textSecondary)
                    Text(current.definition.title).font(Typography.title).foregroundStyle(colors.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(current.definition.detail).font(Typography.body).foregroundStyle(colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                if let unlock = current.unlock {
                    Chip("Earned \(unlock.unlockedAt.formatted(date: .long, time: .omitted))", systemImage: "checkmark", tone: .success)
                } else {
                    VStack(spacing: Spacing.xs) {
                        ProgressBar(progress: current.fraction)
                        Text(current.progressText).font(Typography.caption).foregroundStyle(colors.textSecondary)
                    }
                    .padding(.horizontal, Spacing.xl)
                }
                if !current.rewards.isEmpty {
                    Label(
                        "\(current.isEarned ? "Unlocked" : "Unlocks") for Milo: \(current.rewards.joined(separator: ", "))",
                        systemImage: "gift"
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                }
                if current.definition.healthDerived {
                    Label(
                        "Worked out on this phone from Health data. Only the badge can be shared, never the numbers.",
                        systemImage: "lock.shield"
                    )
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary).multilineTextAlignment(.center)
                }
                if current.isEarned {
                    earnedControls(current)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.xl)
        }
        .background(colors.background)
        .overlay(alignment: .topTrailing) {
            Button("Done") { dismiss() }.padding(Spacing.lg).accessibilityIdentifier("achievement.detail.done")
        }
        .accessibilityIdentifier("screen.achievement.detail")
    }

    private func earnedControls(_ current: AchievementsViewModel.Row) -> some View {
        VStack(spacing: Spacing.md) {
            Card(padding: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Who can see this").font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Picker("Who can see this", selection: Binding(
                        get: { current.unlock?.visibility ?? current.definition.defaultVisibility },
                        set: { value in Task { await viewModel.setVisibility(value, for: current) } }
                    )) {
                        ForEach(AchievementVisibility.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(current.definition.healthDerived
                        ? "Private unless you choose otherwise. Sharing sends the badge only."
                        : "Friends and circle members see only what you allow.")
                        .font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
            }
            Button {
                Task { await viewModel.toggleFeatured(current) }
            } label: {
                Label(
                    current.isFeatured ? "Remove from profile" : "Feature on profile",
                    systemImage: current.isFeatured ? "star.slash" : "star"
                )
            }
            .buttonStyle(.inIt(.secondary, fullWidth: true))
            .accessibilityIdentifier("achievement.feature")
            ShareLink(item: viewModel.shareText(for: current)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.inIt(.secondary, fullWidth: true))
            .accessibilityIdentifier("achievement.share")
        }
    }
}

/// The few badges someone chose to feature, for the profile. Shows nothing until they've chosen.
@MainActor
public struct AchievementShowcaseStrip: View {
    private let dependencies: AppDependencies
    @State private var rows: [AchievementDefinition] = []
    @Environment(\.colors) private var colors

    public init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    public var body: some View {
        Group {
            if !rows.isEmpty {
                HStack(spacing: Spacing.md) {
                    ForEach(rows) { definition in
                        AchievementBadgeView(artworkID: definition.artworkID, rarity: definition.rarity.badge, size: 52)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Featured achievement: \(definition.title)")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Spacing.xs)
                .accessibilityIdentifier("profile.showcase")
            }
        }
        .task {
            let ledger = await dependencies.achievementLedger.ledger(for: dependencies.currentUserID)
            rows = ledger.showcase.compactMap { AchievementCatalog.definition(AchievementID($0)) }
        }
    }
}
