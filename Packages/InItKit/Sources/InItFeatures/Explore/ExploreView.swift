import InItCore
import InItDesignSystem
import SwiftUI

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
                    if dependencies.videos != nil {
                        clipsCard
                    }
                    categories
                    LoadStateView(viewModel.state, retry: viewModel.load) { _ in
                        if viewModel.isFiltering {
                            resultsSection
                        } else {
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

    @ViewBuilder
    private var recommendedSection: some View {
        if !viewModel.recommendations.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader("Recommended for you", subtitle: "Based on your interests and goals")
                ForEach(viewModel.recommendations.prefix(4)) { rec in
                    NavigationLink(value: rec.circle) {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            CircleRow(rec.circle, reason: rec.reasons.joined(separator: " · "))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("explore.rec.\(rec.circle.id.rawValue.uuidString)")
                }
            }
        }
    }

    private var clipsCard: some View {
        Button { showClips = true } label: {
            Card(padding: Spacing.md, tinted: true) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "play.rectangle.fill").font(.title).foregroundStyle(colors.accentStrong)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Clips").font(Typography.headline).foregroundStyle(colors.textPrimary)
                        Text("Watch a journey, then start your own in one tap.").font(Typography.footnote)
                            .foregroundStyle(colors.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(colors.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("explore.clips")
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
            LazyVStack(spacing: Spacing.md) {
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
                    systemImage: "magnifyingglass",
                    title: "Nothing yet",
                    message: "Try another word, or start this community yourself from Circles."
                )
            }
            LazyVStack(spacing: Spacing.md) {
                ForEach(viewModel.results) { circle in
                    NavigationLink(value: circle) { CircleRow(circle, isMember: viewModel.memberIDs.contains(circle.id)) }
                        .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct TrendingTile: View {
    let circle: InItCore.Circle
    let isMember: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ZStack {
                if let url = circle.bannerURL {
                    RemoteImage(url: url).frame(height: 80).clipped()
                } else {
                    Banner(
                        seed: circle.name.hashValue,
                        height: 80
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(circle.emoji ?? "🌱").font(.title2).padding(6).background(colors.surface, in: Circle()).offset(
                    x: Spacing.sm,
                    y: Spacing.md
                )
            }
            Text(circle.name).font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary).lineLimit(1).padding(.top, Spacing.sm)
            Text("\(circle.memberCount) members" + (isMember ? " · joined" : "")).font(Typography.caption)
                .foregroundStyle(colors.textSecondary)
        }
        .frame(width: 170, alignment: .leading)
        .padding(Spacing.sm)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(colors.border, lineWidth: 1))
    }
}
