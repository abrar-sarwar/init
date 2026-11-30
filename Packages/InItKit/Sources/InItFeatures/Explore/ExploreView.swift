import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct ExploreView: View {
    @State private var viewModel: ExploreViewModel
    @Environment(\.colors) private var colors

    public init(viewModel: ExploreViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: Spacing.md)]

    public var body: some View {
        Screen("Explore", tab: .explore) {
            SectionHeader("Find your people", subtitle: "Communities for every kind of goal")
            LazyVGrid(columns: columns, spacing: Spacing.md) {
                ForEach(viewModel.categories) { category in
                    CategoryTile(category: category)
                }
            }

            SectionHeader("Open communities", subtitle: "Public and request-to-join circles")
            LoadStateView(viewModel.circles, retry: viewModel.load) { circles in
                LazyVStack(spacing: Spacing.md) {
                    ForEach(circles) { CircleRow($0) }
                }
            }

            ComingSoonCard(
                systemImage: "play.rectangle",
                title: "Video discovery",
                detail: "Short videos linked to real goals, challenges and communities you can join in one tap."
            )
            ComingSoonCard(
                systemImage: "trophy",
                title: "Sponsored challenges",
                detail: "Optional, clearly labelled challenges from partners. Never a paywall."
            )
        }
        .task { await viewModel.load() }
    }
}

private struct CategoryTile: View {
    let category: GoalCategory
    @Environment(\.colors) private var colors

    var body: some View {
        Card(padding: Spacing.md, tinted: true) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Image(systemName: category.symbolName)
                    .font(.title2)
                    .foregroundStyle(colors.accentStrong)
                Text(category.displayName)
                    .font(Typography.bodyEmphasis)
                    .foregroundStyle(colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

#if os(iOS)
    #Preview("Explore") {
        ExploreView(viewModel: ExploreViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
