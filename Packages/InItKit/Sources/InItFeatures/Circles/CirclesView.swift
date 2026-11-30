import InItCore
import InItDesignSystem
import SwiftUI

/// Your circles, each one drawn as its pod: the people in it, as their own Milos.
@MainActor
public struct CirclesView: View {
    @State private var viewModel: CirclesViewModel
    private let dependencies: AppDependencies
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var code = ""
    @Environment(\.colors) private var colors
    @Environment(\.selectTab) private var selectTab

    public init(viewModel: CirclesViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    HeroTitle("Your circles", eyebrow: "Better together")
                        .padding(.top, Spacing.md)
                    actions
                    LoadStateView(viewModel.circles, retry: viewModel.load) { circles in
                        if circles.isEmpty {
                            EmptyState(
                                .emptyPod,
                                title: "Find your people whenever you're ready.",
                                message: "Start a circle with friends, join one with a code, or look around Explore. There's no rush.",
                                actionTitle: "Look around Explore"
                            ) { selectTab(.explore) }
                        } else {
                            LazyVStack(spacing: Spacing.md) {
                                ForEach(circles) { circle in
                                    NavigationLink(value: circle) {
                                        CirclePodCard(circle: circle, pod: viewModel.pods[circle.id], caption: circle.messageOfTheDay)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("circles.row.\(circle.id.rawValue.uuidString)")
                                }
                            }
                        }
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
                CircleDetailView(circle: circle, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .navigationDestination(for: ChallengeID.self) { id in
                ChallengeDetailView(challengeID: id, dependencies: dependencies) { Task { await viewModel.load() } }
            }
            .refreshable { await viewModel.load() }
        }
        .sheet(isPresented: $showCreate) {
            CircleEditorView(viewModel: CircleEditorViewModel(dependencies: dependencies)) { _ in Task { await viewModel.load() } }
        }
        .alert("Join with a code", isPresented: $showJoin) {
            TextField("Invite code", text: $code).plainTextField()
            Button("Join") { Task { _ = await viewModel.redeem(code: code)
                code = ""
            } }
            Button("Cancel", role: .cancel) { code = "" }
        } message: {
            Text("Ask a friend for their circle's 6-character code.")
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

    private var actions: some View {
        HStack(spacing: Spacing.sm) {
            Button { showCreate = true } label: { Label("Create", systemImage: "plus") }
                .buttonStyle(.inIt(.primary, fullWidth: true))
                .accessibilityIdentifier("circles.create")
            Button { showJoin = true } label: { Label("Use a code", systemImage: "link") }
                .buttonStyle(.inIt(.secondary, fullWidth: true))
                .accessibilityIdentifier("circles.join")
        }
    }
}
