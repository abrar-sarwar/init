import InItDesignSystem
import SwiftUI

@MainActor
public struct TodayView: View {
    @State private var viewModel: TodayViewModel
    @Environment(\.colors) private var colors

    public init(viewModel: TodayViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        Screen("Today", tab: .today) {
            header
            LoadStateView(viewModel.state, retry: viewModel.load) { items in
                if items.isEmpty {
                    EmptyState(
                        systemImage: "target",
                        title: "No goals yet",
                        message: "Pick one thing that matters to you. Milo can help you shape it.",
                        actionTitle: "Create a goal",
                        action: {} // Goal creation arrives in Phase 01.
                    )
                } else {
                    LazyVStack(spacing: Spacing.md) {
                        ForEach(items) { GoalCard($0) }
                    }
                }
            }
            ComingSoonCard(
                systemImage: "checkmark.circle",
                title: "Check-ins",
                detail: "Log progress manually or let authorized device data fill it in for you."
            )
        }
        .task { await viewModel.load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(viewModel.greeting).font(Typography.title).foregroundStyle(colors.textPrimary)
            if let items = viewModel.state.value, !items.isEmpty {
                Text("\(viewModel.completedCount) of \(items.count) goals done for this period")
                    .font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            } else {
                Text("We're in it together.").font(Typography.subheadline).foregroundStyle(colors.textSecondary)
            }
        }
        .padding(.top, Spacing.sm)
    }
}

#if os(iOS)
    #Preview("Today") {
        TodayView(viewModel: TodayViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
