import InItCore
import InItDesignSystem
import SwiftUI

/// Community discovery, using the existing recommendations and challenge entry points.
@MainActor
struct CommunityDiscoveryView: View {
    @State private var viewModel: ExploreViewModel
    private let dependencies: AppDependencies
    let recommended: Bool
    @Environment(\.colors) private var colors
    let challengeReload: Int

    init(viewModel: ExploreViewModel, dependencies: AppDependencies, recommended: Bool, challengeReload: Int) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
        self.recommended = recommended
        self.challengeReload = challengeReload
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            if !recommended {
                HStack(spacing: Spacing.sm) {
                    InItTextField("Search communities", text: $viewModel.query, systemImage: "magnifyingglass")
                        .accessibilityIdentifier("circles.search")
                    categoryFilter
                }
            }
            LoadStateView(viewModel.state, retry: viewModel.load) { _ in
                if recommended {
                    recommendedSection
                } else if viewModel.isFiltering {
                    resultsSection
                } else {
                    ChallengeListSection(
                        "Challenges",
                        subtitle: "Open to join, with or without a circle",
                        source: .discoverable,
                        dependencies: dependencies,
                        reloadToken: challengeReload
                    )
                    sponsoredSection
                    trendingSection
                    browseSection
                }
            }
        }
        .task { await viewModel.load() }
        .reloadingWhenPeopleChange { await viewModel.load() }
    }

    /// One filter control beside the search field instead of a row of a dozen chips. The menu lists every
    /// area; the button shows which one is on.
    private var categoryFilter: some View {
        Menu {
            Picker("Area", selection: $viewModel.selectedCategory) {
                Label("All areas", systemImage: "square.grid.2x2").tag(GoalCategory?.none)
                ForEach(GoalCategory.interestOptions) { category in
                    Label(category.displayName, systemImage: category.symbolName).tag(GoalCategory?.some(category))
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: viewModel.selectedCategory == nil
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .font(Typography.title3)
                if let category = viewModel.selectedCategory {
                    Text(category.displayName).font(Typography.subheadline.weight(.semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(viewModel.selectedCategory == nil ? colors.textSecondary : colors.accentStrong)
            .frame(minWidth: Size.minimumTouchTarget, minHeight: Size.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(viewModel.selectedCategory.map { "Filter: \($0.displayName)" } ?? "Filter by area")
        .accessibilityIdentifier("explore.category")
    }

    @ViewBuilder
    private var recommendedSection: some View {
        if !viewModel.recommendations.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("Recommended for you", subtitle: "Picked from the interests and goals you chose")
                ForEach(viewModel.recommendations.prefix(3)) { rec in
                    NavigationLink(value: rec.circle) {
                        CirclePodCard(
                            circle: rec.circle,
                            pod: viewModel.pods[rec.circle.id],
                            reason: rec.reasons.joined(separator: " · "),
                            isMember: false
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("explore.rec.\(rec.circle.id.rawValue.uuidString)")
                    .contextMenu {
                        Button("Dismiss recommendation", systemImage: "xmark") {
                            viewModel.dismissRecommendation(rec.id)
                        }
                    }
                }
            }
        } else {
            EmptyState(.emptyPod, title: "No recommendations yet", message: "Browse Discover to see which communities are open.")
        }
    }

    @ViewBuilder private var sponsoredSection: some View {
        if !viewModel.sponsoredChallenges.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("Challenges with rewards", subtitle: "Optional. Some are sponsored, and always say so.")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.md) {
                        ForEach(viewModel.sponsoredChallenges) { challenge in
                            NavigationLink(value: challenge) { SponsoredChallengeCard(challenge) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("explore.challenge.\(challenge.id.rawValue.uuidString)")
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
    }

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Popular", subtitle: "Largest communities")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    ForEach(viewModel.trending) { circle in
                        NavigationLink(value: circle) { TrendingTile(circle: circle, isMember: viewModel.memberIDs.contains(circle.id)) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    private var browseSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("All communities", subtitle: "\(viewModel.all.count) open or request-to-join")
            LazyVStack(spacing: Spacing.sm) {
                ForEach(viewModel.all) { circle in
                    NavigationLink(value: circle) { CircleRow(circle, isMember: viewModel.memberIDs.contains(circle.id)) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Results", subtitle: "\(viewModel.results.count) found")
            if viewModel.results.isEmpty {
                EmptyState(
                    .search,
                    title: "Nothing by that name yet",
                    message: "Try another word, or start this community yourself from Circles."
                )
            }
            LazyVStack(spacing: Spacing.sm) {
                ForEach(viewModel.results) { circle in
                    NavigationLink(value: circle) { CircleRow(circle, isMember: viewModel.memberIDs.contains(circle.id)) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

/// A community in the Popular strip: its pod (closed until you join), name and size.
private struct TrendingTile: View {
    let circle: InItCore.Circle
    let isMember: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            PodView(
                members: [],
                style: PodStyle.resolve(id: circle.podStyleID, themeID: circle.themeID),
                isClosed: true,
                animated: false,
                width: 130,
                decorationID: circle.podDecorationID
            )
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.sm)
            HStack(spacing: Spacing.xs) {
                CircleAvatar(circle, size: .small)
                Text(circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
            }
            Text("\(circle.memberCount.formatted()) members" + (isMember ? " · joined" : "")).font(Typography.caption)
                .foregroundStyle(colors.textSecondary)
        }
        .frame(width: 168, alignment: .leading)
        .padding(Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}
