import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct CirclesView: View {
    @State private var viewModel: CirclesViewModel
    @Environment(\.colors) private var colors

    public init(viewModel: CirclesViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        Screen("Circles", tab: .circles) {
            SectionHeader("Your circles", subtitle: "Private groups and communities you've joined")
            LoadStateView(viewModel.circles, retry: viewModel.load) { circles in
                if circles.isEmpty {
                    EmptyState(
                        systemImage: "person.3",
                        title: "No circles yet",
                        message: "Start one with friends, or discover a community in Explore.",
                        actionTitle: "Create a circle",
                        action: {} // Circle creation arrives in Phase 02.
                    )
                } else {
                    LazyVStack(spacing: Spacing.md) {
                        ForEach(circles) { circle in
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                CircleRow(circle)
                                if let motd = circle.messageOfTheDay {
                                    HStack(alignment: .top, spacing: Spacing.sm) {
                                        Image(systemName: "megaphone").foregroundStyle(colors.accentStrong)
                                        Text(motd).font(Typography.footnote).foregroundStyle(colors.textSecondary)
                                    }
                                    .padding(.horizontal, Spacing.sm)
                                }
                            }
                        }
                    }
                }
            }
            ComingSoonCard(
                systemImage: "bubble.left.and.bubble.right",
                title: "Group messaging",
                detail: "Chat, announcements and a message of the day for every circle."
            )
            ComingSoonCard(
                systemImage: "list.number",
                title: "Leaderboards",
                detail: "Optional, configurable rankings for goals where friendly competition helps."
            )
        }
        .task { await viewModel.load() }
    }
}

#if os(iOS)
    #Preview("Circles") {
        CirclesView(viewModel: CirclesViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
