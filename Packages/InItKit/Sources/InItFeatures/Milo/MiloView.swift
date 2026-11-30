import InItCore
import InItDesignSystem
import SwiftUI

@MainActor
public struct MiloView: View {
    @State private var viewModel: MiloViewModel
    @Environment(\.colors) private var colors

    public init(viewModel: MiloViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        Screen("Milo", tab: .milo) {
            hero
            SectionHeader("From Milo", subtitle: "Suggestions, never decisions. You stay in charge.")
            LoadStateView(viewModel.suggestions, retry: viewModel.load) { suggestions in
                LazyVStack(spacing: Spacing.md) {
                    ForEach(suggestions) { SuggestionCard(suggestion: $0) }
                }
            }
            ComingSoonCard(
                systemImage: "bubble.left.and.text.bubble.right",
                title: "Talk to Milo",
                detail: "Shape a new goal together, ask for a plan, or just get a pep talk."
            )
            ComingSoonCard(
                systemImage: "paintbrush",
                title: "Customise Milo",
                detail: "Free looks and achievement unlocks. Milo is yours to style."
            )
        }
        .task { await viewModel.load() }
    }

    private var hero: some View {
        VStack(spacing: Spacing.md) {
            MiloAvatarView(expression: viewModel.expression, size: 140)
            Text("Hi, I'm Milo").font(Typography.title).foregroundStyle(colors.textPrimary)
            Text("Your companion for the long haul. I notice patterns, cheer you on, and help you plan.")
                .font(Typography.subheadline)
                .foregroundStyle(colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.lg)
    }
}

private struct SuggestionCard: View {
    let suggestion: MiloSuggestion
    @Environment(\.colors) private var colors

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: symbol).font(.title3).foregroundStyle(colors.accentStrong).frame(width: 28)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(suggestion.headline).font(Typography.headline).foregroundStyle(colors.textPrimary)
                    Text(suggestion.body).font(Typography.subheadline).foregroundStyle(colors.textSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch suggestion.kind {
        case .encouragement: "party.popper"
        case .nudge: "hand.point.right"
        case .insight: "lightbulb"
        case .goalIdea: "plus.circle"
        }
    }
}

#if os(iOS)
    #Preview("Milo") {
        MiloView(viewModel: MiloViewModel(dependencies: .preview)).theme(.matcha)
    }
#endif
