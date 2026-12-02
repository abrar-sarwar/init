import InItCore
import InItDesignSystem
import SwiftUI

/// At most one quiet card on Today: someone close is working toward something like one of your goals. Shows only for a strong
/// match, never again for one dismissed, and never as a stack of suggestions.
@MainActor
struct TodayMatchCard: View {
    let dependencies: AppDependencies
    let reloadToken: Int
    @State private var found: (goal: Goal, matches: [GoalMatch])?
    @State private var route: DiscoveryRoute?
    @Environment(\.colors) private var colors

    var body: some View {
        Group {
            if let found, let first = found.matches.first {
                Button { route = DiscoveryRoute(goal: found.goal, matches: found.matches, dependencies: dependencies) } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "person.2.fill").foregroundStyle(colors.accentStrong).frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(found.matches
                                .count > 1 ? "\(found.matches.count) friends are on the same path" : "A friend is on the same path")
                                .font(Typography.bodyEmphasis).foregroundStyle(colors.textPrimary)
                            Text("Working on \(first.label.lowercased()) too. Better together?")
                                .font(Typography.caption).foregroundStyle(colors.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(colors.textTertiary)
                    }
                    .padding(Spacing.md)
                    .background(colors.accentSoft, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today.match")
            }
        }
        .task(id: reloadToken) {
            let result = await GoalMatchingService(dependencies: dependencies).todaysSuggestion()
            found = result.map { (goal: $0.goal, matches: $0.matches) }
        }
        .sheet(item: $route, onDismiss: { reloadFound() }, content: { route in
            GoalMatchDiscoveryView(viewModel: route.model)
        })
    }

    private func reloadFound() {
        Task {
            let result = await GoalMatchingService(dependencies: dependencies).todaysSuggestion()
            found = result.map { (goal: $0.goal, matches: $0.matches) }
        }
    }
}

/// What one discovery sheet needs, as something a sheet can be driven by.
struct DiscoveryRoute: Identifiable {
    let id = UUID()
    let model: GoalMatchDiscoveryViewModel

    @MainActor
    init(goal: Goal, matches: [GoalMatch], dependencies: AppDependencies) {
        model = GoalMatchDiscoveryViewModel(goal: goal, matches: matches, dependencies: dependencies)
    }
}
