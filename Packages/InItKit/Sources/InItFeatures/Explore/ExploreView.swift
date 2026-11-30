import InItCore
import InItDesignSystem
import SwiftUI

/// Explore: a place to find people and things to try, laid out like a magazine front page rather
/// than a grid of identical cards. Each section has its own shape: a bold feature for clips, pods
/// for recommended circles (each with the reason it was picked), a strip of challenges, then the
/// full list.
@MainActor
public struct ExploreView: View {
    @State private var viewModel: ExploreViewModel
    private let dependencies: AppDependencies
    @State private var showClips = false
    @Environment(\.colors) private var colors
    @State private var challengeReload = 0

    public init(viewModel: ExploreViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    categories
                    LoadStateView(viewModel.state, retry: viewModel.load) { _ in
                        if viewModel.isFiltering {
                            resultsSection
                        } else {
                            if dependencies.videos != nil {
                                clipsCard
                            }
                            recommendedSection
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
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .navigationTitle("Explore")
            .clearingFloatingTabBar()
            .reloadingWhenPeopleChange { await viewModel.load() }
            .largeTitleIfAvailable()
            .searchable(text: $viewModel.query, prompt: "Search communities")
            .navigationDestination(for: SponsoredChallenge.self) { challenge in
                SponsoredChallengeDetailView(challenge: challenge, dependencies: dependencies)
            }
            .navigationDestination(for: InItCore.Circle.self) { circle in
                CircleDetailView(circle: circle, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .navigationDestination(for: ChallengeID.self) { id in
                ChallengeDetailView(challengeID: id, dependencies: dependencies) { challengeReload += 1 }
            }
            .refreshable {
                await viewModel.load()
                challengeReload += 1
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showClips) {
            ClipsFeedView(viewModel: ClipsFeedViewModel(dependencies: dependencies))
        }
        #endif
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.explore.accessibilityIdentifier)
    }

    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                SelectableChip("All", isSelected: viewModel.selectedCategory == nil) { viewModel.selectedCategory = nil }
                ForEach(GoalCategory.interestOptions) { category in
                    SelectableChip(
                        category.displayName,
                        systemImage: category.symbolName,
                        isSelected: viewModel.selectedCategory == category
                    ) {
                        viewModel.selectedCategory = viewModel.selectedCategory == category ? nil : category
                    }
                    .accessibilityIdentifier("explore.category.\(category.rawValue)")
                }
            }
            .padding(.horizontal, 1)
        }
        .padding(.top, Spacing.sm)
    }

    /// The one bold block on the page.
    private var clipsCard: some View {
        Button { showClips = true } label: {
            Card(style: .bold) {
                HStack(spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Clips").eyebrowStyle().foregroundStyle(colors.navigationSelected)
                        Text("Watch a journey, then start your own.").font(Typography.title3)
                            .multilineTextAlignment(.leading)
                        Text("One tap turns what you watched into a goal.").font(Typography.footnote)
                            .foregroundStyle(colors.textOnAccent.opacity(0.85))
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(colors.navigationSelectedContent)
                        .frame(width: 52, height: 52)
                        .background(colors.navigationSelected, in: Circle())
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.clips")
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
                }
            }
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
            Text(circle.name).font(Typography.headline).foregroundStyle(colors.textPrimary).lineLimit(1)
            Text("\(circle.memberCount.formatted()) members" + (isMember ? " · joined" : "")).font(Typography.caption)
                .foregroundStyle(colors.textSecondary)
        }
        .frame(width: 168, alignment: .leading)
        .padding(Spacing.md)
        .background(colors.backgroundSoft, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}
