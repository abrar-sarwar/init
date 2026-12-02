import InItCore
import InItDesignSystem
import SwiftUI

/// Your circles, each one drawn as its pod: the people in it, as their own Milos.
@MainActor
public struct CirclesView: View {
    @State private var viewModel: CirclesViewModel
    private let dependencies: AppDependencies
    private enum Section: String, CaseIterable {
        case mine = "My Circles"
        case recommended = "Recommended"
        case discover = "Discover"
    }

    @State private var discovery: ExploreViewModel
    @State private var section: Section
    @State private var challengeReload = 0
    @State private var commitmentReload = 0
    @State private var showCreate = false
    @State private var path = NavigationPath()
    @State private var showJoin = false
    @State private var code = ""
    @Environment(\.colors) private var colors

    public init(viewModel: CirclesViewModel, dependencies: AppDependencies, recommendFirst: Bool = false) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
        _discovery = State(initialValue: ExploreViewModel(dependencies: dependencies))
        _section = State(initialValue: recommendFirst ? .recommended : .mine)
    }

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    HStack(alignment: .top) {
                        HeroTitle("Circles", eyebrow: "Better together")
                        Spacer()
                        if dependencies.friends != nil {
                            NavigationLink {
                                FriendsView(dependencies: dependencies)
                            } label: {
                                Image(systemName: "person.2.fill")
                                    .frame(width: Size.minimumTouchTarget, height: Size.minimumTouchTarget)
                            }
                            .accessibilityLabel("Friends")
                            .accessibilityIdentifier("circles.friends")
                        }
                        MessagesShortcut(dependencies: dependencies)
                    }
                    .padding(.top, Spacing.md)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Spacing.sm) {
                            ForEach(Section.allCases, id: \.self) { tab in
                                SelectableChip(tab.rawValue, isSelected: section == tab) { section = tab }
                                    .accessibilityIdentifier("circles.section.\(String(describing: tab))")
                            }
                        }
                    }
                    if section == .mine {
                        actions.tutorialTarget(.circleActions)
                        myCircles
                    } else {
                        CommunityDiscoveryView(
                            viewModel: discovery,
                            dependencies: dependencies,
                            recommended: section == .recommended,
                            challengeReload: challengeReload
                        )
                    }
                }
                .padding(.horizontal, Spacing.screenMargin)
                .padding(.bottom, Spacing.tabBarClearance)
            }
            .background(colors.background)
            .hidingNavigationBar()
            .clearingFloatingTabBar()
            .reloadingWhenPeopleChange { await viewModel.load() }
            .navigationDestination(for: InItCore.Circle.self) { circle in
                CircleDetailView(circle: circle, dependencies: dependencies) {
                    Task {
                        await viewModel.load()
                        await discovery.load()
                    }
                }
            }
            .navigationDestination(for: SponsoredChallenge.self) { challenge in
                SponsoredChallengeDetailView(challenge: challenge, dependencies: dependencies)
            }
            .navigationDestination(for: ChallengeID.self) { id in
                ChallengeDetailView(challengeID: id, dependencies: dependencies) { challengeReload += 1 }
            }
            .refreshable {
                await viewModel.load()
                await discovery.load()
                challengeReload += 1
            }
        }
        .sheet(isPresented: $showCreate) {
            CircleEditorView(
                viewModel: CircleEditorViewModel(dependencies: dependencies),
                dependencies: dependencies,
                onSaved: { _ in Task { await viewModel.load() } },
                onEnter: { circle in
                    showCreate = false
                    Task {
                        await viewModel.load()
                        path.append(circle)
                    }
                }
            )
        }
        .alert("Join with a code", isPresented: $showJoin) {
            TextField("Invite code", text: $code).plainTextField()
            Button("Join") { Task { _ = await viewModel.redeem(code: code)
                code = ""
            } }
            Button("Cancel", role: .cancel) { code = "" }
        } message: {
            Text("Ask a friend for their circle's 10-character code.")
        }
        .alert(
            "Couldn't join",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: {
                if !$0 {
                    Task { @MainActor in viewModel.clearError() }
                }
            })
        ) {
            Button("OK", role: .cancel) {}
        } message: { Text(viewModel.errorMessage ?? "") }
        .task { await viewModel.load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AppTab.circles.accessibilityIdentifier)
    }

    private var myCircles: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            CirclesInvitationsStrip(
                dependencies: dependencies, reloadToken: commitmentReload + challengeReload, onAnswered: { commitmentReload += 1 }
            )
            circleList
        }
    }

    private var circleList: some View {
        LoadStateView(viewModel.circles, retry: viewModel.load) { circles in
            if circles.isEmpty {
                EmptyState(
                    .emptyPod,
                    title: "Find your people whenever you're ready.",
                    message: "Start a circle with friends, join one with a code, or browse open communities.",
                    actionTitle: "Discover circles"
                ) { section = .discover }
            } else {
                LazyVStack(spacing: Spacing.md) {
                    ForEach(circles) { circle in
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            NavigationLink(value: circle) {
                                CirclePodCard(
                                    circle: circle,
                                    pod: viewModel.pods[circle.id],
                                    caption: viewModel.activeChallenges[circle.id].map { "Challenge: \($0.title)" } ?? circle
                                        .messageOfTheDay
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("circles.row.\(circle.id.rawValue.uuidString)")
                            CircleCommitmentProgress(
                                circleID: circle.id,
                                dependencies: dependencies,
                                reloadToken: commitmentReload + challengeReload
                            )
                        }
                    }
                }
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var actions: some View {
        // At accessibility text sizes the two buttons stack, so neither label is broken across lines.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            Button { showCreate = true } label: { Label("Create", systemImage: "plus") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("circles.create")
            Button { showJoin = true } label: { Label("Use a code", systemImage: "link") }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("circles.join")
        }
    }
}
