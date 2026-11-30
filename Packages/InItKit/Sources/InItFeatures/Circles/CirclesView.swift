import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct CirclesView: View {
    @State private var viewModel: CirclesViewModel
    private let dependencies: AppDependencies
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var code = ""
    @Environment(\.colors) private var colors

    public init(viewModel: CirclesViewModel, dependencies: AppDependencies) {
        _viewModel = State(initialValue: viewModel)
        self.dependencies = dependencies
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    actions
                    LoadStateView(viewModel.circles, retry: viewModel.load) { circles in
                        if circles.isEmpty {
                            EmptyState(
                                systemImage: "person.3",
                                title: "No circles yet",
                                message: "Start one with friends, join with a code, or find a community in Explore.",
                                actionTitle: "Create a circle"
                            ) { showCreate = true }
                        } else {
                            SectionHeader("Your circles", subtitle: "\(circles.count) \(circles.count == 1 ? "circle" : "circles")")
                            LazyVStack(spacing: Spacing.md) {
                                ForEach(circles) { circle in
                                    NavigationLink(value: circle) { CircleRow(circle) }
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
            .navigationTitle("Circles")
            .largeTitleIfAvailable()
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
            Button { showJoin = true } label: { Label("Join with code", systemImage: "link") }
                .buttonStyle(.inIt(.tertiary, fullWidth: true))
                .accessibilityIdentifier("circles.join")
        }
        .padding(.top, Spacing.sm)
    }
}
